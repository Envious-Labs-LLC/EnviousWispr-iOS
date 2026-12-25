import EnviousWisprCore
import Foundation
import Testing

@testable import EnviousWisprDictation

@MainActor final class PastDictationsTests {
  let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  let polisher = FakePolisher()

  isolated deinit { try? FileManager.default.removeItem(at: folder) }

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
    #expect(await past.tryAgain(item) == .languageNotReady)
    #expect(past.all?.map(\.status) == [.failed])
    #expect(await past.tryAgain(item) == nil)
    #expect(past.all?.map(\.status) == [.delivered])
    #expect(past.all?.map(\.displayText) == ["We all met on tuesday."])
    #expect(past.all?.map(\.hasSavedAudio) == [false])
    #expect(polisher.texts.isEmpty)
    #expect(past.writing.isEmpty)
  }

  @Test func aFailedRecordingWithNoWordsIsNotDeletedUnasked() async throws {
    try failed()
    let past = await past(.success("Um."))
    let item = try #require(past.all?.first)
    #expect(await past.tryAgain(item) == .nothingHeard)
    #expect(past.all?.map(\.hasSavedAudio) == [true])
  }

  @Test func writingAgainUsesTheDictionaryOfToday() async throws {
    polisher.choose(nil)
    try dictated("um I use envious whisper daily", "I use envious whisper daily.")
    let past = await past(
      ownWords: [CustomWordEntry(word: "EnviousWispr", aliases: ["envious whisper"])])
    let item = try #require(past.all?.first)
    #expect(await past.writeAgain(item) == nil)
    #expect(past.all?.map(\.displayText) == ["I use EnviousWispr daily"])
    #expect(past.all?.map(\.status) == [.delivered])
  }

  @Test func writingAgainPolishesWhatWasHeard() async throws {
    try dictated("um we all met tuesday", "We all met.")
    let past = await past()
    let item = try #require(past.all?.first)
    polisher.succeed("We met on Tuesday.")
    #expect(await past.writeAgain(item) == nil)
    #expect(past.all?.map(\.displayText) == ["We met on Tuesday."])
    #expect(polisher.texts == ["we all met tuesday"])
  }

  @Test func whenPolishFailsTheWordsStayAsTheyWere() async throws {
    try dictated("um we all met tuesday", "We met on Tuesday.")
    let past = await past()
    let item = try #require(past.all?.first)
    polisher.fail(.timedOut, keeping: "we all met tuesday")
    #expect(await past.writeAgain(item)?.reason == .timedOut)
    #expect(past.all?.map(\.displayText) == ["We met on Tuesday."])
  }

  @Test func deletedOnesAreGone() async throws {
    for text in ["One.", "Two.", "Three."] { try dictated(text, text) }
    let past = await past()
    let two = try #require(past.matching("two").first)
    await past.delete([two.id])
    #expect(past.all?.map(\.displayText) == ["Three.", "One."])
    #expect(await self.past().all?.count == 2)
  }
}
