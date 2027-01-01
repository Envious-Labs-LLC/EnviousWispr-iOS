import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("CasualEnding")
struct CasualEndingTests {
  @Test("Removes final full stop across Latin, CJK ideographic, and Devanagari scripts")
  func removesFinalFullStop() {
    #expect(
      CasualEnding.removingFinalFullStop(
        "Hello world.", language: "en", spokenFinalFullStop: false) == "Hello world")
    #expect(
      CasualEnding.removingFinalFullStop(
        "Hello world.   \n", language: "en", spokenFinalFullStop: false) == "Hello world   \n")
    #expect(
      CasualEnding.removingFinalFullStop(
        "First sentence. Second sentence.", language: "en", spokenFinalFullStop: false)
        == "First sentence. Second sentence")
    #expect(
      CasualEnding.removingFinalFullStop(
        "今日は晴れ。", language: "ja-JP", spokenFinalFullStop: false) == "今日は晴れ")
    #expect(
      CasualEnding.removingFinalFullStop(
        "नमस्ते।", language: "hi-IN", spokenFinalFullStop: false) == "नमस्ते")
  }

  @Test("Keeps question marks, exclamation marks, commas, and enclosed periods")
  func keepsOtherMarksAndEnclosedPeriods() {
    for text in [
      "Really?",
      "Great!",
      "Wait,",
      "(see above.)",
      "He said \"hello.\"",
      "Hello world",
      "",
      "   ",
    ] {
      #expect(
        CasualEnding.removingFinalFullStop(text, language: "en", spokenFinalFullStop: false)
          == text)
    }
  }

  @Test("Keeps explicit spoken final period")
  func keepsSpokenFinalFullStop() {
    #expect(
      CasualEnding.removingFinalFullStop(
        "Hello world.", language: "en", spokenFinalFullStop: true) == "Hello world.")
  }

  @Test("Keeps ellipsis and dotted abbreviations")
  func keepsEllipsisAndDottedAbbreviations() {
    for text in [
      "Wait...",
      "Wait…",
      "Meet at 9 a.m.",
      "Made in the U.S.",
      "Pick snacks, e.g.",
      "She earned a Ph.D.",
      "(a.m.",
    ] {
      #expect(
        CasualEnding.removingFinalFullStop(text, language: "en", spokenFinalFullStop: false)
          == text)
    }
  }

  @Test("Keeps digit dot ordinals outside English while stripping English digit trailing dot")
  func handlesNonEnglishOrdinals() {
    #expect(
      CasualEnding.removingFinalFullStop(
        "Wir treffen uns am 3.", language: "de-DE", spokenFinalFullStop: false)
        == "Wir treffen uns am 3.")
    #expect(
      CasualEnding.removingFinalFullStop(
        "Wir treffen uns am 3.", language: nil, spokenFinalFullStop: false)
        == "Wir treffen uns am 3.")
    #expect(
      CasualEnding.removingFinalFullStop(
        "I finished chapter 3.", language: "en-US", spokenFinalFullStop: false)
        == "I finished chapter 3")
  }

  @Test("Never leaves text blank")
  func neverLeavesBlankText() {
    #expect(
      CasualEnding.removingFinalFullStop(".", language: "en", spokenFinalFullStop: false) == ".")
    #expect(
      CasualEnding.removingFinalFullStop("  .  ", language: "en", spokenFinalFullStop: false)
        == "  .  ")
  }
}
