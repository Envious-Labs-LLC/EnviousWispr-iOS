import EnviousWisprCore
import Foundation
import Testing

@testable import EnviousWisprDictation

/// Dictations that outlive the keyboard they were made in. Each `Keyboard` is a process of its own
/// to the store on disk, and one that is closed simply stops being used.
@MainActor final class SavedDictationTests {
  let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

  isolated deinit { try? FileManager.default.removeItem(at: folder) }

  @MainActor final class Keyboard {
    let microphone = FakeMicrophone()
    let pause = ManualPause()
    let speech: FakeSpeech
    let session: DictationSession
    let journal: DictationJournal
    var typed: [String] = []
    /// Whether the field the recording began in is still there.
    var hasField = true

    init(
      _ store: DictationStore, _ answers: [Result<String, SpeechFailure>],
      owner: DictationActorKind = .keyboard
    ) {
      speech = FakeSpeech(answers)
      journal = DictationJournal(store: store, owner: owner)
      session = DictationSession(
        microphone: microphone, speech: speech, journal: journal,
        pause: { [pause] in try await pause($0) })
      session.deliver = { [weak self] text in
        guard let self, hasField else { return false }
        typed.append(text)
        return true
      }
    }

    func say(seconds: Int = 3) {
      session.start(locale: Locale(identifier: "en_GB"))
      for _ in 0..<seconds * 4 { microphone.speak(seconds: 0.25) }
    }

    func finish() {
      session.finish()
      microphone.send(.stopped)
    }

    /// Ends once everything asked of the journal so far is on disk.
    func saved() async { await journal.settled() }

    func insert() { session.insertWaitingText { typed.append($0) } }
  }

  /// By default a keyboard that stopped using its recording counts as closed at once.
  func store(staleAfter: TimeInterval = 0) -> DictationStore {
    DictationStore(rootURL: folder, staleAfter: staleAfter)
  }

  func keyboard(
    _ answers: Result<String, SpeechFailure>..., staleAfter: TimeInterval = 0
  ) -> Keyboard { Keyboard(store(staleAfter: staleAfter), answers) }

  /// What the app's history shows, in the order it was said.
  func history() throws -> [String] {
    try DictationHistory(store: store()).items().reversed()
      .filter { $0.status == .delivered }.map(\.displayText)
  }

  func hasAudioOnDisk() throws -> Bool {
    try !FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "audio").path)
      .isEmpty
  }

  func isEmptyOnDisk() throws -> Bool {
    try !hasAudioOnDisk() && DictationHistory(store: store()).items().isEmpty
  }

  @Test func onlyTheWordsStayOnceTheyAreInTheField() async throws {
    let keyboard = keyboard(.success("Um, hello."))
    keyboard.say()
    await keyboard.saved()
    #expect(try store().records().map(\.state) == [.recording])
    keyboard.finish()
    #expect(await eventually { keyboard.session.phase == .idle })
    await keyboard.saved()
    #expect(keyboard.typed == ["Hello."])
    #expect(try !hasAudioOnDisk())
    let saved = try #require(try DictationHistory(store: store()).items().first)
    #expect(saved.status == .delivered)
    #expect(saved.displayText == "Hello.")
    #expect(saved.record.rawText == "Um, hello.")
  }

  @Test func aWordThatArrivesWhileStoppingIsSaved() async throws {
    let keyboard = keyboard()
    keyboard.session.start(locale: Locale(identifier: "en_GB"))
    keyboard.session.finish()
    keyboard.microphone.speak()
    await keyboard.saved()
    #expect(try store().records().map(\.state) == [.recording])
  }

  @Test func switchingWhileSpeakingChangesTheWholeRecording() async throws {
    let keyboard = keyboard(.success("Hola."))
    keyboard.say()
    keyboard.session.use(Locale(identifier: "es-ES"))
    keyboard.microphone.speak()
    await keyboard.saved()
    #expect(try store().records().map { Locale(identifier: $0.language).bcp47 } == ["es-ES"])
    keyboard.finish()
    #expect(await eventually { keyboard.session.phase == .idle })
    #expect(keyboard.speech.heardLanguages.map { Locale(identifier: $0).bcp47 } == ["es-ES"])
    #expect(keyboard.speech.heardByteCounts == [128_000], "from its beginning")
  }

  @Test func aLaterKeyboardHearsARecordingInTheLanguageItWasSpoken() async throws {
    let first = keyboard()
    first.say()
    first.session.use(Locale(identifier: "es-ES"))
    await first.saved()

    let second = keyboard(.success("Hola."))
    await second.session.recover()
    #expect(await eventually { second.session.waitingText == "Hola." })
    #expect(second.speech.heardLanguages.map { Locale(identifier: $0).bcp47 } == ["es-ES"])
  }

  @Test func cancellingRemovesTheRecording() async throws {
    let keyboard = keyboard()
    keyboard.say()
    keyboard.session.cancel()
    await keyboard.saved()
    #expect(try isEmptyOnDisk())
  }

  @Test func wordsNobodyTookWaitInTheNextKeyboardUntilTaken() async throws {
    let first = keyboard(.success("One."), .success("Two."))
    first.hasField = false
    for text in ["One.", "One. Two."] {
      first.say()
      first.finish()
      #expect(await eventually { first.session.waitingText == text })
    }
    await first.saved()

    let second = keyboard()
    await second.session.recover()
    #expect(await eventually { second.session.waitingText == "One. Two." })
    #expect(second.session.phase == .idle)
    second.insert()
    #expect(second.typed == ["One. Two."])
    #expect(second.session.waitingText == nil)
    await second.saved()
    #expect(try history() == ["One.", "Two."])

    // The first keyboard comes back in the same process, and has nothing to offer twice.
    await first.session.recover()
    #expect(await eventually { first.session.waitingText == nil })
  }

  /// The app copies what was said to the clipboard, which holds only the last thing.
  @Test func theKeyboardOffersOnlyTheLastWordsSaidInTheApp() async throws {
    let first = keyboard(.success("Kept."))
    first.hasField = false
    first.say()
    first.finish()
    #expect(await eventually { first.session.waitingText == "Kept." })
    await first.saved()

    let app = Keyboard(store(), [.success("One."), .success("Two.")], owner: .app)
    app.hasField = false
    for text in ["One.", "Two."] {
      app.say()
      app.finish()
      #expect(await eventually { app.session.waitingText == text })
      #expect(app.session.leaveWaitingTextToTheKeyboard() == nil)
      #expect(app.session.waitingText == nil)
    }
    await app.saved()

    let second = keyboard()
    await second.session.recover()
    #expect(await eventually { second.session.waitingText == "Kept. Two." })
    #expect(second.session.offersWordsOfTheApp)
    second.insert()
    await second.saved()
    #expect(try history() == ["Kept.", "One.", "Two."])
  }

  @Test func wordsAreOfferedUntilTheyAreTyped() async throws {
    let keyboard = keyboard(.success("Precious."))
    keyboard.hasField = false
    keyboard.say()
    keyboard.finish()
    #expect(await eventually { keyboard.session.waitingText != nil })
    // A keyboard's own words were never on the clipboard.
    #expect(!keyboard.session.offersWordsOfTheApp)

    var offeredWhileTyping: [String] = []
    keyboard.session.insertWaitingText { _ in
      // Whatever was asked of the journal before this moment gets the time to happen.
      let settled = DispatchSemaphore(value: 0)
      Task.detached { [journal = keyboard.journal] in
        await journal.settled()
        settled.signal()
      }
      settled.wait()
      offeredWhileTyping =
        (try? DictationHistory(store: store()).items().filter { $0.status == .readyToInsert }
          .map(\.displayText)) ?? []
    }
    #expect(offeredWhileTyping == ["Precious."])
    await keyboard.saved()
    #expect(try history() == ["Precious."])
  }

  @Test func dismissedWordsAreNotOfferedAgain() async throws {
    let first = keyboard(.success("Never mind."))
    first.hasField = false
    first.say()
    first.finish()
    #expect(await eventually { first.session.waitingText != nil })

    let second = keyboard()
    await second.session.recover()
    second.session.forgetWaitingText()
    #expect(second.session.waitingText == nil)
    await second.saved()
    #expect(try history() == ["Never mind."])

    let third = keyboard()
    await third.session.recover()
    #expect(third.session.waitingText == nil)
  }

  /// Words of a dictation in the app, which a keyboard may type by itself. Only theirs: what an
  /// earlier keyboard left behind stays behind Insert.
  @Test func theAppsWordsAreTypedOnceAndOnlyTheirRecordIsSettled() async throws {
    let left = keyboard(.success("Kept."))
    left.hasField = false
    left.say()
    left.finish()
    #expect(await eventually { left.session.waitingText == "Kept." })
    await left.saved()

    let app = Keyboard(store(), [.success("From the app.")], owner: .app)
    app.hasField = false
    let pressed = Date()
    app.say()
    app.finish()
    #expect(await eventually { app.session.waitingText != nil })
    _ = app.session.leaveWaitingTextToTheKeyboard()
    await app.saved()

    let second = keyboard()
    await second.session.recover()
    let words = try #require(second.session.appWords)
    #expect(words.startedAt >= pressed && words.startedAt <= Date())
    var typed: [String] = []
    let first = second.session.insertAppWords(words) { typed.append($0) }
    let again = second.session.insertAppWords(words) { typed.append($0) }
    #expect(first && !again)
    #expect(typed == ["From the app."])
    #expect(second.session.waitingText == "Kept.")
    #expect(second.session.appWords == nil)
    await second.saved()
    #expect(try history() == ["From the app."])
  }

  /// A recording the app left is the keyboard's once taken up, so its words wait behind Insert.
  @Test func wordsOfARecordingTheAppLeftAreNeverTheApps() async throws {
    let app = Keyboard(store(), [], owner: .app)
    app.say()
    await app.saved()
    let next = keyboard(.success("Cut off."))
    #expect(await next.session.dictationOfTheApp() == nil, "it gives no sign of life")
    await next.session.recover()
    #expect(await eventually { next.session.waitingText == "Cut off." })
    #expect(next.session.appWords == nil)
  }

  @Test func theKeyboardSeesTheAppDictatingUntilItsWordsAreThere() async throws {
    let app = Keyboard(store(staleAfter: 60), [.success("Done.")], owner: .app)
    app.hasField = false
    let next = keyboard(staleAfter: 60)
    #expect(await next.session.dictationOfTheApp() == nil)
    app.say()
    await app.saved()
    let live = try #require(await next.session.dictationOfTheApp())
    #expect(live.isRecording)
    app.finish()
    #expect(await eventually { app.session.waitingText != nil })
    await app.saved()
    #expect(await next.session.dictationOfTheApp() == nil)
  }

  @Test(arguments: [true, false])
  func aRecordingCutOffIsTakenUpAfterTheDictationGoingOn(finishes: Bool) async throws {
    let first = keyboard()
    first.say()
    await first.saved()

    let answers = finishes ? ["New.", "Cut off."] : ["Cut off."]
    let second = Keyboard(store(), answers.map { .success($0) })
    second.say(seconds: 1)
    await second.session.recover()
    #expect(second.session.phase == .listening, "left alone")
    if finishes { second.finish() } else { second.session.cancel() }
    #expect(await eventually { second.session.waitingText == "Cut off." })
    #expect(second.typed == (finishes ? ["New."] : []))
  }

  @Test func everyRecordingCutOffIsTakenUpInTurn() async throws {
    for _ in 0..<3 {
      let closed = keyboard()
      closed.say()
      await closed.saved()
    }
    let last = keyboard(.success("One."), .success("Two."), .success("Three."))
    await last.session.recover()
    #expect(await eventually { last.session.waitingText == "One. Two. Three." })
  }

  @Test func aRecordingCutOffBecomesWordsThatWait() async throws {
    let first = keyboard()
    first.say()
    await first.saved()

    let second = keyboard(.success("Cut off."))
    await second.session.recover()
    #expect(await eventually { second.session.waitingText == "Cut off." })
    #expect(second.typed.isEmpty, "never typed without being asked")
    #expect(second.speech.heardByteCounts == [96_000])
    #expect(second.speech.heardLanguages == ["en_GB"])
    await second.saved()
    #expect(try store().records().map(\.state) == [.ready])
  }

  @Test func silenceCutOffIsForgotten() async throws {
    let first = keyboard()
    first.say()
    await first.saved()

    let second = keyboard(.success(""))
    await second.session.recover()
    #expect(await eventually { second.session.phase == .idle })
    #expect(second.speech.heardByteCounts == [96_000])
    await second.saved()
    #expect(try isEmptyOnDisk())
  }

  @Test func aFailedRecordingCanBeTriedAgainInTheNextKeyboard() async throws {
    let first = keyboard(.failure(.languageNotInstalled))
    first.say()
    first.finish()
    #expect(await eventually { first.session.phase == .failed(.languageNotReady) })
    await first.saved()

    let second = keyboard(.success("After the download."))
    await second.session.recover()
    #expect(await eventually { second.session.phase == .failed(.languageNotReady) })
    second.session.retry()
    #expect(await eventually { second.session.waitingText == "After the download." })
    #expect(second.speech.heardByteCounts == [96_000])
  }

  @Test func aFailedRecordingTheyClosedIsOnlyInTheHistory() async throws {
    let first = keyboard(.failure(.unreadableAudio))
    first.say()
    first.finish()
    #expect(await eventually { first.session.phase == .failed(.transcriptionFailed) })
    first.session.cancel()
    await first.saved()

    let second = keyboard()
    await second.session.recover()
    #expect(second.session.phase == .idle)
    let item = try #require(try DictationHistory(store: store()).items().first)
    #expect(item.status == .failed)
    #expect(item.hasSavedAudio)
  }

  @Test func aRecordingThatClosedTwoKeyboardsIsNotTriedAgainUnasked() async throws {
    let first = keyboard()
    first.say()
    await first.saved()
    let id = try #require(try store().records().first).id
    #expect(await keyboard().journal.takeUp(id) != nil, "and then this one is closed as well")

    let third = keyboard(.success("Third time lucky."))
    await third.session.recover()
    #expect(await eventually { third.session.phase == .failed(.transcriptionFailed) })
    #expect(third.speech.heardByteCounts.isEmpty)
    third.session.retry()
    #expect(await eventually { third.session.waitingText == "Third time lucky." })
  }

  @Test func aRecordingStillBeingMadeIsLeftAloneAndLookedAtLater() async throws {
    let first = keyboard(.success("Finished after all."), staleAfter: 10)
    first.hasField = false
    first.say()
    await first.saved()

    let second = keyboard(staleAfter: 10)
    let looking = Task { await second.session.recover() }
    first.finish()
    #expect(await eventually { first.session.waitingText != nil })
    await first.saved()
    second.pause.elapse(.seconds(10))
    await looking.value
    #expect(second.session.waitingText == "Finished after all.")
    #expect(second.speech.heardByteCounts.isEmpty)
  }

  @Test func wordsAnotherKeyboardTookOverAreOfferedOnce() async throws {
    let first = keyboard(.success("Slow."))
    first.hasField = false
    first.say()
    await first.saved()
    let second = keyboard(.success("Slow."))
    await second.session.recover()
    #expect(await eventually { second.session.waitingText == "Slow." })

    first.finish()
    #expect(await eventually { first.session.phase == .idle })
    await first.saved()
    #expect(try store().records().count == 1)
  }

  @Test func dictationWorksWhenNothingCanBeSaved() async throws {
    try Data().write(to: folder)  // A file where the folder should be.
    let keyboard = keyboard(.success("Typed."), .success("Waits."))
    keyboard.say()
    keyboard.finish()
    #expect(await eventually { keyboard.session.phase == .idle })
    #expect(keyboard.typed == ["Typed."])
    keyboard.hasField = false
    keyboard.say()
    keyboard.finish()
    #expect(await eventually { keyboard.session.waitingText == "Waits." })
    await keyboard.session.recover()
    await keyboard.saved()
    keyboard.insert()
    #expect(keyboard.typed == ["Typed.", "Waits."])
  }
}
