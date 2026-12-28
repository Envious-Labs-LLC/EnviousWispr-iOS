import EnviousWisprDictation
import Foundation

/// Keeps the reports of a tester build until our server has them. Each goes up as a file that iOS
/// sends by itself, also after the keyboard has gone. Nothing waits for it, and nobody is told when
/// it fails.
actor TesterOutbox {
  enum Owner: String { case app, keyboard }

  struct Words: Codable, Equatable {
    var heard, before, after: String?
  }

  struct Letter: Codable, Equatable {
    var id: String
    /// Missing while the Keychain does not answer. Until it does, the report waits.
    var device: String?
    var endedAt: String
    var words: Words
    var facts: Facts
  }

  /// Where it sends, from the build's own settings.
  struct Server {
    let address: URL
    let key: String

    static var ofThisBuild: Self? {
      let info = Bundle.main.infoDictionary
      guard let text = info?["TesterReportsURL"] as? String, let address = URL(string: text),
        address.host() != nil, let key = info?["TesterKey"] as? String, !key.isEmpty
      else { return nil }
      return Self(address: address, key: key)
    }
  }

  static let most = 200
  static let mostADay = 300
  private static let longest: TimeInterval = 30 * 24 * 60 * 60
  /// No polish takes this long, so nothing more will come of the dictation.
  private static let unfinishedAfter: TimeInterval = 10 * 60
  private static let earlySuffix = ".early"
  private static let dayKey = "tester.day"

  private let folder: URL
  private let server: Server
  private let settings: UserDefaults
  private let device: @Sendable () -> String?
  private let session: URLSession
  private let answers: Answers

  init(
    folder: URL, server: Server, settings: UserDefaults, configuration: URLSessionConfiguration,
    device: @escaping @Sendable () -> String? = { DeviceID.current }
  ) {
    self.folder = folder
    self.server = server
    self.settings = settings
    self.device = device
    answers = Answers(folder: folder)
    session = URLSession(configuration: configuration, delegate: answers, delegateQueue: nil)
  }

  static func sessionName(_ owner: Owner) -> String { "\(sessionPrefix)\(owner.rawValue)" }
  static let sessionPrefix = "com.enviouswispr.ios.reports."

  /// Nil for a build made without the server's address and key.
  static func make(_ owner: Owner) -> TesterOutbox? {
    guard let server = Server.ofThisBuild, let settings = UserDefaults(suiteName: appGroup),
      let shared = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup)
    else { return nil }
    let configuration = URLSessionConfiguration.background(withIdentifier: sessionName(owner))
    // A keyboard may use a background session only through the folder it shares with the app.
    configuration.sharedContainerIdentifier = appGroup
    configuration.sessionSendsLaunchEvents = true
    configuration.isDiscretionary = false
    configuration.timeoutIntervalForResource = 24 * 60 * 60
    return TesterOutbox(
      folder: shared.appending(path: TesterTraces.folderName, directoryHint: .isDirectory),
      server: server, settings: settings, configuration: configuration)
  }

  // MARK: - Reports

  /// On disk when it returns. `facts` are those of the phone.
  func keep(_ report: DictationReport, facts phone: Facts) {
    let isEarly = report.ending == .polishing
    var facts = phone.merging(report.facts) { $1 }
    if !isEarly {
      guard let leftOut = countOne() else { return }
      if leftOut > 0 { facts.add("reports_left_out", leftOut) }
    }
    let id = report.id.uuidString.lowercased()
    let letter = Letter(
      id: id, device: device(),
      endedAt: report.endedAt.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)),
      words: Words(heard: report.heard, before: report.before, after: report.after), facts: facts)
    write(letter, to: file(id + (isEarly ? Self.earlySuffix : "")))
    if !isEarly { try? FileManager.default.removeItem(at: file(id + Self.earlySuffix)) }
  }

  /// Hands iOS every report that is not on its way yet.
  func send() async {
    tidy()
    let underWay = Set(await session.allTasks.compactMap(\.taskDescription))
    for file in files() where !underWay.contains(file.lastPathComponent) {
      if file.lastPathComponent.contains(Self.earlySuffix), age(of: file) < Self.unfinishedAfter {
        continue
      }
      guard addDevice(to: file) else { continue }
      var request = URLRequest(url: server.address)
      request.httpMethod = "POST"
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.setValue("Bearer \(server.key)", forHTTPHeaderField: "Authorization")
      let task = session.uploadTask(with: request, fromFile: file)
      task.taskDescription = file.lastPathComponent
      task.resume()
    }
  }

  /// iOS woke the app for uploads that ended while nothing of ours ran.
  func answered() async { await answers.untilAllAreRead() }

  // MARK: - Files

  private func file(_ name: String) -> URL { folder.appending(path: "\(name).json") }

  private func write(_ letter: Letter, to file: URL) {
    guard let data = try? JSONEncoder().encode(letter) else { return }
    if !FileManager.default.fileExists(atPath: folder.path) {
      try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      var folder = folder
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try? folder.setResourceValues(values)
    }
    try? data.write(
      to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  /// False while nobody can say which iPhone this is.
  private func addDevice(to file: URL) -> Bool {
    guard let data = try? Data(contentsOf: file),
      var letter = try? JSONDecoder().decode(Letter.self, from: data)
    else {
      try? FileManager.default.removeItem(at: file)
      return false
    }
    if letter.device != nil { return true }
    guard let device = device() else { return false }
    letter.device = device
    write(letter, to: file)
    return true
  }

  /// Newest first.
  private func files() -> [URL] {
    let found = try? FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
    return (found ?? []).filter { $0.pathExtension == "json" }.sorted { age(of: $0) < age(of: $1) }
  }

  private func age(of file: URL) -> TimeInterval {
    // Asked anew each time: a URL remembers what it was told.
    let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
    return -((attributes?[.modificationDate] as? Date)?.timeIntervalSinceNow ?? 0)
  }

  private func tidy() {
    for (place, file) in files().enumerated()
    where place >= Self.most || age(of: file) > Self.longest {
      try? FileManager.default.removeItem(at: file)
    }
  }

  // MARK: - A day's limit

  /// How many were left out before this one, or nil when this one is left out too.
  private func countOne() -> Int? {
    let today = Date.now.formatted(.iso8601.year().month().day())
    let saved = settings.dictionary(forKey: Self.dayKey)
    let isToday = saved?["day"] as? String == today
    let sent = isToday ? saved?["sent"] as? Int ?? 0 : 0
    let leftOut = saved?["leftOut"] as? Int ?? 0
    let fits = sent < Self.mostADay
    settings.set(
      ["day": today, "sent": fits ? sent + 1 : sent, "leftOut": fits ? 0 : leftOut + 1],
      forKey: Self.dayKey)
    return fits ? leftOut : nil
  }
}

/// What the server says to each upload. iOS may say it to a later app or keyboard than the one that
/// sent it.
private final class Answers: NSObject, URLSessionDataDelegate, Sendable {
  private let folder: URL
  private let read = AsyncStream.makeStream(of: Void.self)

  init(folder: URL) { self.folder = folder }

  func untilAllAreRead() async {
    for await _ in read.stream { return }
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?
  ) {
    guard error == nil, let name = task.taskDescription,
      let status = (task.response as? HTTPURLResponse)?.statusCode,
      // It has the report, or never will take it. Anything else is tried again later.
      (200..<300).contains(status) || [400, 409, 413].contains(status)
    else { return }
    try? FileManager.default.removeItem(at: folder.appending(path: name))
  }

  func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
    read.continuation.yield()
  }

  // Never where a redirect points: the words are for our server only.
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

extension DictationReport {
  /// All of it but the words, by the names of the server's `row.js`.
  var facts: Facts {
    var facts = Facts()
    facts.add("result", ending.rawValue)
    facts.add("problem", problem)
    facts.add("on_clipboard", isOnClipboard)
    facts.add("language", language)
    facts.add("speech_engine", speechEngine)
    facts.add("seconds_recorded", secondsRecorded)
    facts.add("seconds_to_write", secondsToWrite)
    facts.add("seconds_to_polish", secondsToPolish)
    facts.add("characters_before", before?.count)
    facts.add("characters_after", after?.count)
    if let before, let after { facts.add("text_changed", before != after) }
    facts.add("polish_route", ending == .polishing ? nil : route.rawValue)
    facts.add("polish_skip", skip?.rawValue)
    facts.add("polish_ran", didRun)
    facts.add("polish_accepted", wasAccepted)
    facts.add("polish_fallback", fallbackReason)
    facts.add("polish_guard", guardTripped)
    facts.add("eg1_at_start", eg1AtStart?.state.rawValue)
    facts.add(megabytes: "eg1_at_start_free_mb", eg1AtStart?.bytesLeft)
    facts.add("eg1_at_polish", eg1AtPolish?.state.rawValue)
    facts.add(megabytes: "eg1_at_polish_free_mb", eg1AtPolish?.bytesLeft)
    switch eg1AtStart?.state {
    case .ready: facts.add("eg1_prepared", true)
    case .notReady: facts.add("eg1_prepared", false)
    default: break
    }
    return facts
  }
}
