import Testing

@testable import EnviousWisprCore

@Suite("EmojiRestorer")
struct EmojiRestorerTests {
  private let restorer = EmojiRestorer()

  @Test("Blank or whitespace-only polished output is returned unchanged")
  func blankPolishedOutputIsNoOp() {
    let pre = "Thanks for helping today 🙏"
    for blank in ["", "   ", "\n\t  \n"] {
      let result = restorer.restoreResult(prePolish: pre, polished: blank)
      #expect(result.text == blank)
      #expect(result.dropped == 0)
      #expect(result.restored == 0)
    }
  }

  @Test("Returns polished byte-for-byte when prePolish has no emoji or none were dropped")
  func noOpWhenNothingDropped() {
    let plain = restorer.restoreResult(prePolish: "Hello world", polished: "Hello, world.")
    #expect(plain.text == "Hello, world.")
    #expect(plain.emojiInInput == 0)
    #expect(plain.dropped == 0)

    let kept = restorer.restoreResult(
      prePolish: "Great job 🎉 today",
      polished: "Great job today 🎉!"
    )
    #expect(kept.text == "Great job today 🎉!")
    #expect(kept.emojiInInput == 1)
    #expect(kept.dropped == 0)
    #expect(kept.restored == 0)
  }

  @Test("Restores single and contiguous multi-emoji runs verbatim")
  func singleAndMultiEmojiRuns() {
    let single = restorer.restoreResult(
      prePolish: "I am so excited 🚀 to ship this",
      polished: "I'm so excited to ship this."
    )
    #expect(single.text == "I'm so excited 🚀 to ship this.")
    #expect(single.emojiInInput == 1)
    #expect(single.dropped == 1)
    #expect(single.restored == 1)

    let run = restorer.restoreResult(
      prePolish: "Happy birthday 🎉🎂🥳 friend",
      polished: "Happy birthday, friend!"
    )
    #expect(run.text == "Happy birthday 🎉🎂🥳, friend!")
    #expect(run.emojiInInput == 3)
    #expect(run.dropped == 3)
    #expect(run.restored == 3)

    let spacedRun = restorer.restore(
      prePolish: "We did it 🎉  🔥 today",
      polished: "We did it today."
    )
    #expect(spacedRun == "We did it 🎉  🔥 today.")
  }

  @Test("Normalizes VS16 and skin tones for matching while restoring verbatim when dropped")
  func vs16AndSkinTones() {
    // Dropped toned / VS16 emoji restore verbatim with modifier intact.
    let droppedTone = restorer.restore(
      prePolish: "Sounds good 👍🏽 see you soon ❤️",
      polished: "Sounds good, see you soon."
    )
    #expect(droppedTone == "Sounds good 👍🏽, see you soon ❤️.")

    // Kept-but-detoned or VS16-stripped emoji count as kept (no duplicate inserted).
    let detoned = restorer.restoreResult(
      prePolish: "Sounds good 👍🏽 and love ❤️",
      polished: "Sounds good 👍 and love ❤."
    )
    #expect(detoned.text == "Sounds good 👍 and love ❤.")
    #expect(detoned.dropped == 0)
    #expect(detoned.restored == 0)
  }

  @Test(
    "Excludes keycap digits and copyright/trademark symbols while restoring mixed dropped emoji")
  func excludesKeycapsAndLegalSymbols() {
    let pre = "Option 1️⃣ from Acme© and Brand® and Foo™"
    let polished = "Option 1 from Acme, Brand, and Foo."
    let result = restorer.restoreResult(prePolish: pre, polished: polished)
    #expect(result.text == polished)
    #expect(result.emojiInInput == 0)

    let mixed = restorer.restoreResult(
      prePolish: "Pick 1️⃣ today 👍 please",
      polished: "Pick 1 today please."
    )
    #expect(mixed.text == "Pick 1 today 👍 please.")
    #expect(mixed.emojiInInput == 1)
    #expect(mixed.dropped == 1)
    #expect(mixed.restored == 1)
  }

  @Test(
    "Detects Unicode emoji outside base astral blocks, ZWJ sequences, and flags",
    arguments: [
      "‼️", "⁉️", "ℹ️", "Ⓜ️", "▪️", "▫️", "▶️", "◀️", "◻️", "◼️", "◽", "◾", "⤴️",
      "⤵️", "〰️", "〽️", "㊗️", "㊙️", "👨‍👩‍👧‍👦", "🇺🇸",
    ]
  )
  func detectsExtendedEmojiZWJAndFlags(glyph: String) {
    let restored = restorer.restore(
      prePolish: "That was an amazing finish \(glyph)",
      polished: "That was an amazing finish."
    )
    #expect(restored == "That was an amazing finish \(glyph).")
  }

  @Test("Disambiguates repeated occurrences via LCS alignment and prefers exact tone matches")
  func repeatedAnchorsAndExactFirstMatching() {
    let repeatedWord = restorer.restore(
      prePolish: "Run tests then run deploy 🚀 now",
      polished: "Run tests, then run deploy now."
    )
    #expect(repeatedWord == "Run tests, then run deploy 🚀 now.")

    // Earlier occurrence dropped, later occurrence kept -> restores on the earlier anchor.
    let repeatedEmoji = restorer.restore(
      prePolish: "Morning tea ☕ and afternoon coffee ☕",
      polished: "Morning tea and afternoon coffee ☕."
    )
    #expect(repeatedEmoji == "Morning tea ☕ and afternoon coffee ☕.")

    // Same preceding word "job" at two positions -> Maya gets her dropped thumb, Alex keeps his.
    let mayaAlex = restorer.restore(
      prePolish: "Great job 👍, Maya. Great job 👍, Alex.",
      polished: "Great job, Maya. Great job 👍, Alex."
    )
    #expect(mayaAlex == "Great job 👍, Maya. Great job 👍, Alex.")

    // Exact match reserves 👍🏻 for 👍🏻 so 👍🏽 restores before it without colliding.
    let exactToneFirst = restorer.restore(
      prePolish: "Thanks to both of you 👍🏽👍🏻 today",
      polished: "Thanks to both of you 👍🏻 today."
    )
    #expect(exactToneFirst == "Thanks to both of you 👍🏽👍🏻 today.")
  }

  @Test("Preserves inline anchor and source spacing in no-space CJK runs")
  func cjkNoSpaceAnchorAndSpacing() {
    let restored = restorer.restore(
      prePolish: "我们一起为今天的胜利👏欢呼吧",
      polished: "我们一起为今天的胜利欢呼吧！"
    )
    #expect(restored == "我们一起为今天的胜利👏欢呼吧！")
  }

  @Test("Handles opening and closing quotes and delimiters without stray spaces")
  func quoteAndDelimiterSpacing() {
    #expect(
      restorer.restore(prePolish: "She said \"yes 👍\"", polished: "She said \"yes\"")
        == "She said \"yes 👍\""
    )
    #expect(
      restorer.restore(prePolish: "She said “yes 👍”", polished: "She said “yes”")
        == "She said “yes 👍”"
    )
    #expect(restorer.restore(prePolish: "(👍 hello)", polished: "(hello)") == "(👍 hello)")
    #expect(restorer.restore(prePolish: "\"👍 hello\"", polished: "\"hello\"") == "\"👍 hello\"")
    #expect(restorer.restore(prePolish: "[👍 hello]", polished: "[hello]") == "[👍 hello]")
    #expect(restorer.restore(prePolish: "{👍 hello}", polished: "{hello}") == "{👍 hello}")
    #expect(restorer.restore(prePolish: "‘👍 hello’", polished: "‘hello’") == "‘👍 hello’")
  }

  @Test(
    "Handles punctuation attachment, bound trailing symbols, hyphenated words, and sentence breaks")
  func punctuationAndCompoundAttachment() {
    let ender = restorer.restore(
      prePolish: "Great job 🎉",
      polished: "Great job!"
    )
    #expect(ender == "Great job 🎉!")

    let trailingAfterPeriod = restorer.restore(
      prePolish: "Done. 🚀",
      polished: "Done."
    )
    #expect(trailingAfterPeriod == "Done. 🚀")

    let percentBound = restorer.restore(
      prePolish: "Confidence is 100% 🔥 today",
      polished: "Confidence is 100% today."
    )
    #expect(percentBound == "Confidence is 100% 🔥 today.")

    let hyphenated = restorer.restore(
      prePolish: "Medium-high 🚀 priority",
      polished: "Medium-high priority."
    )
    #expect(hyphenated == "Medium-high 🚀 priority.")

    let afterComma = restorer.restore(
      prePolish: "Wait, 👍 call me",
      polished: "Wait, call me."
    )
    #expect(afterComma == "Wait, 👍 call me.")

    let insertedBreak = restorer.restore(
      prePolish: "Can you review 👍 tomorrow",
      polished: "Can you review? Tomorrow."
    )
    #expect(insertedBreak == "Can you review? 👍 Tomorrow.")

    let contractionNorm = restorer.restore(
      prePolish: "I can't 😊 wait",
      polished: "I can\u{2019}t wait."
    )
    #expect(contractionNorm == "I can\u{2019}t 😊 wait.")
  }

  @Test("Preserves relative order when part of an emoji cluster is kept")
  func partialKeptClusterOrder() {
    let restored = restorer.restore(
      prePolish: "Hello 🎉 🎂 world",
      polished: "Hello 🎉 world."
    )
    #expect(restored == "Hello 🎉 🎂 world.")

    let restoredBefore = restorer.restore(
      prePolish: "Hello 🎉 🎂 world",
      polished: "Hello 🎂 world."
    )
    #expect(restoredBefore == "Hello 🎉 🎂 world.")
  }

  @Test("Falls back to nearest surviving word when anchor word was deleted")
  func deletedAnchorFallback() {
    let sameSentence = restorer.restore(
      prePolish: "Alpha beta 👍 gamma. Delta epsilon.",
      polished: "Alpha gamma. Delta epsilon."
    )
    #expect(sameSentence == "Alpha 👍 gamma. Delta epsilon.")

    let wholeSentenceDeleted = restorer.restore(
      prePolish: "Start 👍. Next thing.",
      polished: "Next thing."
    )
    #expect(wholeSentenceDeleted == "👍 Next thing.")
  }

  @Test("Admission limits: restores at exact limits and returns polished unchanged above any limit")
  func admissionBounds() {
    // 1. maxInputUTF16 = 4_096 (use 3-UTF16-unit single graphemes so graphemes stay <= 2_048)
    let prefix = "ok 👍 "
    let multiUnitGrapheme = "a\u{0301}\u{0302}"  // 1 grapheme, 3 UTF-16 code units
    let remainingUTF16 = EmojiRestorer.maxInputUTF16 - prefix.utf16.count
    let triUnits = remainingUTF16 / 3
    let remainder = remainingUTF16 % 3
    let atUTF16Limit =
      prefix
      + String(repeating: multiUnitGrapheme, count: triUnits)
      + String(repeating: "a", count: remainder)
    #expect(atUTF16Limit.utf16.count == EmojiRestorer.maxInputUTF16)
    #expect(atUTF16Limit.count <= EmojiRestorer.maxGraphemes)
    let overUTF16Limit = atUTF16Limit + "a"
    #expect(restorer.restore(prePolish: atUTF16Limit, polished: "ok") == "ok 👍")
    #expect(restorer.restore(prePolish: overUTF16Limit, polished: "ok") == "ok")

    // 2. maxAlignmentTokens = 200
    let words200 = (1...EmojiRestorer.maxAlignmentTokens).map { "w\($0)" }.joined(separator: " ")
    let words201 = words200 + " w201"
    #expect(words200.utf16.count <= EmojiRestorer.maxInputUTF16)
    #expect(words201.utf16.count <= EmojiRestorer.maxInputUTF16)
    #expect(restorer.restore(prePolish: "👍 " + words200, polished: words200) == "👍 " + words200)
    #expect(restorer.restore(prePolish: "👍 " + words201, polished: words201) == words201)

    // 3. maxGraphemes = 2_048 (multi-byte scalar whose UTF-16 count is 1 per grapheme would hit UTF-16 at 2048;
    //    ASCII spaces give 1 UTF-16 per grapheme so 2_048 graphemes fits well under 4_096 UTF-16).
    let padAtGraphemeLimit = String(repeating: " ", count: EmojiRestorer.maxGraphemes - 5)
    let atGraphemeLimit = "hi 👍" + padAtGraphemeLimit + "!"
    let overGraphemeLimit = atGraphemeLimit + "!"
    #expect(atGraphemeLimit.count == EmojiRestorer.maxGraphemes)
    #expect(restorer.restore(prePolish: atGraphemeLimit, polished: "hi") == "hi 👍")
    #expect(restorer.restore(prePolish: overGraphemeLimit, polished: "hi") == "hi")

    // 4. maxEmojiClusters = 64
    let emoji64 = Array(repeating: "👍", count: EmojiRestorer.maxEmojiClusters).joined(
      separator: " ")
    let emoji65 = emoji64 + " 👍"
    #expect(restorer.restore(prePolish: "hi " + emoji64, polished: "hi") == "hi " + emoji64)
    #expect(restorer.restore(prePolish: "hi " + emoji65, polished: "hi") == "hi")

    // 5. Oversized polished output also declines cleanly.
    #expect(restorer.restore(prePolish: "hi 👍", polished: words201) == words201)
  }

  @Test("Preserves EWSNIP sentinel tokens atomically alongside dropped emoji")
  func preservesEWSNIPSentinelsAtomically() {
    let s1 = "EWSNIP0a1b2c3d4e5f67890123456789abcdef"
    let s2 = "EWSNIPfallback0"
    let s3 = "EWSNIP1_def"

    let beforeSentinel = restorer.restore(
      prePolish: "Hey 👋 \(s1) please check",
      polished: "Hey \(s1), please check."
    )
    #expect(beforeSentinel == "Hey 👋 \(s1), please check.")
    #expect(beforeSentinel.contains(s1))

    let afterSentinel = restorer.restore(
      prePolish: "Send to \(s1) 👍 and \(s2) 🚀",
      polished: "Send to \(s1) and \(s2)."
    )
    #expect(afterSentinel == "Send to \(s1) 👍 and \(s2) 🚀.")
    #expect(afterSentinel.contains(s1))
    #expect(afterSentinel.contains(s2))

    let underscoreSentinel = restorer.restore(
      prePolish: "Use \(s3) 🎉 please",
      polished: "Use \(s3) please."
    )
    #expect(underscoreSentinel == "Use \(s3) 🎉 please.")
    #expect(underscoreSentinel.contains(s3))

    let adjacentNoSpace = restorer.restore(
      prePolish: "\(s1)👍",
      polished: s1
    )
    #expect(adjacentNoSpace == "\(s1) 👍")
    #expect(adjacentNoSpace.contains(s1))
  }
}
