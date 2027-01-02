import Foundation
import Testing

@testable import EnviousWisprCore

extension TextCleanupSharedCacheTests {
  @Suite("SpokenEmojiFormatter", .serialized)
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
        formatter.format("Open the red heart emoji keyboard.")
          == "Open the red heart emoji keyboard."
      )
      #expect(
        formatter.format("Tap the thumbs up emoji button") == "Tap the thumbs up emoji button")
      #expect(formatter.format("Check the heart emoji picker") == "Check the heart emoji picker")
      #expect(formatter.format("Check the fire emoji unicode") == "Check the fire emoji unicode")
      #expect(formatter.format("Use the wave emoticon symbol") == "Use the wave emoticon symbol")
    }

    @Test("Longer aliases beat shorter canonicals and sentence breaks stay intact")
    func longestSpanBeatsCanonicalAndPreservesBoundaries() {
      let formatter = SpokenEmojiFormatter()

      // Multi-word aliases beat shorter canonical names when longest-span runs first.
      #expect(formatter.format("rocket ship emoji") == "🚀")
      #expect(formatter.format("birthday cake emoji") == "🎂")
      #expect(formatter.format("crescent moon emoji") == "🌙")
      #expect(formatter.format("glass of milk emoji") == "🥛")
      #expect(formatter.format("rolling eyes emoji") == "🙄")
      #expect(formatter.format("starry eyes emoji") == "🤩")

      // Sentence punctuation and line breaks are never erased between phrase and trigger.
      #expect(
        formatter.format("I like pizza. Emoji reactions are fun.")
          == "I like pizza. Emoji reactions are fun.")
      #expect(
        formatter.format("I like pizza!\nEmoji reactions are fun.")
          == "I like pizza!\nEmoji reactions are fun.")
      #expect(formatter.format("Wait. Thumbs up emoji") == "Wait. 👍")
      #expect(formatter.format("Mrs Claus emoji") == "🤶")

      // Ordinary words never trigger false phonetic or short-alias rewrites.
      #expect(formatter.format("Send a custom emoji") == "Send a custom emoji")
      #expect(formatter.format("No emoji") == "No emoji")
      #expect(formatter.format("No, emoji.") == "No, emoji.")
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
      // Direct word+snippet cannot span across sentinel, including enclosing or underscore-split sentinels.
      #expect(
        formatter.format("\u{E000}0\u{E001} emoji", protectedSentinels: [])
          == "\u{E000}0\u{E001} emoji")
      #expect(
        formatter.format("\u{E000}thumbs up emoji\u{E001}", protectedSentinels: [])
          == "\u{E000}thumbs up emoji\u{E001}")
      #expect(
        formatter.format("\(snip) emoji", protectedSentinels: [snip])
          == "\(snip) emoji")
      #expect(
        formatter.format("EWSNIP_100 emoji", protectedSentinels: ["EWSNIP_100"])
          == "EWSNIP_100 emoji")
      #expect(
        formatter.format("EWSNIP_thumbs up emoji", protectedSentinels: ["EWSNIP_thumbs"])
          == "EWSNIP_thumbs up emoji")
      #expect(
        formatter.format("EWSNIP_0 fire emoji", protectedSentinels: ["EWSNIP_0"])
          == "EWSNIP_0 🔥")

      // Full TextCleanup integration protects custom dictionary words and snippet sentinels.
      let cleanup = TextCleanup(
        dictionary: [CustomWordEntry(word: "SwiftUI")],
        options: TextCleanupOptions(
          language: "en-US",
          spokenEmoji: true,
          protectedSentinels: [snip]
        )
      )
      #expect(cleanup.clean("swiftui thumbs up emoji") == "SwiftUI 👍")
      #expect(cleanup.clean("\(snip) thumbs up emoji") == "\(snip) 👍")
      #expect(cleanup.clean("\(snip) emoji") == "\(snip) emoji")
    }

    @Test("TextCleanup runs spoken emoji before ITN and handles spoken comma spacing")
    func textCleanupRunsBeforeITNAndHandlesCommaPrefix() {
      let spoken = TextCleanup(
        options: TextCleanupOptions(
          language: "en-US",
          spokenPunctuation: true,
          normalizeText: true,
          spokenEmoji: true
        )
      )
      #expect(spoken.clean("red question mark emoji") == "❓")
      #expect(spoken.clean("red exclamation mark emoji") == "❗")
      #expect(spoken.clean("hundred points emoji") == "💯")
      #expect(spoken.clean("one hundred points emoji") == "one 💯")
      #expect(spoken.clean("three o'clock emoji") == "🕒")
      #expect(spoken.clean("say red question mark") == "say red?")
      #expect(spoken.clean("hello comma thumbs up emoji") == "hello, 👍")
      #expect(spoken.clean("Say thumbs up comma emoji period") == "Say 👍.")
      #expect(spoken.clean("Say thumbs up, emoji period") == "Say 👍.")
      #expect(spoken.clean("say comma hello emoji") == "say, hello emoji")
      #expect(spoken.clean("say comma wave emoji") == "say, 👋")

      let plain = TextCleanup(
        options: TextCleanupOptions(
          language: "en-US",
          spokenPunctuation: false,
          normalizeText: true,
          spokenEmoji: true
        )
      )
      #expect(plain.clean("hello comma thumbs up emoji") == "hello comma 👍")
      #expect(plain.clean("comma, thumbs up emoji") == "comma, 👍")
      #expect(plain.clean("Say thumbs up comma emoji") == "Say thumbs up comma emoji")
      #expect(plain.clean("red question mark emoji") == "❓")
      #expect(plain.clean("three o'clock emoji") == "🕒")
    }

    @Test(
      "Possessives, hyphenated compounds, and plural triggers stay literal without loading cache")
    func possessivesHyphensAndPluralsStayLiteral() {
      TextCleanup.rest()
      #expect(SpokenEmojiFormatter.isDictionaryLoaded == false)

      let formatter = SpokenEmojiFormatter()
      #expect(formatter.format("fire emojis") == "fire emojis")
      #expect(formatter.format("heart emoticons") == "heart emoticons")
      #expect(
        formatter.format("fire comma emojis", spokenPunctuation: true) == "fire comma emojis")
      #expect(
        formatter.format("The fire emoji's color changed.") == "The fire emoji's color changed.")
      #expect(
        formatter.format("The fire comma emoji's color changed.", spokenPunctuation: true)
          == "The fire comma emoji's color changed.")
      #expect(
        formatter.format("The fire emoji\u{2019}s color changed.")
          == "The fire emoji\u{2019}s color changed.")
      #expect(formatter.format("A heart emoji-themed party") == "A heart emoji-themed party")
      #expect(formatter.format("pre-emoji fire text") == "pre-emoji fire text")
      #expect(SpokenEmojiFormatter.isDictionaryLoaded == false)
    }

    @Test("TextCleanup applies spoken emoji across normalized, punctuation-only, and bare English")
    func textCleanupEnglishModesAndToggle() {
      let normalized = TextCleanup(
        options: TextCleanupOptions(
          language: "en-US",
          spokenPunctuation: false,
          normalizeText: true,
          spokenEmoji: true
        )
      )
      #expect(normalized.clean("i approve thumbs up emoji.") == "i approve 👍.")

      let punctuationOnly = TextCleanup(
        options: TextCleanupOptions(
          language: "en-US",
          spokenPunctuation: true,
          normalizeText: false,
          spokenEmoji: true
        )
      )
      #expect(punctuationOnly.clean("thumbs up emoji period") == "👍.")
      #expect(punctuationOnly.clean("say thumbs up comma emoji period") == "say 👍.")
      #expect(punctuationOnly.clean("say thumbs up, emoji period") == "say 👍.")

      let bareEnglish = TextCleanup(
        options: TextCleanupOptions(
          language: "en-US",
          spokenPunctuation: false,
          normalizeText: false,
          spokenEmoji: true
        )
      )
      #expect(bareEnglish.clean("thumbs up emoji") == "👍")

      let disabled = TextCleanup(
        options: TextCleanupOptions(
          language: "en-US",
          spokenPunctuation: false,
          normalizeText: true,
          spokenEmoji: false
        )
      )
      #expect(disabled.clean("thumbs up emoji") == "thumbs up emoji")
    }

    @Test("Non-English routes never run English spoken emoji conversion")
    func nonEnglishRoutesNeverConvert() {
      for lang in ["de-DE", "es-MX", "ja-JP", "fr-FR"] {
        let cleanup = TextCleanup(
          options: TextCleanupOptions(language: lang, spokenEmoji: true))
        #expect(cleanup.clean("thumbs up emoji") == "thumbs up emoji")
      }
    }

    @Test("Custom entries override bundled dictionary and empty entries fail open")
    func customAndEmptyEntries() {
      let custom = SpokenEmojiFormatter(entries: [
        SpokenEmojiFormatter.Entry(phrase: "high five", emoji: "🙌", synonyms: ["clap hands"])
      ])
      #expect(custom.format("high five emoji") == "🙌")
      #expect(custom.format("clap hands emoticon") == "🙌")
      #expect(custom.format("thumbs up emoji") == "thumbs up emoji")

      let empty = SpokenEmojiFormatter(entries: [])
      #expect(empty.format("thumbs up emoji") == "thumbs up emoji")
    }

    @Test("Bundled emoji dictionary loads lazily only on trigger and evicts on TextCleanup.rest()")
    func lazyLoadAndForgetCacheEviction() {
      TextCleanup.rest()
      #expect(SpokenEmojiFormatter.isDictionaryLoaded == false)

      // Non-emoji utterance leaves dictionary unloaded.
      let formatter = SpokenEmojiFormatter()
      #expect(
        formatter.format("Plain text with no trigger words.") == "Plain text with no trigger words."
      )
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
}
