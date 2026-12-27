import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("EmojiRestorer & SpokenTakeBack Emoji Guard")
struct EmojiRestorerTests {
  private let restorer = EmojiRestorer()

  @Test("No-emoji input returns polished text byte-for-byte with zero alterations")
  func noEmojiFastPath() {
    let result = restorer.restore(
      polished: "We met on Tuesday.", prePolish: "we met on tuesday")
    #expect(
      result
        == EmojiRestorer.Result(
          text: "We met on Tuesday.", emojiInInput: 0, dropped: 0, restored: 0))
  }

  @Test("Restores dropped emoji at left, right, sentence-break, and post-punctuation anchors")
  func restoresDroppedEmojiAtAnchors() {
    let trailing = restorer.restore(
      polished: "Great work today.", prePolish: "great work today 👍")
    #expect(trailing.text == "Great work today 👍.")
    // Verify anchor after word "today" puts 👍 right after "today" / before sentence ender or after break.
    let endTrailing = restorer.restore(
      polished: "Sounds good.", prePolish: "sounds good 👍.")
    #expect(endTrailing.text == "Sounds good 👍.")

    let postComma = restorer.restore(
      polished: "Done, ship it!", prePolish: "done, 👍 ship it!")
    #expect(postComma.text == "Done, 👍 ship it!")

    let splitSentence = restorer.restore(
      polished: "Nice review? Let's ship.", prePolish: "nice review 👍 let's ship")
    #expect(splitSentence.text == "Nice review? 👍 Let's ship.")

    let verbatimTrailingAfterEnder = restorer.restore(
      polished: "Done.", prePolish: "Done. 🚀")
    #expect(verbatimTrailingAfterEnder.text == "Done. 🚀")
  }

  @Test("Keycap 1️⃣ is restored when dropped, stays single when kept, and plain 1 is never emoji")
  func keycapsAndPlainDigits() {
    // Dropped keycap restored verbatim.
    let droppedKeycap = restorer.restore(
      polished: "Step one: open Settings.",
      prePolish: "1️⃣ Step one: open Settings.")
    #expect(droppedKeycap.emojiInInput == 1)
    #expect(droppedKeycap.dropped == 1)
    #expect(droppedKeycap.restored == 1)
    #expect(droppedKeycap.text == "1️⃣ Step one: open Settings.")

    // Already-kept keycap (including VS16-stripped variant) stays single.
    let keptExact = restorer.restore(
      polished: "Step 1️⃣ done.",
      prePolish: "step 1️⃣ done")
    #expect(keptExact.dropped == 0)
    #expect(keptExact.text == "Step 1️⃣ done.")

    let keptDetoned = restorer.restore(
      polished: "Step 1\u{20E3} done.",
      prePolish: "step 1️⃣ done")
    #expect(keptDetoned.dropped == 0)
    #expect(keptDetoned.text == "Step 1\u{20E3} done.")

    // Plain digits and copyright/trademark without VS16 are never treated as emoji.
    let plainNumber = restorer.restore(
      polished: "We bought 2 apples.",
      prePolish: "We bought 1 or 2 apples ©")
    #expect(plainNumber.emojiInInput == 0)
    #expect(plainNumber.text == "We bought 2 apples.")

    // Qualified symbol emoji (©️), flags (🇺🇸), and Unicode 18.0 blocks restore cleanly.
    let symbolAndUnicode18 = restorer.restore(
      polished: "Brand update.",
      prePolish: "Brand ©️ update 🇺🇸 🫫.")
    #expect(symbolAndUnicode18.emojiInInput == 3)
    #expect(symbolAndUnicode18.restored == 3)
    #expect(symbolAndUnicode18.text.contains("©️"))
    #expect(symbolAndUnicode18.text.contains("🇺🇸"))
    #expect(symbolAndUnicode18.text.contains("🫫"))
  }

  @Test("Skin tones match without duplicating when stripped, and restore verbatim when dropped")
  func skinToneMatchingAndVerbatimRestore() {
    let deToned = restorer.restore(
      polished: "Thanks 👍.", prePolish: "thanks 👍🏽")
    #expect(deToned.dropped == 0)
    #expect(deToned.text == "Thanks 👍.")

    let droppedToned = restorer.restore(
      polished: "Thanks.", prePolish: "thanks 👍🏽")
    #expect(droppedToned.dropped == 1)
    #expect(droppedToned.text == "Thanks 👍🏽.")
  }

  @Test("Partially-kept emoji cluster preserves dictated order")
  func partiallyKeptClusterPreservesOrder() {
    let partial = restorer.restore(
      polished: "Happy birthday 🎉", prePolish: "happy birthday 🎉 🎂")
    #expect(partial.text == "Happy birthday 🎉 🎂")

    let partialFirstDropped = restorer.restore(
      polished: "Happy birthday 🎂", prePolish: "happy birthday 🎉 🎂")
    #expect(partialFirstDropped.text == "Happy birthday 🎉 🎂")
  }

  @Test("Blank polished output and bound overflows return polished untouched")
  func blankAndBoundedCaps() {
    #expect(restorer.restore(polished: "   \n ", prePolish: "hello 👍").text == "   \n ")

    // Exceeding maxAlignmentTokens (> 200) skips restoration cleanly.
    let words = (1...205).map { "word\($0)" }.joined(separator: " ")
    let pre = "👍 " + words
    let post = words
    let overTokenCap = restorer.restore(polished: post, prePolish: pre)
    #expect(overTokenCap.text == post)
    #expect(overTokenCap.restored == 0)

    // Exceeding maxEmojiClusters (> 64) skips cleanly.
    let manyEmoji = String(repeating: "👍 ", count: 66)
    let overClusterCap = restorer.restore(
      polished: "Done.", prePolish: manyEmoji + "Done.")
    #expect(overClusterCap.text == "Done.")
  }

  @Test("SpokenTakeBack strips retracted emoji without touching kept sentences")
  func spokenTakeBackStripsRetractedEmoji() {
    // Word + emoji immediately before cue -> retracted emoji removed.
    let inlineCut = SpokenTakeBack.removingRetractedSpan(
      from: "Let's get pizza 🍕 never mind tacos 🌮.",
      explainedBy: "Let's get tacos."
    )
    let inlineRestored = restorer.restore(polished: "Let's get tacos.", prePolish: inlineCut)
    #expect(inlineRestored.text == "Let's get tacos 🌮.")
    #expect(!inlineRestored.text.contains("🍕"))

    // Emoji immediately after last kept word ("get") where kept == head.count:
    // "👍" is right before "never mind" so it was retracted with the clause!
    let adjacentEmojiCut = SpokenTakeBack.removingRetractedSpan(
      from: "Let's get 👍 never mind tacos.",
      explainedBy: "Let's get tacos."
    )
    let adjacentRestored = restorer.restore(
      polished: "Let's get tacos.", prePolish: adjacentEmojiCut)
    #expect(adjacentRestored.text == "Let's get tacos.")
    #expect(!adjacentRestored.text.contains("👍"))

    // Earlier kept sentence keeps its emoji; retracted second sentence loses its emoji.
    let multiSentence = SpokenTakeBack.removingRetractedSpan(
      from: "Great news 🎉! Let's get pizza 🍕 never mind tacos 🌮.",
      explainedBy: "Great news! Let's get tacos."
    )
    let multiRestored = restorer.restore(
      polished: "Great news! Let's get tacos.", prePolish: multiSentence)
    #expect(multiRestored.text.contains("🎉"))
    #expect(multiRestored.text.contains("🌮"))
    #expect(!multiRestored.text.contains("🍕"))

    // Retracting whole second sentence keeps first sentence emoji intact.
    let wholeSentenceCut = SpokenTakeBack.removingRetractedSpan(
      from: "First 👍! Pizza 🍕 never mind tacos 🌮.",
      explainedBy: "First! Tacos."
    )
    let wholeRestored = restorer.restore(polished: "First! Tacos.", prePolish: wholeSentenceCut)
    #expect(wholeRestored.text.contains("👍"))
    #expect(wholeRestored.text.contains("🌮"))
    #expect(!wholeRestored.text.contains("🍕"))

    // Retracting a sentence after an earlier standalone emoji sentence preserves that standalone emoji.
    let standaloneMid = SpokenTakeBack.removingRetractedSpan(
      from: "Good news! 🎉! Let's order pizza. Actually, let's get tacos tonight.",
      explainedBy: "Good news! Let's get tacos tonight."
    )
    let standaloneMidRestored = restorer.restore(
      polished: "Good news! Let's get tacos tonight.", prePolish: standaloneMid)
    #expect(standaloneMidRestored.text.contains("🎉"))
    #expect(!standaloneMidRestored.text.contains("pizza"))

    let standaloneLeading = SpokenTakeBack.removingRetractedSpan(
      from: "🎉! Let's order pizza. Actually, let's get tacos tonight.",
      explainedBy: "Let's get tacos tonight."
    )
    #expect(standaloneLeading.contains("🎉"))
  }
}
