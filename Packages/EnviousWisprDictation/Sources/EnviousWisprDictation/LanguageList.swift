import Foundation
import Network
import Observation

/// Why a language did not download.
public enum DownloadProblem: Equatable, Sendable {
  case offline
  case noSpace
  case other

  /// Apple does not say what its errors are, so the network and the usual codes are asked.
  public init(_ error: any Error, isOnline: Bool) {
    var next: NSError? = error as NSError
    while let found = next {
      switch (found.domain, found.code) {
      case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet),
        (NSURLErrorDomain, NSURLErrorNetworkConnectionLost),
        (NSURLErrorDomain, NSURLErrorDataNotAllowed),
        (NSURLErrorDomain, NSURLErrorInternationalRoamingOff):
        self = .offline
        return
      case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError), (NSPOSIXErrorDomain, Int(ENOSPC)):
        self = .noSpace
        return
      default:
        next = found.userInfo[NSUnderlyingErrorKey] as? NSError
      }
    }
    self = isOnline ? .other : .offline
  }

  public static func isOnline() async -> Bool {
    for await path in NWPathMonitor() { return path.status == .satisfied }
    return true
  }
}

/// The app's pages about language: what the person speaks, what is on the iPhone, and downloads.
/// There is one for the app, so a download goes on and keeps its state when its page is left.
@MainActor @Observable public final class LanguageList {
  /// What the person has to do, or wait for, before a language works.
  public enum Need: Equatable, Sendable {
    case nothing
    /// Apple cannot write the iPhone's language, and the person has not picked another.
    case unsupported
    case download
    /// Nil when Apple says only that it is on its way.
    case downloading(Double?)
    case failed(DownloadProblem)
  }

  /// Every language this iPhone can write. Empty until first read.
  public private(set) var supported: [Locale] = []
  /// The person's languages: those they picked, else the iPhone's once Apple has named it.
  public private(set) var yours: [Locale] = []
  public private(set) var current: Locale
  /// The iPhone's language as Apple hears it. Nil when it cannot.
  public private(set) var iPhone: Locale?
  private var downloaded: Set<String> = []
  /// Downloads going on, from 0 to 1.
  public private(set) var progress: [String: Double] = [:]
  public private(set) var problems: [String: DownloadProblem] = [:]
  /// Apple goes on with these by itself.
  private var arriving: Set<String> = []
  @ObservationIgnored private var asksAgain = false
  /// Whether Apple has said yet which files are there.
  public private(set) var hasRead = false
  /// Counted so that a read going on meanwhile is done again.
  private var finished = 0
  /// The number of the last tap on each language, and those swiped away since they were tapped.
  /// A download can end long after the tap that began it.
  @ObservationIgnored private var taps: [String: Int] = [:]
  @ObservationIgnored private var removed: Set<String> = []

  @ObservationIgnored private let choice: SpeechChoice
  @ObservationIgnored private let source: any SpeechLanguageSource
  @ObservationIgnored private let isOnline: @Sendable () async -> Bool
  @ObservationIgnored private let pause: DictationSession.Pause

  public init(
    choice: SpeechChoice, source: any SpeechLanguageSource,
    isOnline: @escaping @Sendable () async -> Bool = DownloadProblem.isOnline,
    pause: @escaping DictationSession.Pause = { try await Task.sleep(for: $0) }
  ) {
    self.choice = choice
    self.source = source
    self.isOnline = isOnline
    self.pause = pause
    current = choice.current
    // Apple can take seconds to answer after a start. What was picked is known already.
    yours = choice.languages
  }

  /// What can be listened in now.
  public var usable: Set<String> { choice.usable(downloaded, answered: hasRead) }

  /// For the main page, about the language in use.
  public var need: Need {
    guard hasRead else { return .nothing }
    if choice.languages.isEmpty, iPhone == nil { return .unsupported }
    return need(of: current)
  }

  public func need(of locale: Locale) -> Need {
    let id = locale.bcp47
    if let progress = progress[id] { return .downloading(progress) }
    if arriving.contains(id) { return .downloading(nil) }
    if downloaded.contains(id) { return .nothing }
    return problems[id].map(Need.failed) ?? .download
  }

  /// Whether another language can be added.
  public var hasRoom: Bool { choice.languages.count < SpeechChoice.most }

  /// False while the only language is the iPhone's own.
  public var canRemove: Bool { !choice.languages.isEmpty }

  /// Reads the true state again: Apple may have finished, or thrown away, a download meanwhile.
  public func refresh() async {
    var before: Int
    repeat {
      before = finished
      await read()
    } while before != finished
    if !arriving.isEmpty { askAgain() }
  }

  /// Apple says nothing when a download it went on with by itself is there.
  private func askAgain() {
    guard !asksAgain else { return }
    asksAgain = true
    Task { [weak self, pause] in
      try? await pause(.seconds(2))
      self?.asksAgain = false
      await self?.refresh()
    }
  }

  private func read() async {
    choice.noteIPhoneLanguage()
    let iPhone = await source.heard(as: choice.iPhoneLanguage)
    let supported = await source.supported()
    var downloaded = await source.downloaded()
    var arriving: Set<String> = []
    // Only the person's own languages are asked about, because asking reserves them.
    for locale in choice.languages.isEmpty ? [iPhone].compactMap(\.self) : choice.languages {
      switch await source.readiness(of: locale) {
      case .ready: downloaded.insert(locale.bcp47)
      case .downloading: arriving.insert(locale.bcp47)
      case .needsDownload, .unsupported: downloaded.remove(locale.bcp47)
      }
    }
    for id in downloaded { problems[id] = nil }
    // The others may have been removed before Apple had named the iPhone's language.
    if let iPhone { choice.follow(iPhone) }
    self.iPhone = iPhone
    self.supported = supported
    self.downloaded = downloaded
    self.arriving = arriving
    reread()
    hasRead = true
  }

  /// Downloads the files of one language. False when it is not there afterwards.
  @discardableResult public func download(_ locale: Locale) async -> Bool {
    let id = locale.bcp47
    guard progress[id] == nil else { return false }
    progress[id] = 0
    problems[id] = nil
    defer { progress[id] = nil }
    do {
      try await source.download(locale, keeping: choice.languages) { [weak self] fraction in
        Task { @MainActor in self?.advance(id, to: fraction) }
      }
    } catch {
      // Apple may have finished it although it reported a failure.
      guard await source.readiness(of: locale) == .ready else {
        problems[id] = DownloadProblem(error, isOnline: await isOnline())
        return false
      }
    }
    downloaded.insert(id)
    arriving.remove(id)
    finished += 1
    return true
  }

  /// The person tapped it: it is downloaded when missing, then listened in. When they chose
  /// another one meanwhile, here or on the keyboard, it is only added. True when it is listened in.
  @discardableResult public func use(_ locale: Locale) async -> Bool {
    let id = locale.bcp47
    taps[id] = choice.countChoice()
    removed.remove(id)
    if !usable.contains(id) {
      guard await download(locale) else { return false }
    }
    guard !removed.contains(id) else { return false }
    // The iPhone's language alone is not a pick.
    if !choice.languages.isEmpty || id != iPhone?.bcp47 {
      if choice.choices == taps[id] {
        choice.use(locale, beside: iPhone)
      } else {
        choice.add(locale, beside: iPhone)
      }
    }
    reread()
    return current.bcp47 == id
  }

  public func remove(_ locale: Locale) async {
    removed.insert(locale.bcp47)
    choice.remove(locale, iPhone: iPhone)
    reread()
    await refresh()
  }

  /// Reads the saved choice again, without asking Apple anything: the keyboard may have switched.
  public func reread() {
    let picked = choice.languages
    yours = picked.isEmpty ? [iPhone].compactMap(\.self) : picked
    current = picked.isEmpty ? iPhone ?? choice.iPhoneLanguage : choice.current
  }

  private func advance(_ id: String, to fraction: Double) {
    guard let before = progress[id] else { return }
    progress[id] = max(before, fraction)
  }
}
