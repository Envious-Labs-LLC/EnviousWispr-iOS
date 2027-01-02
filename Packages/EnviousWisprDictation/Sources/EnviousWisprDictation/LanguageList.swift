import Foundation
import Network
import Observation

/// Why a language did not download.
public enum DownloadProblem: Equatable, Sendable {
  case offline
  case noSpace
  /// It has not moved for a while. It may still go on by itself.
  case stalled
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
  /// Apple has been asked for the first time and is taking long to answer.
  public private(set) var isAnswerLate = false
  /// Whether a batch retry of failed language downloads is running.
  public private(set) var isRetryingFailed = false
  /// Counted so that a read going on meanwhile is done again.
  private var finished = 0
  #if targetEnvironment(simulator)
    @ObservationIgnored private var hasUsedSimulatorFailOnce = false
  #endif
  /// The last tap on each language, and those swiped away since they were tapped. A download can
  /// end long after the tap that began it.
  @ObservationIgnored private var taps: [String: Tap] = [:]
  @ObservationIgnored private var removed: Set<String> = []
  /// The latest try at each language's download, until it ends.
  @ObservationIgnored private var tries: [String: Try] = [:]

  private struct Tap {
    /// Of all the choices made, which one this was.
    let number: Int
    /// The language that gives up its place.
    let old: Locale?
  }

  private struct Try {
    let id: UUID
    let download: Task<Void, any Error>
    let tapFloor: Int?
    /// Ends when the download has not moved for a while.
    var watch: Task<Void, Never>?
    var batchWaiter: CheckedContinuation<Bool, Never>?
  }

  /// How long Apple may take to answer before the page says so.
  static let answerPatience: Duration = .seconds(10)
  /// How long a download may stand still before it can be tried again.
  static let downloadPatience: Duration = .seconds(30)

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
    // Apple can have it although the download never said that it ended.
    if downloaded.contains(id) { return .nothing }
    // A download that stands still has a problem while it goes on.
    if let progress = progress[id] {
      return problems[id].map(Need.failed) ?? .downloading(progress)
    }
    if arriving.contains(id) { return .downloading(nil) }
    return problems[id].map(Need.failed) ?? .download
  }

  /// Languages in `yours` whose download failed, paired with why, excluding any that arrived.
  public var failed: [(locale: Locale, problem: DownloadProblem)] {
    yours.compactMap { locale in
      guard case .failed(let problem) = need(of: locale) else { return nil }
      return (locale, problem)
    }
  }

  /// Languages in `yours` whose download failed and have not arrived yet.
  public var failedLanguages: [Locale] { failed.map(\.locale) }

  /// Whether another language can be added.
  public var hasRoom: Bool { choice.languages.count < SpeechChoice.most }

  /// False while the only language is the iPhone's own.
  public var canRemove: Bool { !choice.languages.isEmpty }

  /// Reads the true state again: Apple may have finished, or thrown away, a download meanwhile.
  public func refresh() async {
    let patience = hasRead ? nil : waitForAnswer()
    defer { patience?.cancel() }
    var before: Int
    repeat {
      before = finished
      await read()
    } while before != finished
    if !arriving.isEmpty { askAgain() }
  }

  private func waitForAnswer() -> Task<Void, Never> {
    Task { [weak self, pause] in
      guard (try? await pause(Self.answerPatience)) != nil, let self, !hasRead else { return }
      isAnswerLate = true
    }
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
    // The app offers the best engine's files also where another engine could write already.
    var downloaded = await source.complete()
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
    isAnswerLate = false
  }

  /// Downloads the files of one language. False when it is not there afterwards. One that stands
  /// still gives way to a new try.
  @discardableResult public func download(_ locale: Locale) async -> Bool {
    guard let started = beginDownload(locale) else { return false }
    return await finishDownload(
      locale, id: started.id, number: started.number, download: started.download)
  }

  /// Retries each failed language still in `yours` and returns how many recovered.
  @discardableResult public func retryFailed() async -> Int {
    guard !isRetryingFailed else { return 0 }
    isRetryingFailed = true
    defer { isRetryingFailed = false }
    var recovered = 0
    for (locale, _) in failed {
      guard !Task.isCancelled else { break }
      let id = locale.bcp47
      guard yours.contains(where: { $0.bcp47 == id }),
        case .failed = need(of: locale)
      else { continue }
      let tapFloor = choice.choices
      if await downloadForBatch(locale, tapFloor: tapFloor), !removed.contains(id) {
        recovered += 1
      }
    }
    return recovered
  }

  private func beginDownload(
    _ locale: Locale, tapFloor: Int? = nil
  ) -> (id: String, number: UUID, download: Task<Void, any Error>)? {
    let id = locale.bcp47
    guard progress[id] == nil || problems[id] != nil else { return nil }
    end(id)
    #if targetEnvironment(simulator)
      if !hasUsedSimulatorFailOnce,
        UserDefaults.standard.bool(forKey: "simulatorFailLanguageDownloadOnce")
      {
        hasUsedSimulatorFailOnce = true
        problems[id] = .other
        return nil
      }
    #endif
    let number = UUID()
    let download = Task { [weak self, source, keeping = choice.languages] in
      try await source.download(locale, keeping: keeping) { [weak self] fraction in
        Task { @MainActor in self?.advance(id, of: number, to: fraction) }
      }
      // Given up for a newer try, it says nothing about the files.
      try Task.checkCancellation()
    }
    tries[id] = Try(id: number, download: download, tapFloor: tapFloor)
    progress[id] = 0
    problems[id] = nil
    watch(id, number: number)
    return (id, number, download)
  }

  private func finishDownload(
    _ locale: Locale, id: String, number: UUID, download: Task<Void, any Error>
  ) async -> Bool {
    do {
      try await download.value
    } catch {
      // Apple may have finished it although it reported a failure.
      guard await source.readiness(of: locale) == .ready else {
        let problem = DownloadProblem(error, isOnline: await isOnline())
        // A newer try says for itself how it ends.
        if tries[id]?.id == number {
          problems[id] = problem
          end(id)
        }
        return false
      }
    }
    guard let active = tries[id], active.id == number else { return false }
    problems[id] = nil
    downloaded.insert(id)
    arriving.remove(id)
    finished += 1
    if let tapFloor = active.tapFloor,
      !removed.contains(id),
      let tap = taps[id],
      tap.number > tapFloor
    {
      applyTap(for: locale)
    }
    end(id, recovered: true)
    return true
  }

  /// Waits until the download completes, or until the watchdog, removal, or cancellation settles
  /// this batch attempt so later failed languages are never blocked.
  private func downloadForBatch(_ locale: Locale, tapFloor: Int) async -> Bool {
    let priorProblem = problems[locale.bcp47]
    guard let started = beginDownload(locale, tapFloor: tapFloor) else { return false }
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        tries[started.id]?.batchWaiter = continuation
        Task { @MainActor [weak self] in
          guard let self else { return }
          _ = await finishDownload(
            locale, id: started.id, number: started.number, download: started.download)
        }
      }
    } onCancel: {
      Task { @MainActor [weak self] in
        guard let self, self.tries[started.id]?.id == started.number else { return }
        self.problems[started.id] = priorProblem
        self.end(started.id)
      }
    }
  }

  /// The person tapped it: it is downloaded when missing, then listened in. When they chose
  /// another one meanwhile, here or on the keyboard, it is only added. `old` gives up its place
  /// for it, and not before it is here. True when it is listened in.
  @discardableResult public func use(_ locale: Locale, insteadOf old: Locale? = nil) async -> Bool {
    let id = locale.bcp47
    taps[id] = Tap(number: choice.countChoice(), old: old)
    removed.remove(id)
    if !usable.contains(id) {
      guard await download(locale) else { return false }
    }
    return applyTap(for: locale)
  }

  @discardableResult private func applyTap(for locale: Locale) -> Bool {
    let id = locale.bcp47
    guard !removed.contains(id), let tap = taps.removeValue(forKey: id) else { return false }
    if let old = tap.old {
      removed.insert(old.bcp47)
      choice.replace(old, with: locale)
    }
    // The iPhone's language alone is not a pick.
    if !choice.languages.isEmpty || id != iPhone?.bcp47 {
      if choice.choices == tap.number {
        choice.use(locale, beside: iPhone)
      } else {
        choice.add(locale, beside: iPhone)
      }
    }
    reread()
    return current.bcp47 == id
  }

  public func remove(_ locale: Locale) async {
    let id = locale.bcp47
    removed.insert(id)
    end(id)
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

  private func advance(_ id: String, of number: UUID, to fraction: Double) {
    guard tries[id]?.id == number, let before = progress[id], fraction > before else { return }
    progress[id] = fraction
    problems[id] = nil
    watch(id, number: number)
  }

  /// Waits anew each time the download moves. The download itself goes on: Apple may only have
  /// paused, or the app was away while it moved.
  private func watch(_ id: String, number: UUID) {
    tries[id]?.watch?.cancel()
    tries[id]?.watch = Task { [weak self, pause, isOnline] in
      guard (try? await pause(Self.downloadPatience)) != nil else { return }
      let problem: DownloadProblem = await isOnline() ? .stalled : .offline
      guard !Task.isCancelled, let self, tries[id]?.id == number else { return }
      problems[id] = problem
      if let waiter = tries[id]?.batchWaiter {
        tries[id]?.batchWaiter = nil
        waiter.resume(returning: false)
      }
    }
  }

  private func end(_ id: String, recovered: Bool = false) {
    let ended = tries.removeValue(forKey: id)
    ended?.watch?.cancel()
    ended?.download.cancel()
    ended?.batchWaiter?.resume(returning: recovered)
    progress[id] = nil
  }
}
