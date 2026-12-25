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
    letterTypedAt = nil
    if hasSelection { return deleteSelection() }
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
    let before = typingContext ?? ""
    if let last = before.last, last.isLetter || last == "'", !tokenTaps.isEmpty {
      tokenTaps.removeLast()
    } else {
      tokenTaps.removeAll()
    }
    delete(1, from: before)
  }

  /// Whether a touch went down on delete's edge and the next-letter odds gave it to a letter.
  func isLentByDelete(_ id: Int) -> Bool {
    guard let touch = touches[id], touch.claimed, !touch.committed, touch.key.character != nil
    else { return false }
    return layout.hitTest(touch.downPoint)?.kind == .delete
  }

  /// Held or slid left, such a touch was meant for delete: it deletes, as it would have when it
  /// went down, and stays delete's. False when it is no such touch.
  func returnToDelete(_ id: Int) -> Bool {
    guard isLentByDelete(id), let delete = layout.key(.delete) else { return false }
    touches[id]?.key = delete
    touches[id]?.claimed = false
    deleteBackward()
    onChange?()
    return true
  }

  func deleteWordBackward() {
    if hasSelection { return deleteSelection() }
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

  private func delete(_ count: Int, from before: String) {
    // The field may hold text it does not report, so an empty report still deletes.
    if before.isEmpty { deleteOnce() } else { edit(taking: String(before.suffix(count))) }
    autocorrect.noteDeleteAcrossCorrection(beforeDelete: before, afterDelete: typingContext)
    lastSpaceAt = nil
    didEdit()
  }

  /// What is selected goes, and nothing before it.
  private func deleteSelection() {
    forgetWords()
    swipeRetries.forget()
    autocorrect.forgetCorrection()
    deleteOnce()
    didEdit()
  }

  /// One delete that leaves the text before the cursor, as far as it is known, as it was.
  private func deleteOnce() {
    rememberTypingContext(before: typingContext, inserted: "")
    withOwnEdit { target.deleteBackward() }
  }
}
