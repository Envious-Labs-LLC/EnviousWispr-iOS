import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("CasualEnding")
struct CasualEndingTests {
  @Test("Removes final Latin, CJK, and Devanagari full stops")
  func removesSupportedFullStops() {
    #expect(
      CasualEnding.removingFinalFullStop(
        "See you soon.", language: "en-US", spokenFinalFullStop: false)
        == "See you soon")
    #expect(
      CasualEnding.removingFinalFullStop("また明日。", language: "ja-JP", spokenFinalFullStop: false)
        == "また明日")
    #expect(
      CasualEnding.removingFinalFullStop("कल मिलते हैं।", language: "hi-IN", spokenFinalFullStop: false)
        == "कल मिलते हैं")

    // Preserves internal full stops and trailing whitespace-only after removal.
    #expect(
      CasualEnding.removingFinalFullStop(
        "First. Second.", language: "en-US", spokenFinalFullStop: false)
        == "First. Second")
  }

  @Test(
    "Keeps question marks, exclamation marks, commas, ellipses, abbreviations, quotes, ordinals, and blanks"
  )
  func preservesExceptions() {
    for keep in [
      "Are you coming?",
      "Sounds great!",
      "Hello,",
      "Well...",
      "Well…",
      "Meet at 5 p.m.",
      "Across the U.S.",
      "Apples, oranges, e.g.",
      "He earned a Ph.D.",
      "She said \"yes.\"",
      "(See above.)",
      ".",
    ] {
      #expect(
        CasualEnding.removingFinalFullStop(keep, language: "en-US", spokenFinalFullStop: false)
          == keep)
    }

    // German digit ordinal keeps its dot while English "at 3." drops it.
    #expect(
      CasualEnding.removingFinalFullStop(
        "Wir treffen uns am 3.", language: "de-DE", spokenFinalFullStop: false)
        == "Wir treffen uns am 3.")
    #expect(
      CasualEnding.removingFinalFullStop(
        "Meet at 3.", language: "en-US", spokenFinalFullStop: false)
        == "Meet at 3")
  }

  @Test("Spoken period keeps its final dot even in Casual mode across cleanup settings and German")
  func spokenFinalFullStopIsPreserved() {
    #expect(
      CasualEnding.removingFinalFullStop(
        "See you soon.", language: "en-US", spokenFinalFullStop: true)
        == "See you soon.")

    let enNormOn = TextCleanup(
      options: TextCleanupOptions(language: "en-US", spokenPunctuation: true, normalizeText: true)
    ).cleanReportingFinalFullStop("hello period")
    #expect(enNormOn == TextCleanupResult(text: "hello.", spokenFinalFullStop: true))
    #expect(
      CasualEnding.removingFinalFullStop(
        enNormOn.text, language: "en-US", spokenFinalFullStop: enNormOn.spokenFinalFullStop)
        == "hello.")

    let enNormOff = TextCleanup(
      options: TextCleanupOptions(
        language: "en-US", removeFillers: false, spokenPunctuation: true, normalizeText: false)
    ).cleanReportingFinalFullStop("hello period")
    #expect(enNormOff == TextCleanupResult(text: "hello.", spokenFinalFullStop: true))
    #expect(
      CasualEnding.removingFinalFullStop(
        enNormOff.text, language: "en-US", spokenFinalFullStop: enNormOff.spokenFinalFullStop)
        == "hello.")

    let german = TextCleanup(
      options: TextCleanupOptions(language: "de-DE", spokenPunctuation: true)
    ).cleanReportingFinalFullStop("Hallo Diktiere Punkt")
    #expect(german == TextCleanupResult(text: "Hallo.", spokenFinalFullStop: true))
    #expect(
      CasualEnding.removingFinalFullStop(
        german.text, language: "de-DE", spokenFinalFullStop: german.spokenFinalFullStop)
        == "Hallo.")
  }

  @Test("CasualEnding.applying returns updated text and exact leftOffMark iff a period was removed")
  func casualApplyingOutcome() {
    #expect(
      CasualEnding.applying("Hi.", language: "en-US", spokenFinalFullStop: false, isOn: true)
        == CasualEnding.Result(text: "Hi", leftOffMark: "."))
    #expect(
      CasualEnding.applying("また。", language: "ja-JP", spokenFinalFullStop: false, isOn: true)
        == CasualEnding.Result(text: "また", leftOffMark: "。"))
    #expect(
      CasualEnding.applying("Hi?", language: "en-US", spokenFinalFullStop: false, isOn: true)
        == CasualEnding.Result(text: "Hi?", leftOffMark: nil))
    #expect(
      CasualEnding.applying("Hi.", language: "en-US", spokenFinalFullStop: true, isOn: true)
        == CasualEnding.Result(text: "Hi.", leftOffMark: nil))
    #expect(
      CasualEnding.applying("Hi.", language: "en-US", spokenFinalFullStop: false, isOn: false)
        == CasualEnding.Result(text: "Hi.", leftOffMark: nil))
  }
}
