import EnviousWisprCore
import Foundation
import Synchronization
import Testing

@testable import EnviousWisprDictation

@MainActor struct SpeechCleanupTests {
  private func cleaned(_ heard: String, _ language: String = "en_US") async -> String {
    await SpeechCleanup().clean(heard, locale: Locale(identifier: language)).text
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
  func tidies(heard: String, written: String) async {
    #expect(await cleaned(heard) == written)
  }

  @Test(arguments: [
    ("I use envious whisper daily.", "I use EnviousWispr daily."),
    ("Um, kube control runs.", "kubectl runs."),
    ("Um, we left.", "We left."),
    ("Zephyrlee is here.", "Zephyrly is here."),
    ("Um, flex time helps.", "flex time helps."),
    ("Um, flexibility helps.", "Flexibility helps."),
  ])
  func spellsTheirOwnWordsTheirWay(heard: String, written: String) async {
    let own = [
      CustomWordEntry(word: "EnviousWispr", aliases: ["envious whisper"]),
      CustomWordEntry(word: "kubectl", aliases: ["kube control"]),
      CustomWordEntry(word: "Zephyrly"), CustomWordEntry(word: "flex"),
    ]
    let words = await SpeechCleanup { own }.clean(heard, locale: Locale(identifier: "en_US"))
    #expect(words.heard == heard)
    #expect(words.text == written)
    #expect(words.tidied == written)
    #expect(words.maskedText == written)
  }

  @Test(arguments: ["Please send this to Christine.", "Daniel is here.", "March is cold."])
  func leavesOtherNamesAndWordsAlone(heard: String) async {
    let own = ["Christina", "Danielle", "Marc"].map { CustomWordEntry(word: $0) }
    let words = await SpeechCleanup { own }.clean(heard, locale: Locale(identifier: "en_US"))
    #expect(words.text == heard)
  }

  /// What cleanup keeps for the next words is gone after each dictation.
  @Test func writesTheSameHoweverReadyItIs() async {
    let cleanup = SpeechCleanup()
    let locale = Locale(identifier: "en_US")
    let heard = "Um, it costs twenty five dollars at three thirty pm."
    let written = "It costs $25 at 3:30 PM."
    #expect(await cleanup.clean(heard, locale: locale).text == written)
    cleanup.rest()
    #expect(await cleanup.clean(heard, locale: locale).text == written)
    cleanup.rest()
    async let preparing: Void = cleanup.prepare(for: locale)
    #expect(await cleanup.clean(heard, locale: locale).text == written)
    await preparing
    #expect(await cleanup.clean(heard, locale: locale).text == written)
  }

  @Test func leavesWordsOfOtherLanguagesAlone() async {
    #expect(await cleaned("Um dia de sol.", "pt_BR") == "Um dia de sol.")
    #expect(await cleaned("Er kommt um acht.", "de_DE") == "Er kommt um acht.")
  }

  @Test(arguments: [
    ("Um, meet at three thirty pm.", "en_US"),
    ("It costs twenty five dollars.", "en_US"),
    ("Er, um, wir treffen uns um acht.", "de_DE"),
    ("Um.", "en_US"),
  ])
  func offLeavesTheWordsAsTheyWereHeard(heard: String, language: String) async {
    let cleanup = SpeechCleanup(isOn: { false })
    #expect(await cleanup.clean(heard, locale: Locale(identifier: language)).text == heard)
  }

  @Test func offStillSpellsTheirOwnWordsTheirWay() async {
    let cleanup = SpeechCleanup(
      ownWords: { [CustomWordEntry(word: "kubectl", aliases: ["kube control"])] },
      isOn: { false })
    let words = await cleanup.clean("Um, kube control runs.", locale: Locale(identifier: "en_US"))
    #expect(words.text == "Um, kubectl runs.")
  }

  @Test func theSwitchIsAskedForEachDictation() async {
    let isOn = Mutex(true)
    let cleanup = SpeechCleanup(isOn: { isOn.withLock { $0 } })
    let locale = Locale(identifier: "en_US")
    #expect(await cleanup.clean("Um, we left.", locale: locale).text == "We left.")
    isOn.withLock { $0 = false }
    #expect(await cleanup.clean("Um, we left.", locale: locale).text == "Um, we left.")
  }

  /// What Apple's engine wrote for Czech while English was chosen.
  @Test(arguments: [", , , , ,", ".", "…", " "], [true, false])
  func marksWithoutAWordAreNothing(heard: String, isOn: Bool) async {
    let words = await SpeechCleanup(isOn: { isOn }).clean(
      heard, locale: Locale(identifier: "en_US"))
    #expect(words.text.isEmpty)
  }

  @Test(arguments: ["7", "はい", "نعم", "हाँ"])
  func aWordInAnyScriptStays(heard: String) async {
    let words = await SpeechCleanup().clean(heard, locale: Locale(identifier: "ja_JP"))
    #expect(words.text == heard)
  }

  @Test(arguments: ["Um.", ", , , , ,"])
  func aRecordingWithoutAWordIsNothingHeard(heard: String) async {
    let microphone = FakeMicrophone()
    let session = DictationSession(microphone: microphone, speech: FakeSpeech(.success(heard)))
    session.start(locale: Locale(identifier: "en_US"))
    microphone.speak()
    session.finish()
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.nothingHeard) })
  }

  @Test("All new writing options off + en-US produces byte-for-byte baseline output")
  func allNewOptionsOffMatchesBaselineByteForByte() async {
    let settings = CleanupSettings(
      isOn: true, spokenEmoji: false, spokenPunctuation: false, casualMode: false)
    let off = SpeechCleanup(settings: { settings })
    let locale = Locale(identifier: "en_US")
    let baselineCleanup = TextCleanup(
      options: TextCleanupOptions(
        language: locale.identifier,
        removeFillers: true,
        spokenPunctuation: false,
        normalizeText: true,
        spokenEmoji: false))
    let fixtures: [(String, String)] = [
      ("I said, um, hello.", "I said, hello."),
      ("Um, thumbs up emoji.", "Thumbs up emoji."),
      ("Meet at three thirty pm.", "Meet at 3:30 PM."),
      ("It costs twenty five dollars.", "It costs $25."),
      ("The grace period expires.", "The grace period expires."),
      ("New line.", "New line."),
    ]
    for (heard, expected) in fixtures {
      let offTranscript = await off.clean(heard, locale: locale)
      let baselineText = baselineCleanup.clean(heard)
      #expect(offTranscript.text == expected)
      #expect(offTranscript.text == baselineText)
      #expect(offTranscript.casual == nil)
    }
  }
}
