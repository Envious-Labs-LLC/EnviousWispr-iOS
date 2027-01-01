import Foundation
import Synchronization
import os

/// What writing one more token came to.
enum EG1Step { case more, stopped, capped, failed }

/// The loaded model as the engine uses it. Tests put a stand-in here.
protocol EG1Model: AnyObject {
  /// Reads the prompt. False when the answer could not fit.
  func start(system: String, user: String, maxTokens: Int) -> Bool
  func step() -> EG1Step
  var answer: String { get }
}

typealias EG1Loader = @Sendable (_ config: URL, _ prepared: URL) -> sending (any EG1Model)?

enum EG1Answer: Equatable, Sendable {
  case finished(String)
  /// It did not fit, or reached its cap.
  case refused
  case timedOut
  /// Cancelled, or the model was let go of.
  case stopped
  case failed
}

/// The one owner of the model: preparing it, loading it, running it and letting go of it. One thing
/// at a time, on a thread of its own, since each takes long and none of it can wait halfway.
actor EG1Engine {
  private struct Shared {
    var model: URL?
    /// Rises whenever what is running must end.
    var stops = 0
  }

  /// What a wrong copy of the model would not say.
  static let testText = "um so we will meet on Tuesday to go over the budget"

  nonisolated private let shared = Mutex(Shared())
  nonisolated private let folders: EG1Folders
  private let loader: EG1Loader
  private let idleDuration: @Sendable () -> Duration?
  private let allowsKeepLoaded: Bool
  private let pause: @Sendable (Duration) async throws -> Void
  private let beforeCommit: @Sendable () -> Void
  private var loaded: (any EG1Model)?
  private var loadedFrom: URL?
  private var idleTimer: Task<Void, Never>?

  nonisolated private let queue = DispatchSerialQueue(
    label: "com.enviouswispr.eg1", qos: .userInitiated)
  nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

  /// How long the model stays loaded after its last answer.
  static let idle: Duration = .seconds(60)

  init(
    folders: EG1Folders, loader: @escaping EG1Loader,
    idleDuration: @escaping @Sendable () -> Duration? = { .seconds(60) },
    allowsKeepLoaded: Bool = true,
    pause: @escaping @Sendable (Duration) async throws -> Void = {
      try await Task.sleep(for: $0)
    },
    beforeCommit: @escaping @Sendable () -> Void = {}
  ) {
    self.folders = folders
    self.loader = loader
    self.idleDuration = idleDuration
    self.allowsKeepLoaded = allowsKeepLoaded
    self.pause = pause
    self.beforeCommit = beforeCommit
  }

  /// Where the model is. Nil while there is none.
  nonisolated func use(modelAt folder: URL?) {
    shared.withLock {
      guard $0.model != folder else { return }
      $0.model = folder
      $0.stops += 1
    }
  }

  nonisolated var condition: EG1Condition {
    shared.withLock(\.model).map(condition(of:)) ?? .missing
  }

  nonisolated func condition(of model: URL) -> EG1Condition { folders.state(for: model) }

  nonisolated var isReady: Bool { condition == .ready }

  /// The next `prepare` makes the copy again after all.
  nonisolated func forgetFailure(of model: URL) { folders.forgetFailure(for: model) }

  /// Names this moment: an answer asked for since it ends when the engine is stopped.
  nonisolated var stamp: Int { shared.withLock(\.stops) }

  /// Ends what is running and lets go of the model, as for a memory warning.
  nonisolated func stop() {
    shared.withLock { $0.stops += 1 }
    Task { await unload() }
  }

  /// Lets go of every file, so that they can be removed. Nothing loads until a folder is named.
  nonisolated func release() async {
    shared.withLock {
      $0.model = nil
      $0.stops += 1
    }
    await unload()
  }

  var isLoaded: Bool { loaded != nil }

  func unload() {
    idleTimer?.cancel()
    idleTimer = nil
    loaded = nil
    loadedFrom = nil
  }

  /// Loads the model if it is not. False when it cannot be used.
  func load(since stamp: Int) -> Bool {
    let (folder, stops) = shared.withLock { ($0.model, $0.stops) }
    guard stops == stamp, let folder, folders.state(for: folder) == .ready else { return false }
    if loaded != nil, loadedFrom == folder { return true }
    unload()
    loaded = loader(folder.appending(path: "config.json"), folders.prepared(for: folder))
    guard loaded != nil else {
      if folders.ownsMarks { folders.unmark(for: folder) }
      return false
    }
    loadedFrom = folder
    rest()
    return true
  }

  func answer(
    system: String, user: String, maxTokens: Int, until deadline: ContinuousClock.Instant,
    since stamp: Int
  ) -> EG1Answer {
    guard load(since: stamp), let loaded else { return self.stamp == stamp ? .failed : .stopped }
    let answer = run(
      loaded, system: system, user: user, maxTokens: maxTokens, until: deadline, since: stamp)
    if answer == .failed { unload() } else { rest() }
    #if targetEnvironment(simulator)
      // Which model it was, for a check of an app update. Never in an app for an iPhone.
      Logger(subsystem: "com.enviouswispr.eg1", category: "simulator")
        .notice("answered by \(self.loadedFrom?.lastPathComponent ?? "none", privacy: .public)")
    #endif
    return answer
  }

  private func buildCopy(config: URL, copy: URL) -> Bool {
    let built = loader(config, copy)
    return built != nil
  }

  /// Writes the mark. A model that got ready is the one in use from the same moment, and what waits
  /// for an answer gets it from that one.
  private func publish(
    _ mark: EG1Folders.PreparedMark, using folder: URL? = nil, since stamp: Int
  ) -> Bool {
    beforeCommit()
    return shared.withLock { shared in
      guard shared.stops == stamp, !Task.isCancelled, (try? folders.commitMark(mark)) != nil
      else { return false }
      if let folder { shared.model = folder }
      return true
    }
  }

  /// Makes this model's copy, once for each model and engine, proves that it answers, and puts it in
  /// use. Until then, and when it fails, the one in use stays. Only while the app is on screen: it
  /// takes the most memory of all, and iOS may stop an app off screen in the middle of it. True when
  /// the model is ready.
  @discardableResult func prepare(modelAt folder: URL) -> Bool {
    let (current, stamp) = shared.withLock { ($0.model, $0.stops) }
    // None in use: the files are being let go of.
    guard current != nil else { return false }
    switch folders.state(for: folder) {
    case .ready:
      return shared.withLock {
        guard $0.stops == stamp else { return false }
        $0.model = folder
        return true
      }
    case .missing, .failed: return false
    case .unprepared: break
    }
    unload()
    defer { folders.endTry(for: folder) }
    // A copy that answers wrongly may have been made wrong, so it is made once more.
    for _ in 0..<2 {
      guard self.stamp == stamp, !Task.isCancelled, let copy = try? folders.beginTry(for: folder)
      else { return false }
      let config = folder.appending(path: "config.json")
      // The first load writes the copy. The second reads it, as every later load will.
      let built = buildCopy(config: config, copy: copy)
      guard self.stamp == stamp, !Task.isCancelled else { return false }
      guard built else { continue }
      let proofModel = loader(config, copy)
      guard self.stamp == stamp, !Task.isCancelled else { return false }
      guard let model = proofModel else { continue }
      let answer = run(
        model, system: EG1Prompt.system, user: EG1Prompt.user(Self.testText), maxTokens: 96,
        until: .now + .seconds(60), since: stamp)
      guard self.stamp == stamp, !Task.isCancelled else { return false }
      if proves(answer) {
        guard let mark = try? folders.prepareReadyMark(for: folder),
          publish(mark, using: folder, since: stamp)
        else { return false }
        loaded = model
        loadedFrom = folder
        rest()
        return true
      }
    }
    guard self.stamp == stamp, !Task.isCancelled,
      let failedMark = try? folders.prepareFailedMark(for: folder)
    else { return false }
    _ = publish(failedMark, since: stamp)
    return false
  }

  private func proves(_ answer: EG1Answer) -> Bool {
    guard case .finished(let text) = answer,
      let checked = EG1Checks.checked(text, of: Self.testText)?.lowercased()
    else { return false }
    return checked.contains("tuesday") && checked.contains("budget")
  }

  private func run(
    _ model: any EG1Model, system: String, user: String, maxTokens: Int,
    until deadline: ContinuousClock.Instant, since stamp: Int
  ) -> EG1Answer {
    func ended() -> EG1Answer? {
      if Task.isCancelled || self.stamp != stamp { return .stopped }
      return ContinuousClock.now < deadline ? nil : .timedOut
    }
    if let ended = ended() { return ended }
    guard model.start(system: system, user: user, maxTokens: maxTokens) else { return .refused }
    while true {
      if let ended = ended() { return ended }
      switch model.step() {
      case .more: continue
      case .stopped: return .finished(model.answer)
      case .capped: return .refused
      case .failed: return .failed
      }
    }
  }

  func finishPolish(allowsKeepLoaded: Bool? = nil) {
    guard isLoaded else {
      idleTimer?.cancel()
      idleTimer = nil
      return
    }
    if let duration = effectiveIdleDuration(allowsKeepLoaded: allowsKeepLoaded), duration <= .zero {
      unload()
    } else {
      rest(allowsKeepLoaded: allowsKeepLoaded)
    }
  }

  func refreshIdlePolicy(allowsKeepLoaded: Bool? = nil) {
    finishPolish(allowsKeepLoaded: allowsKeepLoaded)
  }

  private func effectiveIdleDuration(allowsKeepLoaded: Bool?) -> Duration? {
    let duration = idleDuration()
    guard allowsKeepLoaded ?? self.allowsKeepLoaded else {
      return duration ?? Self.idle
    }
    return duration
  }

  private func rest(allowsKeepLoaded: Bool? = nil) {
    idleTimer?.cancel()
    idleTimer = nil
    guard let duration = effectiveIdleDuration(allowsKeepLoaded: allowsKeepLoaded), duration > .zero
    else { return }
    idleTimer = Task { [pause] in
      guard (try? await pause(duration)) != nil, !Task.isCancelled else { return }
      unload()
    }
  }
}
