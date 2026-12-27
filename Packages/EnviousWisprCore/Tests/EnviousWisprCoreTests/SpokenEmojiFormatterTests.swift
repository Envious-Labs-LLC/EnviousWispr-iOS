import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("SpokenEmojiFormatter")
struct SpokenEmojiFormatterTests {
  @Test("Converts canonical phrases, synonyms, and emoticon trigger while keeping ordinary words")
  func convertsTriggeredEmojiAndLeavesBareWords() {
    let formatter = SpokenEmojiFormatter()

    #expect(formatter.format("thumbs up emoji") == "👍")
    #expect(formatter.format("I approve thumbs up emoji.") == "I approve 👍.")
    #expect(formatter.format("Sending a heart emoticon!") == "Sending a ❤️!")
    #expect(formatter.format("Say thumbs up, emoji.") == "Say 👍.")
    #expect(formatter.format("Mrs. Claus emoji") == "🤶")

    // Bare phrases without a trigger word never become emoji.
    #expect(formatter.format("There is a fire outside.") == "There is a fire outside.")
    #expect(
      formatter.format("I gave it a thumbs up yesterday.") == "I gave it a thumbs up yesterday.")
    #expect(formatter.format("red heart") == "red heart")
  }

  @Test("Leaves literal discussion phrases untouched")
  func discussionNounsSuppressConversion() {
    let formatter = SpokenEmojiFormatter()

    #expect(
      formatter.format("Open the red heart emoji keyboard.") == "Open the red heart emoji keyboard."
    )
    #expect(formatter.format("Tap the thumbs up emoji button") == "Tap the thumbs up emoji button")
    #expect(formatter.format("Check the heart emoji picker") == "Check the heart emoji picker")
    #expect(formatter.format("Check the fire emoji unicode") == "Check the fire emoji unicode")
    #expect(formatter.format("Use the wave emoticon symbol") == "Use the wave emoticon symbol")
  }

  @Test("Phonetic fallback converts close mishearings and declines ambiguous/distant candidates")
  func phoneticFallbackWithAmbiguityAndDistanceGuards() {
    let custom = SpokenEmojiFormatter(entries: [
      SpokenEmojiFormatter.Entry(phrase: "sad face", emoji: "😢", synonyms: ["sad"]),
      SpokenEmojiFormatter.Entry(phrase: "fire", emoji: "🔥", synonyms: []),
      SpokenEmojiFormatter.Entry(phrase: "smile", emoji: "😊", synonyms: ["grin"]),
    ])

    // "sod" -> Soundex S300 matching synonym "sad" within exact Levenshtein 1.
    #expect(custom.format("I feel sod emoji") == "I feel 😢")
    // Far mishearing exceeds exact Levenshtein <= 2 budget.
    #expect(custom.format("zzzzzz emoji") == "zzzzzz emoji")

    // Ambiguous Soundex tie (margin < 0.05) declines conversion.
    let ambiguous = SpokenEmojiFormatter(entries: [
      SpokenEmojiFormatter.Entry(phrase: "cat", emoji: "🐱"),
      SpokenEmojiFormatter.Entry(phrase: "cot", emoji: "🛏️"),
    ])
    #expect(ambiguous.format("cit emoji") == "cit emoji")
  }

  @Test("Spacing around quotes, parentheses, punctuation, and multiple triggers")
  func outputSpacingRules() {
    let formatter = SpokenEmojiFormatter()

    #expect(formatter.format("I said \"thumbs up emoji\".") == "I said \"👍\".")
    #expect(formatter.format("Look (thumbs up emoji) here") == "Look (👍) here")
    #expect(
      formatter.format("thumbs up emoji and red heart emoji") == "👍 and ❤️")
  }

  @Test("Protected dictionary and snippet sentinels are never consumed")
  func protectedSentinelsAreNeverConsumed() {
    let formatter = SpokenEmojiFormatter()
    let snip = "EWSNIP00000000000000000000000000000001"

    // Suffix after snippet still converts while snippet token stays intact.
    #expect(
      formatter.format("\(snip) thumbs up emoji", protectedSentinels: [snip])
        == "\(snip) 👍")
    // Direct word+snippet cannot span across sentinel.
    #expect(
      formatter.format("\u{E000}0\u{E001} emoji", protectedSentinels: [])
        == "\u{E000}0\u{E001} emoji")
    #expect(
      formatter.format("\(snip) emoji", protectedSentinels: [snip])
        == "\(snip) emoji")

    // Full TextCleanup integration protects custom dictionary words around spoken emoji.
    let cleanup = TextCleanup(
      dictionary: [CustomWordEntry(word: "SwiftUI")],
      options: TextCleanupOptions(language: "en-US", spokenEmoji: true)
    )
    #expect(cleanup.clean("swiftui thumbs up emoji") == "SwiftUI 👍")
  }

  @Test("Non-English routes never run English spoken emoji conversion")
  func nonEnglishRoutesNeverConvert() {
    for lang in ["de-DE", "es-MX", "ja-JP", "fr-FR"] {
      let cleanup = TextCleanup(
        options: TextCleanupOptions(language: lang, spokenEmoji: true))
      #expect(cleanup.clean("thumbs up emoji") == "thumbs up emoji")
    }
  }

  @Test("Bundled emoji dictionary loads lazily only on trigger and evicts on TextCleanup.rest()")
  func lazyLoadAndRestEviction() {
    TextCleanup.rest()
    #expect(SpokenEmojiFormatter.isDictionaryLoaded == false)

    // Non-emoji utterance leaves dictionary unloaded.
    let formatter = SpokenEmojiFormatter()
    #expect(
      formatter.format("Plain text with no trigger words.") == "Plain text with no trigger words.")
    #expect(SpokenEmojiFormatter.isDictionaryLoaded == false)

    // Trigger loads dictionary once, then TextCleanup.rest() releases it.
    #expect(formatter.format("thumbs up emoji.") == "👍.")
    #expect(SpokenEmojiFormatter.isDictionaryLoaded == true)

    TextCleanup.rest()
    #expect(SpokenEmojiFormatter.isDictionaryLoaded == false)

    // Reloads cleanly on next trigger.
    #expect(formatter.format("fire emoji") == "🔥")
    #expect(SpokenEmojiFormatter.isDictionaryLoaded == true)
    TextCleanup.rest()
  }
}
