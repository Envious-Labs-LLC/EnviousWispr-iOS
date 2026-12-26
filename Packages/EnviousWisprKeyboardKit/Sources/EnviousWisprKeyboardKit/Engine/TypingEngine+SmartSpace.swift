import Foundation

/// The space after a word mid-sentence, where the text after the cursor already starts with a space
/// or a closing mark. A picked suggestion, or a space after a typed or swiped word (corrected or
/// not), types no second space there: the space is held, and goes in only if the next key starts
/// another word, as a swiped word's does (`spaceAfterSwipedWord`). "brown" in "brown fox" selected,
/// "black" and space typed, reads "black fox"; "cat" next reads "black cat fox". A mark goes
/// against the word ("black, fox"), delete takes the held space back (so an autocorrection's
/// revert follows as after a typed space, `offeringRevert`), and moving the cursor drops it.
///
/// Apple's keyboard (iOS 27.2, a UITextField) types the second space after a typed word ("black
/// fox" with two spaces), and after a picked suggestion a word typed next joins the one after it
/// ("black catfox"). Holding the space reads right both ways.
///
/// Dictated and inserted text holds the space after it too (`holdSpaceAfterHostText`), with or
/// without anything after the cursor: "seconds." and a tap on a reads "seconds. A". The keys show
/// that capital at once, delete deletes a character, and with nothing after the cursor to stand
/// for the space, the space bar types it.
@MainActor
extension TypingEngine {
  /// Marks a space never goes before: closing punctuation, quotes and apostrophes.
  static let closingMarks: Set<Character> = SmartPunctuation.closingMarks

  /// Whether the text after the cursor starts with what a space after the word before it
  /// would double: a space (not a line break) or a closing mark.
  var textAfterSeparates: Bool {
    guard let first = target.documentContextAfterInput.map(SmartPunctuation.plain)?.first else {
      return false
    }
    if first.isWhitespace { return !first.isNewline }
    return Self.closingMarks.contains(first)
  }

  /// Whether the space bar holds its space rather than typing it: right after a word or a
  /// mark, before a space, or right after a word, before a closing mark.
  var holdsTypedSpace: Bool {
    guard field.takesWords, !hasSelection, let last = typingContext?.last, !last.isWhitespace,
      textAfterSeparates
    else {
      return false
    }
    return target.documentContextAfterInput?.first?.isWhitespace == true || last.isLetter
      || last.isNumber
  }

  /// Whether a held space waits for the next key: nothing has changed since it was held.
  var spacePending: Bool {
    guard let held = suggestionSpaceBefore, held.last?.isWhitespace == false else { return false }
    return held == editableContext && (hostTextSpacing != nil || textAfterSeparates)
  }

  /// Holds the space after dictated or inserted text, in a field that takes words, where
  /// `spacing` puts one before a next word.
  func holdSpaceAfterHostText(_ spacing: @escaping HostTextSpacing) {
    guard field.takesWords, !hasSelection, let before = typingContext,
      before.last?.isWhitespace == false, spacing("a", rawTypingContext)
    else { return }
    suggestionSpaceBefore = before
    hostTextSpacing = spacing
  }

  /// The text before the cursor as the strip reads it: with a held space, as after a typed
  /// one, so the strip offers the next word rather than the word just finished.
  var stripBefore: String? {
    spacePending ? typingContext.map { $0 + " " } : typingContext
  }

  /// Holds the space after the word just finished, until the next key. The space bar's
  /// counts as a space for the keys' page too: 123 goes back to ABC.
  func holdSpaceAfterWord(spaceBar: Bool = false) {
    suggestionSpaceBefore = typingContext
    if spaceBar {
      layerState.didInsert(" ", field: field)
      rebuildLayoutIfNeeded()
    }
    refreshSuggestions()
  }

  /// Types the held space before a pick from the strip, which then offers the next word:
  /// the pick goes in after it, as after a typed space, never in the finished word's place.
  func typeHeldSpace(before suggestion: KeyboardSuggestion) {
    guard spacePending,
      suggestion.kind != .revert,
      !isRetroactiveReapplySuggestion(suggestion),
      suggestions.contains(suggestion)
    else { return }
    suggestionSpaceBefore = nil
    edit(typing: " ")
  }

  /// Types a picked suggestion's word and the space after it, held where the text after the
  /// cursor separates it already (`textAfterSeparates`).
  func insertPicked(_ word: String) {
    retroactiveRepair.clearTransient()
    let holds = textAfterSeparates
    insert(holds ? word : word + " ")
    if holds {
      holdSpaceAfterWord()
    } else {
      suggestionSpaceBefore = typingContext
    }
  }

  /// Types the held space before `text`, the next key, when it starts another word (anything
  /// that does not attach to the previous word); else a swiped word's (`spaceAfterSwipedWord`).
  func spaceBeforeNextWord(_ text: String) {
    guard spacePending, let first = text.first,
      !Self.attachesAfterWord(first, before: typingContext),
      hostTextSpacing?(text, rawTypingContext) != false
    else {
      return spaceAfterSwipedWord(before: text)
    }
    // After dictated text the keys already show the capital the space brings: a shift you
    // turned off since stays off.
    let capitalShown = hostTextSpacing != nil
    retroactiveRepair.clearTransient()
    suggestionSpaceBefore = nil
    edit(typing: " ")
    if !capitalShown, shift.state == .off { refreshAutoCapitalization() }
  }

  /// Delete right after a held space takes it back and deletes nothing. True when it did. Not
  /// after dictated text, whose last character delete takes.
  func dropsHeldSpace() -> Bool {
    guard spacePending, hostTextSpacing == nil else { return false }
    retroactiveRepair.clearTransient()
    suggestionSpaceBefore = nil
    refreshSuggestions()
    onChange?()
    return true
  }
}
