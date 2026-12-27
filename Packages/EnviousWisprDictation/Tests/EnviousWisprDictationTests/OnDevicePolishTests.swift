import EnviousWisprCore
import Foundation
import Testing

@testable import EnviousWisprDictation

/// A model on this iPhone that answers at once. `answer` nil answers as `refusal` says.
@MainActor final class FakeOnDevice: OnDevicePolishing {
  var isChosen: Bool
  nonisolated let answer: String?
  nonisolated let refusal: CloudPolishFallbackReason

  init(
    isChosen: Bool = true, answer: String? = "Polished here.",
    refusal: CloudPolishFallbackReason = .outputRejected
  ) {
    self.isChosen = isChosen
    self.answer = answer
    self.refusal = refusal
  }

  nonisolated func polish(_ text: String, locale: Locale) async -> CloudPolishResult {
    guard let answer else {
      return CloudPolishResult(text: text, didPolish: false, fallbackReason: refusal)
    }
    return CloudPolishResult(text: answer, didPolish: true)
  }
}

extension PolishedDictationTests {
  private func session(onDevice: FakeOnDevice) -> DictationSession {
    let session = DictationSession(
      microphone: microphone, speech: FakeSpeech(.success("We all met tuesday.")),
      polisher: polisher, onDevice: onDevice, journal: journal)
    session.deliver = { [weak self] text, _, _ in
      self?.typed.append(text)
      return true
    }
    return session
  }

  @Test func wordsThatCannotBeSavedAreNotGivenToAModelHere() async throws {
    // A file where the store's folder should be: nothing can be saved.
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try Data().write(to: file)
    journal = DictationJournal(store: DictationStore(rootURL: file), owner: .keyboard)
    session = session(onDevice: FakeOnDevice())
    dictate()
    #expect(await eventually { self.session.phase == .idle })
    #expect(typed == ["We all met tuesday."])
  }

  @Test(arguments: [("Polished here.", "Polished here."), (nil, "We all met tuesday.")])
  func aChosenModelPolishesAndTheCompanyIsNotAsked(answer: String?, expected: String) async {
    session = session(onDevice: FakeOnDevice(answer: answer))
    dictate()
    #expect(await eventually { self.session.phase == .idle })
    #expect(typed == [expected])
    #expect(polisher.texts.isEmpty)
    #expect(session.polishProblem == nil)
  }

  /// Chosen but unable: files gone after an update or a restore, or no memory for it. The words are
  /// tidied and say why, and no company gets them.
  @Test(arguments: [CloudPolishFallbackReason.modelUnavailable, .timedOut])
  func aChosenModelThatCannotPolishSaysWhy(reason: CloudPolishFallbackReason) async {
    session = session(onDevice: FakeOnDevice(answer: nil, refusal: reason))
    dictate()
    #expect(await eventually { self.session.phase == .idle })
    #expect(typed == ["We all met tuesday."])
    #expect(polisher.texts.isEmpty)
    #expect(session.polishProblem == PolishProblem(source: .thisIPhone, reason: reason))
  }

  @Test func aDictationBegunWithTheModelNeverGoesToACompany() async {
    let model = FakeOnDevice(answer: nil, refusal: .modelUnavailable)
    session = session(onDevice: model)
    session.start(locale: Locale(identifier: "en_US"))
    microphone.speak()
    // Removed while the person speaks.
    model.isChosen = false
    session.finish()
    microphone.send(.stopped)
    #expect(await eventually { self.session.phase == .idle })
    #expect(typed == ["We all met tuesday."])
    #expect(polisher.texts.isEmpty)
  }

  @Test func withoutAChosenModelTheCompanyPolishes() async {
    session = session(onDevice: FakeOnDevice(isChosen: false))
    dictate()
    #expect(await eventually { self.session.phase == .polishing })
    polisher.succeed("We met on Tuesday.")
    #expect(await eventually { self.session.phase == .idle })
    #expect(typed == ["We met on Tuesday."])
  }

  @Test func whenBackgroundTimeRunsOutTheWordsAreTypedAsTheyWere() async throws {
    dictate()
    #expect(await eventually { self.session.phase == .polishing })
    session.stopPolishing()
    #expect(await eventually { self.session.phase == .idle })
    #expect(typed == ["We all met tuesday."])
    #expect(session.polishProblem == nil)
    #expect(try saved.map(\.displayText) == ["We all met tuesday."])
  }

  @Test func whenBackgroundTimeRunsOutBeforePolishNobodyIsAsked() async {
    dictate()
    session.stopPolishing()
    #expect(await eventually { self.session.phase == .idle })
    #expect(typed == ["We all met tuesday."])
    #expect(polisher.texts.isEmpty)
  }
}

extension PastDictationsTests {
  @Test func writingAgainUsesAChosenModel() async throws {
    try dictated("we all met tuesday", "We all met tuesday.")
    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup { [] }, polisher: polisher, onDevice: FakeOnDevice())
    await past.refresh()
    #expect(past.polishes)
    #expect(await writeAndKeep(try #require(past.all?.first), in: past) == nil)
    #expect(past.all?.map(\.displayText) == ["Polished here."])
    #expect(polisher.texts.isEmpty)
  }

  @Test func writingAgainWithAModelThatCannotPolishSaysWhyAndAsksNoCompany() async throws {
    try dictated("we all met tuesday", "We all met tuesday.")
    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup { [] }, polisher: polisher,
      onDevice: FakeOnDevice(answer: nil, refusal: .modelUnavailable))
    await past.refresh()
    #expect(
      await past.writeAgain(try #require(past.all?.first))
        == .problem(.polish(PolishProblem(source: .thisIPhone, reason: .modelUnavailable))))
    #expect(past.all?.map(\.displayText) == ["We all met tuesday."])
    #expect(polisher.texts.isEmpty)
  }
}
