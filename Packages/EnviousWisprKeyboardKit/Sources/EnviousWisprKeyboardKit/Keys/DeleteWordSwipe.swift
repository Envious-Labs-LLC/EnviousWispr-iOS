import UIKit

/// Press and hold delete, then slide left: each key width the finger travels left of where it
/// went down deletes one more word, sliding back right types those words back, and lifting the
/// finger keeps what is deleted. Words are what Option-Delete removes on a Mac: the spaces and
/// punctuation before the cursor go with the word in front of them. Only the text proxy is
/// used: each word deleted is remembered so it can be typed back.
@MainActor
final class DeleteWordSwipe {
  let touchID: Int
  private let engine: TypingEngine
  private let startX: CGFloat
  private let step: CGFloat
  /// What each step deleted, oldest first; a slide back types the last one back.
  private var deleted: [String] = []
  /// Once the finger is a key width left: hold-to-repeat stops and the slide owns delete.
  private(set) var isActive = false

  init(engine: TypingEngine, touchID: Int, startX: CGFloat) {
    self.engine = engine
    self.touchID = touchID
    self.startX = startX
    step = max(1, engine.layout.letterWidth)
  }

  /// The finger moved: delete or restore words until their count matches how far left it
  /// is. True once the slide is active.
  @discardableResult
  func move(to x: CGFloat) -> Bool {
    let before = engine.typingContext
    let wanted = max(0, Int(((startX - x) / step).rounded(.down)))
    if !isActive {
      guard wanted > 0 else { return false }
      isActive = true
    }
    var changed = false
    while deleted.count < wanted, deleteWord() {
      changed = true
    }
    while deleted.count > wanted, let text = deleted.popLast() {
      forgetWords()
      engine.edit(typing: text)
      engine.onSelectionStep?()
      changed = true
    }
    if changed {
      engine.autocorrect.noteDeleteAcrossCorrection(
        beforeDelete: before, afterDelete: engine.typingContext)
      engine.didEdit()
    }
    return true
  }

  /// The finger lifted (or the touch was cancelled): what is deleted stays deleted.
  func finish() {
    deleted.removeAll()
  }

  private func deleteWord() -> Bool {
    guard let before = engine.rawTypingContext, let count = Self.wordLength(before: before)
    else { return false }
    let text = String(before.suffix(count))
    guard engine.edit(taking: SmartPunctuation.plain(text)) else { return false }
    forgetWords()
    deleted.append(text)
    engine.onSelectionStep?()
    return true
  }

  private func forgetWords() {
    engine.forgetWords()
    engine.swipeRetries.forget()
    engine.autocorrect.clearDismantledCorrection()
  }

  /// How many characters at the end of `before` make up its last word with the spaces and
  /// punctuation after it, as Option-Delete counts them ("Hello, world. " ends in
  /// "world. "); nil when nothing is before the cursor. Only spaces and punctuation go at once.
  static func wordLength(before: String) -> Int? {
    guard !before.isEmpty else { return nil }
    var count = 0
    var index = before.endIndex
    while index > before.startIndex, !isWordCharacter(before[before.index(before: index)]) {
      index = before.index(before: index)
      count += 1
    }
    while index > before.startIndex, isWordCharacter(before[before.index(before: index)]) {
      index = before.index(before: index)
      count += 1
    }
    return count
  }

  /// Letters, digits, emoji and the apostrophe inside "don't" belong to a word.
  private static func isWordCharacter(_ character: Character) -> Bool {
    if character.isLetter || character.isNumber || character == "_" { return true }
    if character == "'" || character == "’" { return true }
    return character.unicodeScalars.first?.properties.isEmojiPresentation == true
  }
}
