import EnviousWisprCore
import Foundation
import Testing

@testable import EnviousWisprDictation

/// A model on this iPhone that answers at once.
struct FakeOnDevice: OnDevicePolishing {
  var isReady = true
  var answer: String? = "Polished here."

  func polish(_ text: String, locale: Locale) async -> CloudPolishResult {
    guard let answer else {
      return CloudPolishResult(text: text, didPolish: false, fallbackReason: .outputRejected)
    }
    return CloudPolishResult(text: answer, didPolish: true)
  }
}

extension PolishedDictationTests {
  private func session(onDevice: FakeOnDevice) -> DictationSession {
    let session = DictationSession(
      microphone: microphone, speech: FakeSpeech(.success("We all met tuesday.")),
      polisher: polisher, onDevice: onDevice, journal: journal)
    session.deliver = { [weak self] text in
      self?.typed.append(text)
      return true
    }
    return session
  }

  @Test(arguments: [
    (FakeOnDevice(), "Polished here."),
    (FakeOnDevice(answer: nil), "We all met tuesday."),
  ])
  func aReadyModelPolishesAndTheCompanyIsNotAsked(model: FakeOnDevice, expected: String) async {
    session = session(onDevice: model)
    dictate()
    #expect(await eventually { self.session.phase == .idle })
    #expect(typed == [expected])
    #expect(polisher.texts.isEmpty)
    #expect(session.polishProblem == nil)
  }

  @Test func withoutAReadyModelTheCompanyPolishes() async {
    session = session(onDevice: FakeOnDevice(isReady: false))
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
  @Test func writingAgainUsesAReadyModel() async throws {
    try dictated("we all met tuesday", "We all met tuesday.")
    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup { [] }, polisher: polisher, onDevice: FakeOnDevice())
    await past.refresh()
    #expect(past.polishes)
    #expect(await past.writeAgain(try #require(past.all?.first)) == nil)
    #expect(past.all?.map(\.displayText) == ["Polished here."])
    #expect(polisher.texts.isEmpty)
  }
}
