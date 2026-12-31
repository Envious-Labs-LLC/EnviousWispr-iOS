import EnviousWisprCore
import Foundation
import Testing

@testable import EnviousWisprDictation

@MainActor final class PastDictationsTests {
  let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  let polisher = FakePolisher()

  isolated deinit {
    lockFolders(false)
    try? FileManager.default.removeItem(at: folder)
  }

  var store: DictationStore { DictationStore(rootURL: folder, staleAfter: 0) }

  func past(
    _ answers: Result<String, SpeechFailure>..., ownWords: [CustomWordEntry] = []
  ) async -> PastDictations {
    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech(answers),
      cleanup: SpeechCleanup { ownWords }, polisher: polisher)
    await past.refresh()
    return past
  }

  func dictated(_ heard: String, _ text: String) throws {
    let claim = try store.begin(owner: DictationOwner(kind: .keyboard), language: "en_US")
    try store.finishCapture(claim: claim)
    try store.finishDelivery(claim: claim, raw: heard, final: text)
  }

  func failed() throws {
    let claim = try store.begin(owner: DictationOwner(kind: .keyboard), language: "en_GB")
    try store.appendAudio(Data(count: 64_000), claim: claim)
    try store.finishCapture(claim: claim)
    try store.fail(reason: "transcriptionFailed", claim: claim)
  }

  /// Writes again and says yes to the new version. Returns what is wrong.
  func writeAndKeep(
    _ item: DictationHistoryItem, in past: PastDictations
  ) async -> PastDictations.Problem? {
    switch await past.writeAgain(item) {
    case .newVersion(let version): await past.keep(version)
    case .problem(let problem): problem
    case .same, nil: nil
    }
  }

  /// Locked folders stand in for an iPhone that is full.
  func lockFolders(_ isLocked: Bool) {
    let folders = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    for name in folders {
      try? FileManager.default.setAttributes(
        [.immutable: isLocked], ofItemAtPath: folder.appending(path: name).path)
    }
  }

  @Test func findsWordsWhateverTheirCapitalsAndAccents() async throws {
    try dictated("lunch at the cafe", "Lunch at the café.")
    try dictated("see you there", "See you there.")
    let past = await past()
    #expect(past.matching("").map(\.displayText) == ["See you there.", "Lunch at the café."])
    #expect(past.matching(" CAFE ").map(\.displayText) == ["Lunch at the café."])
    #expect(past.matching("dinner").isEmpty)
  }

  @Test func aFailedRecordingBecomesWordsWithoutBeingSent() async throws {
    try failed()
    let past = await past(.failure(.languageNotInstalled), .success("Um, we all met on tuesday."))
    let item = try #require(past.all?.first)
    #expect(item.displayText.isEmpty)
    #expect(await past.tryAgain(item) == .speech(.languageNotReady))
    #expect(past.all?.map(\.status) == [.failed])
    #expect(await past.tryAgain(item) == nil)
    #expect(past.all?.map(\.status) == [.delivered])
    #expect(past.all?.map(\.displayText) == ["We all met on tuesday."])
    #expect(past.all?.map(\.hasSavedAudio) == [false])
    #expect(polisher.texts.isEmpty)
    #expect(past.writing.isEmpty)
  }

  @Test func polishingAgainGivesUpWhenItIsStuck() async throws {
    try dictated("we all met tuesday", "We all met tuesday.")
    let stuck = StuckPolisher()
    let pause = ManualPause()
    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup { [] }, polisher: stuck, pause: { try await pause($0) })
    await past.refresh()
    let item = try #require(past.all?.first)
    pause.elapse(DictationSession.Limits().polish)
    #expect(
      await past.writeAgain(item)
        == .problem(.polish(PolishProblem(provider: .claude, reason: .timedOut))))
    #expect(past.writing.isEmpty)
    #expect(past.all?.map(\.displayText) == ["We all met tuesday."])
    await stuck.letGo()
  }

  @Test func aFailedRecordingWithNoWordsIsNotDeletedUnasked() async throws {
    try failed()
    let past = await past(.success("Um."))
    let item = try #require(past.all?.first)
    #expect(await past.tryAgain(item) == .speech(.nothingHeard))
    #expect(past.all?.map(\.hasSavedAudio) == [true])
  }

  @Test func writingAgainUsesTheDictionaryOfToday() async throws {
    polisher.choose(nil)
    try dictated("um I use envious whisper daily", "I use envious whisper daily.")
    let past = await past(
      ownWords: [CustomWordEntry(word: "EnviousWispr", aliases: ["envious whisper"])])
    let item = try #require(past.all?.first)
    #expect(await writeAndKeep(item, in: past) == nil)
    #expect(past.all?.map(\.displayText) == ["I use EnviousWispr daily"])
    #expect(past.all?.map(\.status) == [.delivered])
  }

  @Test func writingAgainWithCleanupOffGivesWhatWasHeard() async throws {
    polisher.choose(nil)
    try dictated("um we all met tuesday", "We all met Tuesday.")
    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup(isOn: { false }), polisher: polisher)
    await past.refresh()
    let item = try #require(past.all?.first)
    #expect(await writeAndKeep(item, in: past) == nil)
    #expect(past.all?.map(\.displayText) == ["um we all met tuesday"])
  }

  /// The switch never changes which dictations are sent.
  @Test(
    arguments: [true, false], ["Um, call me tomorrow.", "It costs twenty five dollars."])
  func writingAgainSendsNothingThatIsTooShort(isCleanupOn: Bool, heard: String) async throws {
    try dictated(heard, heard)
    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup(isOn: { isCleanupOn }), polisher: polisher)
    await past.refresh()
    let item = try #require(past.all?.first)
    _ = await past.writeAgain(item)
    #expect(polisher.texts.isEmpty)
  }

  @Test func writingAgainPolishesWhatWasHeard() async throws {
    try dictated("um we all met tuesday", "We all met.")
    let past = await past()
    let item = try #require(past.all?.first)
    polisher.succeed("We met on Tuesday.")
    #expect(await writeAndKeep(item, in: past) == nil)
    #expect(past.all?.map(\.displayText) == ["We met on Tuesday."])
    #expect(polisher.texts == ["we all met tuesday"])
  }

  @Test func nothingIsReplacedBeforeTheYes() async throws {
    try dictated("um we all met tuesday", "We all met.")
    let past = await past()
    let item = try #require(past.all?.first)
    let before = try store.record(id: item.id)
    polisher.succeed("We met on Tuesday.")
    let version = PastDictations.NewVersion(
      id: item.id, current: "We all met.", new: "We met on Tuesday.")
    #expect(await past.writeAgain(item) == .newVersion(version))
    #expect(try store.record(id: item.id) == before)
    #expect(past.all?.map(\.displayText) == ["We all met."])
    #expect(past.writing.isEmpty)
    #expect(await past.keep(version) == nil)
    #expect(past.all?.map(\.displayText) == ["We met on Tuesday."])
  }

  @Test func aYesToWordsThatChangedSinceReplacesNothing() async throws {
    try dictated("um we all met tuesday", "We all met.")
    let past = await past()
    let item = try #require(past.all?.first)
    polisher.succeed("We met on Tuesday.")
    guard case .newVersion(let older) = await past.writeAgain(item) else {
      Issue.record("no new version")
      return
    }
    polisher.succeed("We met.", time: 1)
    #expect(await writeAndKeep(item, in: past) == nil)
    #expect(await past.keep(older) == .changed)
    #expect(past.all?.map(\.displayText) == ["We met."])
  }

  @Test func aNewVersionThatCouldNotBeSavedCanBeKeptLater() async throws {
    try dictated("um we all met tuesday", "We all met.")
    let past = await past()
    let item = try #require(past.all?.first)
    polisher.succeed("We met on Tuesday.")
    guard case .newVersion(let version) = await past.writeAgain(item) else {
      Issue.record("no new version")
      return
    }
    lockFolders(true)
    #expect(await past.keep(version) == .notSaved)
    #expect(past.all?.map(\.displayText) == ["We all met."])
    lockFolders(false)
    #expect(await past.keep(version) == nil)
    #expect(past.all?.map(\.displayText) == ["We met on Tuesday."])
  }

  @Test(arguments: [CloudPolishFallbackReason.timedOut, .outputRejected])
  func whenPolishFailsTheWordsStayAsTheyWere(reason: CloudPolishFallbackReason) async throws {
    try dictated("um we all met tuesday", "We met on Tuesday.")
    let past = await past()
    let item = try #require(past.all?.first)
    polisher.fail(reason)
    let problem = PolishProblem(provider: .claude, reason: reason)
    #expect(await past.writeAgain(item) == .problem(.polish(problem)))
    #expect(past.all?.map(\.displayText) == ["We met on Tuesday."])
  }

  @Test func deletedOnesAreGone() async throws {
    for text in ["One.", "Two.", "Three."] { try dictated(text, text) }
    let past = await past()
    let two = try #require(past.matching("two").first)
    #expect(await past.delete([two.id]))
    #expect(past.all?.map(\.displayText) == ["Three.", "One."])
    #expect(await self.past().all?.count == 2)
  }

  /// The widget looks at the files each time these have been read.
  @Test func theFileOfADeletedOneIsGoneWhenTheyHaveBeenReadAgain() async throws {
    try dictated("One.", "One.")
    let past = await past()
    let one = try #require(past.all?.first)
    let before = past.timesRead
    let store = store
    let looks = Task { @MainActor in
      for await times in Observations({ past.timesRead }) where times > before {
        return try store.record(id: one.id) == nil
      }
      return false
    }
    #expect(await past.delete([one.id]))
    #expect(try await looks.value)
  }

  @Test func wordsThatWaitInTheKeyboardAreLeftToIt() async throws {
    let claim = try store.begin(owner: DictationOwner(kind: .keyboard), language: "en_US")
    try store.finishCapture(claim: claim)
    try store.saveText(raw: "um we all met tuesday", final: "We all met tuesday.", claim: claim)
    let before = try store.record(id: claim.recordID)
    let past = await past()
    let item = try #require(past.all?.first)
    #expect(!item.canBeWrittenAgain)
    #expect(await past.writeAgain(item) == nil)
    #expect(try store.record(id: claim.recordID) == before)
    #expect(polisher.texts.isEmpty)
  }

  @Test func aFullIPhoneIsToldAndLosesNothing() async throws {
    polisher.choose(nil)
    try dictated("um we all met tuesday", "We met.")
    try failed()
    let past = await past(.success("Never asked for."))
    let before = past.all
    let recording = try #require(before?.first)
    let words = try #require(before?.last)
    lockFolders(true)
    #expect(await past.tryAgain(recording) == .notSaved)
    #expect(await writeAndKeep(words, in: past) == .notSaved)
    #expect(await !past.delete([recording.id, words.id]))
    #expect(past.all == before)
  }
}
