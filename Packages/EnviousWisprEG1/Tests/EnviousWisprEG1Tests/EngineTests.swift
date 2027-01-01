import EnviousWisprCore
import Foundation
import Synchronization
import Testing

@testable import EnviousWisprEG1

/// Stands in for the loaded model: it answers with what `reply` makes of the dictation.
private final class EchoModel: EG1Model {
  private let reply: @Sendable (String) -> String?
  private let gone: AsyncStream<Void>.Continuation
  private var pending: String?

  init(_ reply: @escaping @Sendable (String) -> String?, gone: AsyncStream<Void>.Continuation) {
    self.reply = reply
    self.gone = gone
  }

  deinit { gone.yield() }

  func start(system: String, user: String, maxTokens: Int) -> Bool {
    pending = reply(
      String(user.dropFirst("<TRANSCRIPT>\n".count).dropLast("\n</TRANSCRIPT>".count)))
    return true
  }

  /// A nil reply never ends, like a model that goes on writing.
  func step() -> EG1Step { pending == nil ? .more : .stopped }

  var answer: String { pending ?? "" }
}

/// Stands in for the wait after which an idle model goes: it ends when the test says so.
private final class IdleClock: Sendable {
  private struct State {
    var woken = false
    var waiting: [UUID: AsyncStream<Void>.Continuation] = [:]
    var durations: [Duration] = []
    var pauseWaiters: [AsyncStream<Bool>.Continuation] = []
  }

  private let state = Mutex(State())

  var recordedDurations: [Duration] { state.withLock(\.durations) }

  func pause(for duration: Duration = EG1Engine.idle) async throws {
    let id = UUID()
    let (stream, continuation) = AsyncStream.makeStream(of: Void.self)

    await withTaskCancellationHandler {
      let shouldWait = state.withLock {
        guard !Task.isCancelled else { return false }
        $0.durations.append(duration)
        if !$0.woken { $0.waiting[id] = continuation }
        let waiters = $0.pauseWaiters
        $0.pauseWaiters = []
        for waiter in waiters {
          waiter.yield(true)
          waiter.finish()
        }
        return !$0.woken
      }
      if shouldWait { for await _ in stream {} }
    } onCancel: {
      let removed = state.withLock { $0.waiting.removeValue(forKey: id) }
      removed?.finish()
    }

    try Task.checkCancellation()
  }

  func waitUntilPaused() async {
    let (stream, continuation) = AsyncStream.makeStream(of: Bool.self)
    let alreadyPaused = state.withLock {
      if !$0.waiting.isEmpty { return true }
      $0.pauseWaiters.append(continuation)
      return false
    }
    guard !alreadyPaused else { return }
    let giveUp = Task {
      // deadline-fallback: bounds test hang if no timer registers
      try await Task.sleep(for: .seconds(30))
      continuation.yield(false)
      continuation.finish()
    }
    defer { giveUp.cancel() }
    var iterator = stream.makeAsyncIterator()
    if await iterator.next() == false {
      Issue.record("Timed out waiting for IdleClock pause")
    }
  }

  func wake() {
    state.withLock {
      $0.woken = true
      let waiting = $0.waiting.values
      $0.waiting = [:]
      for continuation in waiting { continuation.finish() }
    }
  }
}

private final class Count: Sendable {
  private let value = Mutex(0)
  var now: Int { value.withLock { $0 } }
  @discardableResult func add() -> Int {
    value.withLock {
      $0 += 1
      return $0
    }
  }
}

private final class EngineRef: Sendable {
  let value = Mutex<EG1Engine?>(nil)
}

/// A model folder and the engine over it, as the app has them.
private struct Bench {
  let root: URL
  let engine: EG1Engine
  let loads = Count()
  let clock = IdleClock()
  /// One element for each model let go of.
  let gone = AsyncStream.makeStream(of: Void.self)
  let folders: EG1Folders

  var model: URL { root.appending(path: "revision-1") }
  var copy: URL { folders.prepared(for: model) }

  init(
    root: URL = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString),
    brokenLoad: Bool = false,
    idleDuration: @escaping @Sendable () -> Duration? = { EG1Engine.idle },
    allowsKeepLoaded: Bool = true,
    reply: @escaping @Sendable (String) -> String? = { $0 },
    onLoad: @escaping @Sendable (_ loadCount: Int, _ engine: EG1Engine?) -> Void = { _, _ in },
    beforeCommit: @escaping @Sendable (_ engine: EG1Engine?) -> Void = { _ in }
  ) throws {
    self.root = root
    folders = EG1Folders(cacheRoot: root, key: "test")
    let ref = EngineRef()
    let (loads, clock, continuation) = (loads, clock, gone.continuation)
    engine = EG1Engine(
      folders: folders,
      loader: { _, prepared in
        let loadCount = loads.add()
        guard !brokenLoad else {
          onLoad(loadCount, ref.value.withLock { $0 })
          return nil
        }
        // As MNN does, the first load leaves its copy of the weights behind.
        FileManager.default.createFile(
          atPath: prepared.appending(path: "weights.static").path, contents: Data("copy".utf8))
        onLoad(loadCount, ref.value.withLock { $0 })
        return EchoModel(reply, gone: continuation)
      },
      idleDuration: idleDuration,
      allowsKeepLoaded: allowsKeepLoaded,
      pause: { try await clock.pause(for: $0) },
      beforeCommit: { beforeCommit(ref.value.withLock { $0 }) })
    ref.value.withLock { $0 = engine }
    try FileManager.default.createDirectory(at: model, withIntermediateDirectories: true)
    for name in EG1Folders.modelFiles { try Data(name.utf8).write(to: model.appending(path: name)) }
    engine.use(modelAt: model)
  }

  func prepare() async -> Bool { await engine.prepare(modelAt: model) }

  func remove() { try? FileManager.default.removeItem(at: root) }
}

struct EngineTests {
  /// GitHub's Macs are virtual machines, whose disks refuse a protection class.
  private static let diskProtectsFiles: Bool = {
    let probe = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: probe) }
    do {
      try Data().write(to: probe)
      try FileManager.default.setAttributes(
        [.protectionKey: FileProtectionType.complete], ofItemAtPath: probe.path)
      return true
    } catch {
      return false
    }
  }()

  @Test func preparingMakesTheModelReadyOnce() async throws {
    let bench = try Bench()
    defer { bench.remove() }
    #expect(!bench.engine.isReady)
    #expect(await bench.prepare())
    #expect(bench.engine.isReady)
    #expect(bench.loads.now == 2)
    #expect(await bench.prepare())
    #expect(bench.loads.now == 2)
    let backup = try bench.copy.resourceValues(forKeys: [.isExcludedFromBackupKey])
    #expect(backup.isExcludedFromBackup == true)
  }

  /// One that ends while an app update's model is being made ready waits for it.
  @Test func aDictationBegunDuringThePreparationIsPolished() async throws {
    let waiting = Mutex<Task<CloudPolishResult, Never>?>(nil)
    let bench = try Bench(onLoad: { count, engine in
      guard count == 1, let engine else { return }
      let polish = EG1Polish(engine: engine)
      // At once, up to where it waits for the engine.
      let task = Task.immediate {
        await polish.polish("we all met tuesday", locale: Locale(identifier: "en"))
      }
      waiting.withLock { $0 = task }
    })
    defer { bench.remove() }
    #expect(await bench.prepare())
    let result = try #require(await waiting.withLock(\.self)?.value)
    #expect(result.didPolish)
  }

  /// The same with an earlier model, which polishes it when the new one does not get ready.
  @Test(arguments: [true, false])
  func aDictationBegunWhileANewModelIsMadeReadyIsPolished(works: Bool) async throws {
    let waiting = Mutex<Task<CloudPolishResult, Never>?>(nil)
    let isNew = Mutex(false)
    let bench = try Bench(
      reply: { text in
        text == EG1Engine.testText && isNew.withLock(\.self) && !works ? "!!!!" : text
      },
      onLoad: { _, engine in
        guard isNew.withLock(\.self), waiting.withLock({ $0 == nil }), let engine else { return }
        let polish = EG1Polish(engine: engine)
        let task = Task.immediate {
          await polish.polish("we all met tuesday", locale: Locale(identifier: "en"))
        }
        waiting.withLock { $0 = task }
      })
    defer { bench.remove() }
    #expect(await bench.prepare())
    let new = bench.root.appending(path: "revision-2")
    try FileManager.default.copyItem(at: bench.model, to: new)

    isNew.withLock { $0 = true }
    #expect(await bench.engine.prepare(modelAt: new) == works)
    let result = try #require(await waiting.withLock(\.self)?.value)
    #expect(result.didPolish)
  }

  /// The model of an app update is made ready while the earlier one can still answer.
  @Test(arguments: [true, false])
  func aNewModelLeavesTheEarlierOnesCopy(works: Bool) async throws {
    let answers = Mutex(true)
    let bench = try Bench(reply: { answers.withLock(\.self) ? $0 : "!!!!" })
    defer { bench.remove() }
    #expect(await bench.prepare())
    let new = bench.root.appending(path: "revision-2")
    try FileManager.default.copyItem(at: bench.model, to: new)
    // A copy that no model here answers from.
    let stray = bench.root.appending(path: "prepared-revision-0-test")
    try FileManager.default.createDirectory(at: stray, withIntermediateDirectories: true)
    #expect(bench.engine.condition(of: new) == .unprepared)

    answers.withLock { $0 = works }
    #expect(await bench.engine.prepare(modelAt: new) == works)
    #expect(bench.engine.condition(of: new) == (works ? .ready : .failed))
    #expect(bench.engine.condition(of: bench.model) == .ready)
    #expect(!FileManager.default.fileExists(atPath: stray.path))
  }

  @Test(.enabled(if: diskProtectsFiles))
  func theCopyStaysReadableWhileTheIPhoneIsLocked() async throws {
    let bench = try Bench()
    defer { bench.remove() }
    // A stricter folder around ours would be inherited by anything left to the default.
    try FileManager.default.setAttributes(
      [.protectionKey: FileProtectionType.complete], ofItemAtPath: bench.root.path)
    #expect(await bench.prepare())
    for name in ["", "weights.static", "ready.json"] {
      let path = bench.copy.appending(path: name).path
      let protection = try FileManager.default.attributesOfItem(atPath: path)[.protectionKey]
      #expect(
        protection as? FileProtectionType == .completeUntilFirstUserAuthentication, "\(name)")
    }
  }

  @Test func aCopyThatAnswersWronglyIsMadeOnceMoreAndThenGivenUp() async throws {
    let bench = try Bench(reply: { _ in "!!!!" })
    defer { bench.remove() }
    #expect(await bench.prepare() == false)
    #expect(bench.loads.now == 4)
    #expect(!bench.engine.isReady)
    #expect(await bench.prepare() == false)
    #expect(bench.loads.now == 4)
    // Other model files are worth another try.
    try Data("new".utf8).write(to: bench.model.appending(path: "llm.mnn"))
    #expect(await bench.prepare() == false)
    #expect(bench.loads.now == 8)
  }

  @Test func aCopyThatDoesNotMatchItsMarkIsNotRead() async throws {
    let bench = try Bench()
    defer { bench.remove() }
    #expect(await bench.prepare())
    try Data().write(to: bench.copy.appending(path: "weights.static"))
    #expect(!bench.engine.isReady)
    #expect(await bench.prepare())
    #expect(bench.engine.isReady)
  }

  @Test func theModelGoesWhenItIsIdle() async throws {
    let bench = try Bench()
    defer { bench.remove() }
    #expect(await bench.prepare())
    var gone = bench.gone.stream.makeAsyncIterator()
    // The load that only wrote the copy.
    await gone.next()
    #expect(await bench.engine.isLoaded)
    let continuation = bench.gone.continuation
    let giveUp = Task {
      try await Task.sleep(for: .seconds(30))  // deadline-fallback: bounds the wait below
      continuation.finish()
    }
    defer { giveUp.cancel() }
    bench.clock.wake()
    #expect(await gone.next() != nil)
    #expect(await !bench.engine.isLoaded)
    #expect(bench.engine.isReady)
  }

  @Test func lettingGoLoadsNothingUntilAFolderIsNamedAgain() async throws {
    let bench = try Bench()
    defer { bench.remove() }
    #expect(await bench.prepare())
    await bench.engine.release()
    #expect(await !bench.engine.isLoaded)
    #expect(!bench.engine.isReady)
    #expect(await bench.engine.load(since: bench.engine.stamp) == false)
    bench.engine.use(modelAt: bench.model)
    #expect(await bench.engine.load(since: bench.engine.stamp))
  }

  @Test(arguments: [true, false])
  func anEndlessAnswerStopsWhenCancelledOrToldTo(cancels: Bool) async throws {
    let bench = try Bench(reply: { $0 == EG1Engine.testText ? $0 : nil })
    defer { bench.remove() }
    #expect(await bench.prepare())
    let (engine, stamp) = (bench.engine, bench.engine.stamp)
    let answering = Task {
      await engine.answer(
        system: "", user: EG1Prompt.user("go on"), maxTokens: 8, until: .now + .seconds(30),
        since: stamp)
    }
    if cancels { answering.cancel() } else { engine.stop() }
    #expect(await answering.value == .stopped)
  }

  @Test func stoppingDuringFirstBuildLoadSkipsProofAndAllowsRetry() async throws {
    let bench = try Bench(onLoad: { loadCount, engine in
      if loadCount == 1 { engine?.stop() }
    })
    defer { bench.remove() }
    #expect(await bench.prepare() == false)
    #expect(bench.loads.now == 1)
    // The app was not closed, so its next start tries again by itself.
    #expect(EG1Folders(cacheRoot: bench.root, key: "test").state(for: bench.model) == .unprepared)
    #expect(!FileManager.default.fileExists(atPath: bench.copy.appending(path: "ready.json").path))
    #expect(!FileManager.default.fileExists(atPath: bench.copy.appending(path: "failed.json").path))
    #expect(!bench.engine.isReady)
    #expect(await bench.prepare())
    #expect(bench.loads.now == 3)
    #expect(bench.engine.isReady)
    #expect(FileManager.default.fileExists(atPath: bench.copy.appending(path: "ready.json").path))
  }

  /// iOS closes an app that takes too much memory without a word. Every opening then tried again,
  /// and could be closed again.
  @Test(arguments: [1, 2])
  func aTryThatTheAppWasClosedInWaitsForThePerson(load: Int) async throws {
    let left = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let root = Mutex<URL?>(nil)
    let during = Mutex<EG1Condition?>(nil)
    let bench = try Bench(onLoad: { loadCount, engine in
      guard loadCount == load, let root = root.withLock(\.self) else { return }
      during.withLock { $0 = engine?.condition }
      // What is on the iPhone at this moment is what the next opening finds.
      try? FileManager.default.copyItem(at: root, to: left)
    })
    defer { bench.remove() }
    root.withLock { $0 = bench.root }
    #expect(await bench.prepare())
    #expect(during.withLock(\.self) == .unprepared, "this try is still going on")
    let next = try Bench(root: left)
    defer { next.remove() }
    #expect(next.engine.condition == .failed)
    #expect(await next.prepare() == false)
    #expect(next.loads.now == 0)
    next.engine.forgetFailure(of: next.model)
    #expect(await next.prepare())
    #expect(EG1Folders(cacheRoot: left, key: "test").state(for: next.model) == .ready)
  }

  @Test func cancellingPrepareMidProofLeavesUnpreparedAndAllowsRetry() async throws {
    let cancelledOnce = Mutex(false)
    let bench = try Bench(reply: { text in
      let shouldCancel = cancelledOnce.withLock { alreadyCancelled in
        guard !alreadyCancelled else { return false }
        alreadyCancelled = true
        return true
      }
      if shouldCancel { withUnsafeCurrentTask { $0?.cancel() } }
      return text
    })
    defer { bench.remove() }
    let task = Task { await bench.prepare() }
    #expect(await task.value == false)
    #expect(bench.loads.now == 2)
    #expect(!FileManager.default.fileExists(atPath: bench.copy.appending(path: "ready.json").path))
    #expect(!FileManager.default.fileExists(atPath: bench.copy.appending(path: "failed.json").path))
    #expect(bench.folders.state(for: bench.model) == .unprepared)
    #expect(!bench.engine.isReady)
    #expect(await bench.prepare())
    #expect(bench.loads.now == 4)
    #expect(bench.engine.isReady)
  }

  @Test func partialCacheWithoutReadyMarkIsRecoveredOnPrepare() async throws {
    let bench = try Bench()
    defer { bench.remove() }
    try FileManager.default.createDirectory(at: bench.copy, withIntermediateDirectories: true)
    try Data("partial".utf8).write(to: bench.copy.appending(path: "0_0_0_0_0.static"))
    try Data("sync".utf8).write(to: bench.copy.appending(path: "0_0_0_0_sync.static"))
    #expect(!bench.engine.isReady)
    #expect(bench.folders.state(for: bench.model) == .unprepared)
    #expect(await bench.prepare())
    #expect(bench.engine.isReady)
    #expect(
      !FileManager.default.fileExists(atPath: bench.copy.appending(path: "0_0_0_0_0.static").path))
    #expect(
      !FileManager.default.fileExists(
        atPath: bench.copy.appending(path: "0_0_0_0_sync.static").path))
    #expect(FileManager.default.fileExists(atPath: bench.copy.appending(path: "ready.json").path))
  }

  @Test func fiveMinuteIdlePolicyArmsFiveMinuteTimerAndUnloadsOnWake() async throws {
    let bench = try Bench(idleDuration: { .seconds(300) })
    defer { bench.remove() }
    #expect(await bench.prepare())
    var gone = bench.gone.stream.makeAsyncIterator()
    await gone.next()
    await bench.clock.waitUntilPaused()
    #expect(bench.clock.recordedDurations == [.seconds(300)])
    #expect(await bench.engine.isLoaded)

    let continuation = bench.gone.continuation
    let giveUp = Task {
      try await Task.sleep(for: .seconds(30))  // deadline-fallback: bounds the wait below
      continuation.finish()
    }
    defer { giveUp.cancel() }
    bench.clock.wake()
    #expect(await gone.next() != nil)
    #expect(await !bench.engine.isLoaded)
  }

  @Test func alwaysKeepLoadedSkipsIdleTimerUntilStopOrRelease() async throws {
    let bench = try Bench(idleDuration: { nil }, allowsKeepLoaded: true)
    defer { bench.remove() }
    #expect(await bench.prepare())
    var gone = bench.gone.stream.makeAsyncIterator()
    // The load that only wrote the copy.
    await gone.next()
    #expect(await bench.engine.isLoaded)
    #expect(bench.clock.recordedDurations.isEmpty)

    let continuation = bench.gone.continuation
    let giveUp = Task {
      try await Task.sleep(for: .seconds(30))  // deadline-fallback: bounds the wait below
      continuation.finish()
    }
    defer { giveUp.cancel() }
    bench.engine.stop()
    #expect(await gone.next() != nil)
    #expect(await !bench.engine.isLoaded)

    #expect(await bench.engine.load(since: bench.engine.stamp))
    #expect(await bench.engine.isLoaded)
    #expect(bench.clock.recordedDurations.isEmpty)

    await bench.engine.release()
    #expect(await !bench.engine.isLoaded)
  }

  @Test func refreshIdlePolicyAppliesChangesWhenLoadedAndNoOpsWhenUnloaded() async throws {
    let current = Mutex<Duration?>(nil)
    let bench = try Bench(idleDuration: { current.withLock(\.self) }, allowsKeepLoaded: true)
    defer { bench.remove() }

    await bench.engine.refreshIdlePolicy()
    #expect(await !bench.engine.isLoaded)
    #expect(bench.clock.recordedDurations.isEmpty)

    #expect(await bench.prepare())
    #expect(await bench.engine.isLoaded)
    #expect(bench.clock.recordedDurations.isEmpty)

    current.withLock { $0 = .seconds(60) }
    await bench.engine.refreshIdlePolicy()
    await bench.clock.waitUntilPaused()
    #expect(bench.clock.recordedDurations == [.seconds(60)])
    #expect(await bench.engine.isLoaded)

    current.withLock { $0 = .zero }
    await bench.engine.refreshIdlePolicy()
    #expect(await !bench.engine.isLoaded)
  }

  @Test func stopAtCommitPointPreventsReadyMarkPublication() async throws {
    let stoppedOnce = Mutex(false)
    let bench = try Bench(beforeCommit: { engine in
      let shouldStop = stoppedOnce.withLock { alreadyStopped in
        guard !alreadyStopped else { return false }
        alreadyStopped = true
        return true
      }
      if shouldStop { engine?.stop() }
    })
    defer { bench.remove() }
    #expect(await bench.prepare() == false)
    #expect(bench.loads.now == 2)
    #expect(!FileManager.default.fileExists(atPath: bench.copy.appending(path: "ready.json").path))
    #expect(!FileManager.default.fileExists(atPath: bench.copy.appending(path: "failed.json").path))
    #expect(!bench.engine.isReady)
    #expect(await bench.prepare())
    #expect(bench.loads.now == 4)
    #expect(bench.engine.isReady)
    #expect(FileManager.default.fileExists(atPath: bench.copy.appending(path: "ready.json").path))
  }
}

struct PolishTests {
  private let long = (1...12)
    .map { "This is sentence number \($0) of a rather long dictation today." }
    .joined(separator: " ")
  private let english = Locale(identifier: "en_US")

  private static let shorter: @Sendable (String) -> String? = {
    $0.replacingOccurrences(of: "rather ", with: "")
  }

  @Test func everyPartIsPolishedAndPutBackInOrder() async throws {
    let bench = try Bench(reply: Self.shorter)
    defer { bench.remove() }
    let polish = EG1Polish(engine: bench.engine)
    let notReady = await polish.polish(long, locale: english)
    #expect(notReady.text == long)
    #expect(!notReady.didPolish)
    #expect(await bench.prepare())
    let result = await polish.polish(long, locale: english)
    #expect(result.didPolish)
    #expect(result.text == Self.shorter(long))
  }

  @Test func theModelIsGivenNeverMindAsTwoWords() async throws {
    let said = "The van leaves from the north gate. Nevermind, the van leaves from the school."
    let bench = try Bench(reply: {
      $0.contains("Never mind,") ? "The van leaves from the school." : $0
    })
    defer { bench.remove() }
    let polish = EG1Polish(engine: bench.engine)
    #expect(await bench.prepare())
    let result = await polish.polish(said, locale: english)
    #expect(result.text == "The van leaves from the school.")
  }

  @Test func aCommandNamedNevermindReachesTheModelAsDictated() async throws {
    let said = "um please run /nevermind to dismiss the reminder on my phone"
    let bench = try Bench(reply: {
      $0.contains("/nevermind to")
        ? "Please run /nevermind to dismiss the reminder on my phone." : $0
    })
    defer { bench.remove() }
    let polish = EG1Polish(engine: bench.engine)
    #expect(await bench.prepare())
    let result = await polish.polish(said, locale: english)
    #expect(result.text == "Please run /nevermind to dismiss the reminder on my phone.")
  }

  @Test func whenALaterPartRunsOutOfTimeTheOnesDoneAreKept() async throws {
    let bench = try Bench(reply: { $0.contains("number 9 ") ? nil : Self.shorter($0) })
    defer { bench.remove() }
    let polish = EG1Polish(engine: bench.engine, budget: .seconds(1))
    #expect(await bench.prepare())
    let result = await polish.polish(long, locale: english)
    #expect(result.didPolish)
    #expect(result.text.contains("number 1 of a long"))
    #expect(result.text.contains("number 9 of a rather long"))
    #expect(Self.shorter(result.text) == Self.shorter(long))
  }

  @Test func aModelThatDoesNotLoadLeavesTheWords() async throws {
    let bench = try Bench(brokenLoad: true)
    defer { bench.remove() }
    let polish = EG1Polish(engine: bench.engine)
    #expect(await bench.prepare() == false)
    #expect(
      await polish.polish(long, locale: english)
        == CloudPolishResult(text: long, didPolish: false, fallbackReason: .modelUnavailable))
  }

  /// What the page's "Try again" goes by.
  @Test func aFailedLoadIsNotTriedAgainUntilItIsForgotten() async throws {
    let bench = try Bench(brokenLoad: true)
    defer { bench.remove() }
    #expect(await bench.prepare() == false)
    #expect(bench.engine.condition == .failed)
    let loads = bench.loads.now
    #expect(await bench.prepare() == false)
    #expect(bench.loads.now == loads)
    bench.engine.forgetFailure(of: bench.model)
    #expect(bench.engine.condition == .unprepared)
    #expect(await bench.prepare() == false)
    #expect(bench.loads.now > loads, "it is tried from the start again")
    #expect(bench.engine.condition == .failed)
  }

  @Test func immediatePolicyKeepsModelLoadedAcrossMultiPartPolishAndUnloadsAfterFinish()
    async throws
  {
    let bench = try Bench(idleDuration: { .zero }, reply: Self.shorter)
    defer { bench.remove() }
    let polish = EG1Polish(engine: bench.engine)
    #expect(await bench.prepare())
    let loadsAfterPrepare = bench.loads.now
    #expect(await !bench.engine.isLoaded)

    let result = await polish.polish(long, locale: english)
    #expect(result.didPolish)
    #expect(result.text == Self.shorter(long))
    #expect(bench.loads.now == loadsAfterPrepare + 1)
    #expect(await !bench.engine.isLoaded)
    #expect(bench.clock.recordedDurations.isEmpty)
  }

  @Test func immediatePolicyUnloadsEvenWhenPolishOutputIsRejected() async throws {
    let bench = try Bench(
      idleDuration: { .zero },
      reply: { $0 == EG1Engine.testText ? $0 : "" })
    defer { bench.remove() }
    let polish = EG1Polish(engine: bench.engine)
    #expect(await bench.prepare())
    let loadsAfterPrepare = bench.loads.now
    #expect(await !bench.engine.isLoaded)

    let result = await polish.polish("We met at noon on Tuesday.", locale: english)
    #expect(!result.didPolish)
    #expect(result.fallbackReason == .outputRejected)
    #expect(bench.loads.now == loadsAfterPrepare + 1)
    #expect(await !bench.engine.isLoaded)
  }

  @Test func allowsKeepLoadedFalseClampsAlwaysKeepToSixtySeconds() async throws {
    let storeFolder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: storeFolder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: storeFolder) }
    let store = ModelUnloadPolicyStore(rootURL: storeFolder)
    try store.write(ModelUnloadPolicySettings(policy: .alwaysKeep))
    #expect(ModelUnloadPolicyStore.idleDuration(from: store) == nil)

    let bench = try Bench(
      idleDuration: { ModelUnloadPolicyStore.idleDuration(from: store) },
      allowsKeepLoaded: false,
      reply: Self.shorter)
    defer { bench.remove() }
    let polish = EG1Polish(engine: bench.engine)
    #expect(await bench.prepare())
    await bench.clock.waitUntilPaused()
    var gone = bench.gone.stream.makeAsyncIterator()
    // The load that only wrote the copy.
    await gone.next()

    let result = await polish.polish("This is a rather short sentence today.", locale: english)
    #expect(result.didPolish)
    await bench.clock.waitUntilPaused()
    #expect(bench.clock.recordedDurations.count >= 2)
    #expect(bench.clock.recordedDurations.allSatisfy { $0 == .seconds(60) })
    #expect(await bench.engine.isLoaded)

    let continuation = bench.gone.continuation
    let giveUp = Task {
      try await Task.sleep(for: .seconds(30))  // deadline-fallback: bounds the wait below
      continuation.finish()
    }
    defer { giveUp.cancel() }
    bench.clock.wake()
    #expect(await gone.next() != nil)
    #expect(await !bench.engine.isLoaded)
  }

  @Test func storeAlwaysKeepRemainsLoadedWhenAllowsKeepLoadedTrue() async throws {
    let storeFolder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: storeFolder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: storeFolder) }
    let store = ModelUnloadPolicyStore(rootURL: storeFolder)
    try store.write(ModelUnloadPolicySettings(policy: .alwaysKeep))

    let bench = try Bench(
      idleDuration: { ModelUnloadPolicyStore.idleDuration(from: store) },
      allowsKeepLoaded: true,
      reply: Self.shorter)
    defer { bench.remove() }
    let polish = EG1Polish(engine: bench.engine)
    #expect(await bench.prepare())
    #expect(await bench.engine.isLoaded)

    let result = await polish.polish("This is a rather short sentence today.", locale: english)
    #expect(result.didPolish)
    #expect(await bench.engine.isLoaded)
    #expect(bench.clock.recordedDurations.isEmpty)
  }

  @Test func livePolicySwitchViaEG1PolishRefreshIdlePolicy() async throws {
    let policy = Mutex<Duration?>(nil)
    let bench = try Bench(
      idleDuration: { policy.withLock(\.self) }, allowsKeepLoaded: true, reply: Self.shorter)
    defer { bench.remove() }
    let polish = EG1Polish(engine: bench.engine)
    #expect(await bench.prepare())

    let result = await polish.polish("This is a rather short sentence today.", locale: english)
    #expect(result.didPolish)
    #expect(await bench.engine.isLoaded)
    #expect(bench.clock.recordedDurations.isEmpty)

    policy.withLock { $0 = .seconds(60) }
    await polish.refreshIdlePolicy()
    await bench.clock.waitUntilPaused()
    #expect(bench.clock.recordedDurations == [.seconds(60)])
    #expect(await bench.engine.isLoaded)

    policy.withLock { $0 = .zero }
    await polish.refreshIdlePolicy()
    #expect(await !bench.engine.isLoaded)
  }
}
