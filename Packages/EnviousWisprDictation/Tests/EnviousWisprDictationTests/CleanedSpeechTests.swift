import EnviousWisprCore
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

  @Test(arguments: [
    ("I use envious whisper daily.", "I use EnviousWispr daily."),
    ("Um, kube control runs.", "kubectl runs."),
    ("Um, we left.", "We left."),
    ("Zephyrlee is here.", "Zephyrly is here."),
    ("Um, flex time helps.", "flex time helps."),
    ("Um, flexibility helps.", "Flexibility helps."),
  ])
  func spellsTheirOwnWordsTheirWay(heard: String, written: String) async throws {
    let words = [
      CustomWordEntry(word: "EnviousWispr", aliases: ["envious whisper"]),
      CustomWordEntry(word: "kubectl", aliases: ["kube control"]),
      CustomWordEntry(word: "Zephyrly"), CustomWordEntry(word: "flex"),
    ]
    let speech = CleanedSpeech(FakeSpeech([.success(heard)])) { words }
    let text = try await speech.transcribe(Data([1, 2]), locale: Locale(identifier: "en_US"))
    #expect(text == written)
  }

  @Test(arguments: ["Please send this to Christine.", "Daniel is here.", "March is cold."])
  func leavesOtherNamesAndWordsAlone(heard: String) async throws {
    let words = ["Christina", "Danielle", "Marc"].map { CustomWordEntry(word: $0) }
    let speech = CleanedSpeech(FakeSpeech([.success(heard)])) { words }
    let text = try await speech.transcribe(Data([1, 2]), locale: Locale(identifier: "en_US"))
    #expect(text == heard)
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
