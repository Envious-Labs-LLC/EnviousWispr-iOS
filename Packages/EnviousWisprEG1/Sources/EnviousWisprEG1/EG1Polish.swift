import EnviousWisprCore
import EnviousWisprDictation
import Foundation

/// What runs EG-1: `EG1Polish` on an iPhone, and a stand-in in the Simulator and in tests.
public protocol EG1Running: Sendable {
  var isReady: Bool { get }
  var condition: EG1Condition { get }
  /// The same for a model that is not the one in use.
  func condition(of model: URL) -> EG1Condition
  /// Where the five model files are, or nil when there are none.
  func use(modelAt folder: URL?)
  /// Makes this model ready, once, and then puts it in use. Until then the one in use goes on. Only
  /// while the app is on screen. It takes seconds.
  @discardableResult func prepare(modelAt folder: URL) async -> Bool
  /// A copy of this model that failed is made again by the next `prepare`.
  func forgetFailure(of model: URL)
  /// For a memory warning: ends what is running and lets go of the model.
  func stop()
  /// Before the model is removed. Returns once no file of it is in use.
  func release() async
  func polish(_ text: String, locale: Locale) async -> CloudPolishResult
}

extension EG1Running {
  /// Which of these models answers: the first, so the newest, that is ready. The app and the
  /// keyboard both go by it, and it only looks.
  func ready(among models: [URL]) -> URL? { models.first { condition(of: $0) == .ready } }
}

/// EG-1 Micro on this iPhone: the engine behind the app's on-device polish.
public final class EG1Polish: EG1Running {
  /// All the parts of one dictation. The dictation itself gives up a second later, so that the
  /// parts done in time are not lost with the rest.
  private let budget: Duration
  private let engine: EG1Engine
  private let allowsKeepLoaded: Bool

  /// `cacheRoot` holds the copy MNN makes of the model. The model itself lies wherever
  /// `use(modelAt:)` says.
  public convenience init(
    cacheRoot: URL,
    allowsKeepLoaded: Bool = false,
    idleDuration: @escaping @Sendable () -> Duration? = { .seconds(60) }
  ) {
    let folders = EG1Folders(cacheRoot: cacheRoot, key: MNNModel.key)
    self.init(
      engine: EG1Engine(
        folders: folders,
        loader: { MNNModel(config: $0, prepared: $1) },
        idleDuration: idleDuration,
        allowsKeepLoaded: allowsKeepLoaded),
      allowsKeepLoaded: allowsKeepLoaded)
  }

  /// For the keyboard: reads the model and the copy the app made, and changes neither.
  convenience init(readingFrom cacheRoot: URL, budget: Duration) {
    var folders = EG1Folders(cacheRoot: cacheRoot, key: MNNModel.key)
    folders.ownsMarks = false
    self.init(
      engine: EG1Engine(
        folders: folders,
        loader: { MNNModel(config: $0, prepared: $1) },
        allowsKeepLoaded: false),
      budget: budget, allowsKeepLoaded: false)
  }

  init(engine: EG1Engine, budget: Duration = .seconds(9), allowsKeepLoaded: Bool = false) {
    self.engine = engine
    self.budget = budget
    self.allowsKeepLoaded = allowsKeepLoaded
  }

  public var isReady: Bool { engine.isReady }

  public var condition: EG1Condition { engine.condition }

  public func condition(of model: URL) -> EG1Condition { engine.condition(of: model) }

  public func use(modelAt folder: URL?) { engine.use(modelAt: folder) }

  @discardableResult public func prepare(modelAt folder: URL) async -> Bool {
    await engine.prepare(modelAt: folder)
  }

  public func forgetFailure(of model: URL) { engine.forgetFailure(of: model) }

  public func stop() { engine.stop() }

  public func release() async { await engine.release() }

  public func refreshIdlePolicy() async {
    await engine.refreshIdlePolicy(allowsKeepLoaded: allowsKeepLoaded)
  }

  public func polish(_ text: String, locale: Locale) async -> CloudPolishResult {
    let stamp = engine.stamp
    let clock = ContinuousClock()
    let deadline = clock.now + budget
    guard await engine.load(since: stamp) else {
      return CloudPolishResult(text: text, didPolish: false, fallbackReason: .modelUnavailable)
    }
    let result = await polishLoaded(
      text, locale: locale, stamp: stamp, clock: clock, deadline: deadline)
    await engine.finishPolish(allowsKeepLoaded: allowsKeepLoaded)
    return result
  }

  private func polishLoaded(
    _ text: String, locale: Locale, stamp: Int, clock: ContinuousClock,
    deadline: ContinuousClock.Instant
  ) async -> CloudPolishResult {
    // The last check that turned a part's answer down.
    var refusal: String?
    func unpolished(_ reason: CloudPolishFallbackReason) -> CloudPolishResult {
      CloudPolishResult(
        text: text, didPolish: false, fallbackReason: reason, guardTripped: refusal)
    }

    let parts = EG1Parts.split(text)
    var answers = [String?](repeating: nil, count: parts.count)
    let started = clock.now
    var charactersRun = 0
    parts: for (index, part) in parts.enumerated() {
      // A short leftover part is held to the same rule as a short dictation.
      if parts.count > 1, !AIPolish.isLongEnough(part.text, locale: locale) { continue }
      // A later part runs only when this dictation's own speed says that it fits.
      if charactersRun > 0 {
        let needed = (clock.now - started) * (Double(part.text.utf16.count) * 1.25)
        if needed / Double(charactersRun) > deadline - clock.now { break }
      }
      let answer = await engine.answer(
        system: EG1Prompt.system(for: locale), user: EG1Prompt.user(part.text),
        maxTokens: EG1Prompt.maxTokens(for: part.text), until: deadline, since: stamp)
      switch answer {
      case .finished(let raw):
        switch EG1Checks.result(raw, of: part.text) {
        case .success(let checked)
        where parts.count > 1 && EG1Parts.addsLoneListItem(part.text, checked):
          refusal = "loneListItem"
        case .success(let checked): answers[index] = checked
        case .failure(let reason): refusal = reason.rawValue
        }
      case .refused: break
      case .timedOut:
        if answers.contains(where: { $0 != nil }) { break parts }
        return unpolished(.timedOut)
      case .stopped: return unpolished(.cancelled)
      case .failed: return unpolished(.modelUnavailable)
      }
      charactersRun += part.text.utf16.count
    }
    guard answers.contains(where: { $0 != nil }) else { return unpolished(.outputRejected) }
    return CloudPolishResult(
      text: EG1Parts.join(parts, answers: answers), didPolish: true, guardTripped: refusal)
  }
}
