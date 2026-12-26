import EnviousWisprCore
import Foundation
import Synchronization
import Testing

@testable import EnviousWisprDictation

/// What the keyboard asks of the app's dictation, and the app of the keyboard's. As in
/// `SavedDictationTests`, each session is a process of its own to the store on disk.
@MainActor final class OutsideRequestTests {
  typealias Process = SavedDictationTests.Keyboard

  let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  let suite = "outside-\(UUID().uuidString)"
  /// Stands still, or a slow Mac would make a recording look abandoned.
  let now = Date()
  let toApp: OutsideRequests
  let toKeyboard: OutsideRequests

  init() throws {
    let defaults = try #require(UserDefaults(suiteName: suite))
    toApp = OutsideRequests(defaults: defaults, to: .app)
    toKeyboard = OutsideRequests(defaults: defaults, to: .keyboard)
  }

  isolated deinit {
    try? FileManager.default.removeItem(at: folder)
    UserDefaults.standard.removePersistentDomain(forName: suite)
  }

  /// `age` puts every sign of life that long in the past.
  private func store(staleAfter: TimeInterval = 60, age: TimeInterval = 0) -> DictationStore {
    DictationStore(rootURL: folder, staleAfter: staleAfter, now: { [now] in now - age })
  }

  private func app(_ answers: Result<String, SpeechFailure>...) -> Process {
    Process(store(), answers, owner: .app)
  }

  /// The app as it is before a press, waiting as `pause` says for the keyboard's answer.
  private func pressedApp(pause: @escaping DictationSession.Pause) -> DictationSession {
    DictationSession(
      microphone: FakeMicrophone(), speech: FakeSpeech(),
      journal: DictationJournal(store: store(staleAfter: 10), owner: .app), pause: pause)
  }

  @Test func aRequestIsTakenOnceByTheDictationItNames() {
    let id = UUID()
    toApp.send(.cancel, to: id)
    #expect(toApp.take(for: UUID()) == nil)
    #expect(toApp.isWaiting(for: id), "it is left for the one it names")
    #expect(toKeyboard.take(for: id) == nil, "each side has its own")
    #expect(toApp.take(for: id) == .cancel)
    #expect(toApp.take(for: id) == nil)
    #expect(!toApp.isWaiting(for: id))
  }

  @Test func aLateRequestIsNeverObeyed() {
    let id = UUID()
    toApp.send(.finish, to: id, at: Date() - 3)
    #expect(toApp.take(for: id) == nil)
    #expect(!toApp.isWaiting(for: id))
  }

  @Test(arguments: [OutsideRequests.Action.finish, .cancel])
  func theAppTakesWhatIsAskedOfTheDictationItRecords(_ action: OutsideRequests.Action) async throws
  {
    let app = app()
    let keyboard = Process(store(), [])
    toApp.send(action, to: UUID())
    #expect(await app.session.takeRequest(from: toApp) == nil, "nothing is going on")
    app.say()
    await app.saved()
    let live = try #require(await keyboard.session.dictationOfTheApp())
    #expect(await app.session.takeRequest(from: toApp) == nil, "it names another")
    toApp.send(action, to: live.id)
    #expect(await app.session.takeRequest(from: toApp) == action)
    #expect(await app.session.takeRequest(from: toApp) == nil)
    app.session.cancel()
  }

  @Test func aCancelReachesTheAppWhileItIsWriting() async throws {
    let held = ManualPause()
    let timers = ManualPause()
    let microphone = FakeMicrophone()
    let journal = DictationJournal(store: store(), owner: .app)
    let session = DictationSession(
      microphone: microphone, speech: HeldSpeech(hold: held), journal: journal,
      pause: { try await timers($0) })
    session.start(locale: Locale(identifier: "en_GB"))
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)
    await journal.settled()
    let keyboard = Process(store(), [])
    let live = try #require(await keyboard.session.dictationOfTheApp())
    #expect(!live.isRecording)
    #expect(session.isWriting)
    toApp.send(.cancel, to: live.id)
    #expect(await session.takeRequest(from: toApp) == .cancel)
    session.cancel()
    held.elapse(.zero)
    await journal.settled()
    #expect(session.waitingText == nil)
    #expect(try DictationHistory(store: store()).items().isEmpty)
  }

  @Test func theNameOfADictationIsNotReadAcrossANewStart() async {
    let app = app()
    app.say()
    await app.saved()
    // Begins at once, and stops at the read of the journal.
    let reading = Task.immediate { await app.session.currentDictation() }
    app.session.cancel()
    app.say()
    #expect(await reading.value == nil)
    app.session.cancel()
  }

  @Test(arguments: [0.0, 4])
  func theAppHasAKeyboardThatRecordsFinishInstead(age: TimeInterval) async {
    let keyboard = Process(store(staleAfter: 10, age: age), [.success("From the keyboard.")])
    keyboard.say()
    await keyboard.saved()
    let requests = toKeyboard
    var told = 0
    let app = pressedApp { @MainActor _ in
      // The keyboard hears of it while the app waits.
      guard await keyboard.session.takeRequest(from: requests) == .finish else { return }
      keyboard.finish()
    }
    #expect(await app.finishDictationOfTheKeyboard(requests) { told += 1 })
    #expect(told == 1)
    #expect(await eventually { keyboard.session.phase == .idle })
    #expect(keyboard.typed == ["From the keyboard."])
  }

  @Test func theAppRecordsWhenNoKeyboardAnswers() async throws {
    let closed = Process(store(staleAfter: 10, age: 4), [])
    closed.say()
    await closed.saved()
    let waits = Mutex(Duration.zero)
    let app = pressedApp { length in waits.withLock { $0 += length } }
    #expect(await !app.finishDictationOfTheKeyboard(toKeyboard) {})
    #expect(waits.withLock { $0 } == .seconds(1))
    // What it left is brought back as before, once it counts as closed.
    let next = Process(store(staleAfter: 0), [.success("Cut off.")])
    await next.session.recover()
    #expect(await eventually { next.session.waitingText == "Cut off." })
  }

  /// Neither the app's own, nor one that stopped giving signs of life long ago.
  @Test(arguments: [DictationActorKind.app, .keyboard])
  func nobodyIsAskedWhenNoKeyboardRecords(owner: DictationActorKind) async {
    let left = Process(store(staleAfter: 10, age: owner == .keyboard ? 11 : 0), [], owner: owner)
    left.say()
    await left.saved()
    let app = pressedApp { _ in Issue.record("there is nothing to wait for") }
    var told = 0
    #expect(await !app.finishDictationOfTheKeyboard(toKeyboard) { told += 1 })
    #expect(told == 0)
  }
}

/// Writes nothing until the test lets it.
private struct HeldSpeech: SpeechTranscribing {
  let hold: ManualPause

  func transcribe(_ audio: Data, locale: Locale) async throws -> String {
    try await hold(.zero)
    return "Too late."
  }
}
