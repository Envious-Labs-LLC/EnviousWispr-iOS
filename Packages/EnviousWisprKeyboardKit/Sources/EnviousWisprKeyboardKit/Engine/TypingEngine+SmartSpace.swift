import Foundation

/// The space after a word mid-sentence, where the text after the cursor already starts with a space
/// or a closing mark. A picked suggestion, or a space after a typed or swiped word (corrected or
/// not), types no second space there: the space is held, and goes in only if the next key starts
/// another word, as a swiped word's does (`spaceAfterSwipedWord`). "brown" in "brown fox" selected,
/// "black" and space typed, reads "black fox"; "cat" next reads "black cat fox". A mark goes
/// against the word ("black, fox"), delete takes the held space back (so an autocorrection's
/// revert follows as after a typed space, `offeringRevert`), and moving the cursor drops it. A
/// second press of the space bar types a space in the held one's place, as does every later one.
///
/// Apple's keyboard (iOS 27.2, a UITextField) types the second space after a typed word ("black
/// fox" with two spaces), and after a picked suggestion a word typed next joins the one after it
/// ("black catfox"). Holding the space reads right both ways.
///
/// Dictated and inserted text holds the space after it too (`holdSpaceAfterHostText`), with or
/// without anything after the cursor: "seconds." and a tap on a reads "seconds. A". The keys show
/// that capital at once, delete deletes a character, and with nothing after the cursor to stand
/// for the space, the space bar types it.
///
/// Where a letter or a digit follows the cursor, dictated text also types the space to it at once,
/// after the cursor (`typeBeforeSeparator`): "seconds. |Fox" would join the next typed word to
/// "Fox", so it reads "seconds.| Fox".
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

  /// Whether dictated or inserted `words` need a space between them and `after`, the text after
  /// the cursor: it starts with a letter or a digit, the field takes words, and `spacing` puts a
  /// space there.
  func needsSeparator(between words: String, and after: String?, by spacing: HostTextSpacing?)
    -> Bool
  {
    guard field.takesWords, let after, let next = after.first, next.isLetter || next.isNumber else {
      return false
    }
    return spacing?(after, words) == true
  }

  /// Types `words` and a space, then steps the cursor back before the space. The edit's record
  /// leaves the space out, as it is not before the cursor.
  func typeBeforeSeparator(_ words: String) {
    withOwnEdit {
      edit(typing: words + " ")
      hostShadow?.expected.removeLast()
      hostShadow?.raw.removeLast()
      target.adjustTextPosition(byCharacterOffset: -1)
    }
  }

  /// Return right after dictated text that typed its own space to the next word: the cursor steps
  /// over that space first, so it ends the line rather than starting the new one.
  func stepOverSeparator() {
    withOwnEdit { target.adjustTextPosition(byCharacterOffset: 1) }
  }

  /// Whether a change the field reports is our own separator coming back. iOS gives the text after
  /// the cursor only up to the end of its sentence (measured on 27.2), so the space can return
  /// without the word after it.
  var isSeparatorEcho: Bool {
    guard let sent = separatorSent, !hasSelection, textBefore == suggestionSpaceBefore,
      let after = target.documentContextAfterInput
    else { return false }
    return after.first == " " && sent.hasPrefix(after)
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
      spaceBarHeld = true
      layerState.didInsert(" ", field: field)
      rebuildLayoutIfNeeded()
    }
    // The keys show a capital the space brings now; a shift you turn off after stays off.
    refreshAutoCapitalization()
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
    retroactiveRepair.clearTransient()
    suggestionSpaceBefore = nil
    edit(typing: " ")
  }

  /// Delete right after a held space takes it back and deletes nothing. True when it did. Not
  /// after dictated text, whose last character delete takes.
  func dropsHeldSpace() -> Bool {
    guard spacePending, hostTextSpacing == nil else { return false }
    retroactiveRepair.clearTransient()
    suggestionSpaceBefore = nil
    // The capital the space brought goes with it.
    refreshAutoCapitalization()
    refreshSuggestions()
    onChange?()
    return true
  }
}
