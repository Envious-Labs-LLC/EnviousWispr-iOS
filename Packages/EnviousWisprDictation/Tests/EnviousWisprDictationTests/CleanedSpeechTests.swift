import Foundation
import Testing

@testable import EnviousWisprDictation

@MainActor struct CleanedSpeechTests {
  private func cleaned(_ heard: String, _ language: String = "en_US") async throws -> String {
    try await CleanedSpeech(FakeSpeech([.success(heard)]))
      .transcribe(Data([1, 2]), locale: Locale(identifier: language))
  }

  @Test(arguments: [
    ("I said, um, hello.", "I said, hello."),
    ("Um, we left.", "We left."),
    ("Uh, iPhone sales rose.", "iPhone sales rose."),
    ("um we left", "we left"),
    ("Meet at three thirty pm.", "Meet at 3:30 PM."),
    ("It costs twenty five dollars.", "It costs $25."),
    ("The grace period expires.", "The grace period expires."),
    ("New line.", "New line."),
    ("Um.", ""),
  ])
  func tidies(heard: String, written: String) async throws {
    #expect(try await cleaned(heard) == written)
  }

  @Test func leavesWordsOfOtherLanguagesAlone() async throws {
    #expect(try await cleaned("Um dia de sol.", "pt_BR") == "Um dia de sol.")
    #expect(try await cleaned("Er kommt um acht.", "de_DE") == "Er kommt um acht.")
  }

  @Test func passesFailuresOn() async {
    let speech = CleanedSpeech(FakeSpeech([.failure(.languageNotInstalled)]))
    await #expect(throws: SpeechFailure.languageNotInstalled) {
      try await speech.transcribe(Data([1, 2]), locale: Locale(identifier: "en_US"))
    }
  }

  @Test func aRecordingOfNothingButHesitationIsNothingHeard() async {
    let microphone = FakeMicrophone()
    let session = DictationSession(
      microphone: microphone, speech: CleanedSpeech(FakeSpeech([.success("Um.")])))
    session.start(locale: Locale(identifier: "en_US"))
    microphone.speak()
    session.finish()
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.nothingHeard) })
  }
}
