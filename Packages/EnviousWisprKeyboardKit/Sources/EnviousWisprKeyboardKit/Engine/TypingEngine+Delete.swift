import UIKit

/// The delete key: tapped, held and accelerating.
@MainActor
extension TypingEngine {
  /// Held, delete repeats after 360 ms, accelerates at 850 ms and removes whole words after 1.4 s.
  static let repeatDelay: TimeInterval = 0.36
  static let repeatInterval: TimeInterval = 0.075
  static let fastRepeatAfter: TimeInterval = 0.85
  static let wordDeleteAfter: TimeInterval = 1.4

  /// Delete right after an autocorrection takes only the space or mark after it, as Apple's
  /// keyboard does (iOS 27.2), and the strip then offers what you typed (`offeringRevert`).
  /// `isRepeat`: the key is held, so nothing is taken back whole.
  func deleteBackward(isRepeat: Bool = false) {
    if !isRepeat {
      if undoRetroactiveRepairIfNeeded() { return }
      // The held space deletes nothing: ask before forgetting what we typed, and keep the
      // record when it answers, as the text has not changed.
      if dropsHeldSpace() { return }
    }
    retroactiveRepair.clearTransient()
    // Right after a swipe, delete takes back its whole word and the space it added.
    let swiped = swipedWord
    swipedWord = nil
    if !isRepeat, let swiped, deleteSwipedWord(swiped) { return }
    let before = typingContext
    if let last = before?.last, last.isLetter || last == "'", !tokenTaps.isEmpty {
      tokenTaps.removeLast()
    } else {
      tokenTaps.removeAll()
    }
    delete(1, from: before)
  }

  func deleteWordBackward() {
    retroactiveRepair.clearTransient()
    swipedWord = nil
    guard let before = typingContext, !before.isEmpty else {
      return deleteBackward(isRepeat: true)
    }
    let trimmed = before.reversed().drop(while: \.isWhitespace)
    let kept = trimmed.drop { !$0.isWhitespace }
    tokenTaps.removeAll()
    delete(max(1, before.count - kept.count), from: before)
  }

  /// The delete key held down (`repeatDelay`): one character a tick, two once it accelerates,
  /// whole words after `wordDeleteAfter`.
  func repeatDelete(heldFor held: TimeInterval) {
    if held >= Self.wordDeleteAfter {
      deleteWordBackward()
    } else {
      if held >= Self.fastRepeatAfter { deleteBackward(isRepeat: true) }
      deleteBackward(isRepeat: true)
    }
  }

  private func delete(_ count: Int, from before: String?) {
    rememberShadowDelete(before: before, count: count)
    deleteCharacters(count)
    autocorrect.noteDeleteAcrossCorrection(beforeDelete: before, afterDelete: typingContext)
    lastSpaceAt = nil
    didEdit()
  }
}
