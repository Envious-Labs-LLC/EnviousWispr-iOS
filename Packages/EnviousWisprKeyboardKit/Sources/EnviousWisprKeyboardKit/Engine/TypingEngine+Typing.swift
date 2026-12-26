import UIKit

/// What a character, a space or return types, and what finishing a word corrects.
@MainActor
extension TypingEngine {
  func commitCharacter(_ key: KeyboardKey, at point: CGPoint) {
    guard let character = key.character else { return }
    spaceBeforeNextWord(character)
    let text = isUppercase ? character.uppercased() : character
    if layerState.layer == .letters { shift.didType() }
    if dropsSuggestionSpace(before: text) || !correctWord(endingWith: text) {
      insert(text, at: point)
    }
    letterTypedAt = character.first?.isLetter == true ? clock() : nil
  }

  func commitAccentSelection(_ chosen: String) {
    spaceBeforeNextWord(chosen)
    if layerState.layer == .letters { shift.didType() }
    insert(chosen, literally: true)
  }

  func typeReturn() {
    if target.enablesReturnKeyAutomatically == true, !target.hasText { return }
    // Read before a correction below forgets it.
    let overSeparator = separatorSent != nil && spacePending
    let afterSwipe = swipedWord != nil
    swipedWord = nil
    // A text replacement and the word's own correction go in on return too, as on Apple's
    // keyboard; the new line goes in on its own, so a field's return (send, search) still sees
    // just a line break.
    if !afterSwipe, !applyTextReplacement(ending: "") {
      autocorrect.decoderTaps = currentTokenTaps
      _ = finishWord(ending: "")
    }
    if overSeparator { stepOverSeparator() }
    insert("\n")
  }

  /// `point` is where the space bar was tapped, as on the unsplit keyboard.
  func typeSpace(at point: CGPoint? = nil) {
    letterTypedAt = nil
    // Space never autocorrects a swiped word: it is a reading, not a typo.
    let afterSwipe = swipedWord != nil
    swipedWord = nil
    let now = clock()
    if swallowsSpace(now: now) || typeSecondSpace(at: point, now: now) { return }
    let ending = holdsTypedSpace ? "" : " "
    defer { if ending.isEmpty { holdSpaceAfterWord(spaceBar: true) } }
    let before = editableContext
    let token = AutocorrectEngine.wordAtCursor(in: before)
    let prefix = before?.dropLast(token?.count ?? 0)
    let taps = currentTokenTaps
    // Read now: typing the space forgets the finished word.
    let earlier = finishedWord?.asEarlier
    autocorrect.decoderTaps = taps
    if !afterSwipe, applyTextReplacement(ending: ending) {
      lastSpaceAt = now
      return
    }
    if !afterSwipe, finishWord(ending: ending) {
      rememberFinishedWord(
        typed: token, taps: taps, space: point, after: prefix, following: earlier)
      lastSpaceAt = now
      layerState.didInsert(" ", field: field)
      rebuildLayoutIfNeeded()
      didEdit()
      return
    }
    let swipedFinished = afterSwipe ? finishedWord : nil
    insert(ending)
    if afterSwipe {
      finishedWord = swipedFinished
    } else if let token {
      rememberFinishedWord(
        typed: token, taps: taps, space: point, after: prefix, following: earlier)
    }
    lastSpaceAt = now
  }

  /// A space right after a picked suggestion, whose own space is typed or held already: it types
  /// none. It counts, so a quick second press after a typed one makes a period. Where the space
  /// bar's own space is held it types one, which never makes a period mid-sentence.
  private func swallowsSpace(now: TimeInterval) -> Bool {
    guard let before = suggestionSpaceBefore else { return false }
    if spaceBarHeld, spacePending {
      suggestionSpaceBefore = nil
      insert(" ")
      return true
    }
    // After dictated text with nothing after the cursor, no space stands there yet: type it.
    if hostTextSpacing != nil, !textAfterSeparates { return false }
    // The space is yours now: assigning it again drops the dictation's rule, and delete takes it
    // back as a typed one. A space the dictation typed still stands after the cursor.
    let separator = separatorSent
    suggestionSpaceBefore = spacePending ? before : nil
    if suggestionSpaceBefore != nil {
      separatorSent = separator
      spaceBarHeld = true
    }
    guard before == editableContext, before.last == " " || suggestionSpaceBefore != nil else {
      return false
    }
    lastSpaceAt = now
    tokenTaps.removeAll()
    layerState.didInsert(" ", field: field)
    rebuildLayoutIfNeeded()
    onChange?()
    return true
  }

  /// A space right after another: a period, unless the person turned that off.
  private func typeSecondSpace(at point: CGPoint?, now: TimeInterval) -> Bool {
    guard
      DoubleSpacePeriod.shouldReplace(
        before: editableContext, lastSpaceAt: lastSpaceAt, now: now, field: field)
    else { return false }
    if restoreLastLetter(space: point, now: now) { return true }
    let previous = editableContext.flatMap {
      AutocorrectEngine.wordAtCursor(in: String($0.dropLast()))
    }
    // With the double space period off this is a plain second space, remembered all the same: it
    // may have been the next word's first letter.
    let makesPeriod = options.typesPeriodOnDoubleSpace
    guard edit(taking: makesPeriod ? " " : "", typing: makesPeriod ? ". " : " ") else {
      return false
    }
    tokenTaps.removeAll()
    finishedWord = nil
    periodSpace = point.flatMap { point in
      editableContext.map {
        PeriodSpace(
          point: point, before: $0, previous: previous, at: now,
          document: target.documentIdentifier)
      }
    }
    retroactiveRepair.clearTransient()
    lastSpaceAt = nil
    layerState.didInsert(" ", field: field)
    rebuildLayoutIfNeeded()
    didEdit()
    return true
  }

  /// The first of two spaces was the word's last letter ("agai" and two spaces): the word gets
  /// it back, and the second space is the one after the word.
  private func restoreLastLetter(space: CGPoint?, now: TimeInterval) -> Bool {
    guard options.autocorrects, field.takesWords, target.autocorrectionType != .no,
      let finished = finishedWord, let tapped = finished.tapped,
      let before = editableContext, before == finished.before,
      let word = autocorrect.restoringLastLetter(
        to: tapped.typed, taps: tapped.taps, space: tapped.space, previous: finished.previous)
    else { return false }
    let restored = AutocorrectEngine.matchCase(of: finished.text, onto: word)
    if restored != finished.text {
      retroactiveRepair.clearTransient()
      let rendered = smartened(
        restored + " ", after: .some(before.dropLast(finished.text.count + 1).last))
      guard edit(taking: finished.text + " ", typing: rendered) else { return false }
      recordCorrection(
        original: finished.text, corrected: restored,
        changes: [.init(from: finished.text, to: restored)])
    }
    rememberFinishedWord(
      typed: restored, taps: tapped.taps + [tapped.space], space: space,
      after: before.dropLast(finished.text.count + 1), following: finished.earlier)
    lastSpaceAt = now
    layerState.didInsert(" ", field: field)
    rebuildLayoutIfNeeded()
    didEdit()
    return true
  }

  /// Types `text`. `literally`: as it is (an accent, an emoji), without smart punctuation.
  /// `point`: where the key was tapped.
  func insert(_ text: String, literally: Bool = false, at point: CGPoint? = nil) {
    retroactiveRepair.clearTransient()
    swipedWord = nil
    let isLetter = text.count == 1 && text.first?.isLetter == true
    // Anything but the next word's letters ends the chance to revise the word before.
    if !isLetter, text != "'" { finishedWord = nil }
    if isLetter {
      tokenTaps.append(point.map(unsplit))
    } else {
      tokenTaps.removeAll()
    }
    typeIntoField(text, literally: literally)
    lastSpaceAt = nil
    layerState.didInsert(text, field: field)
    rebuildLayoutIfNeeded()
    didEdit()
  }

  /// The taps of the word being typed when every letter came from a key, else nil.
  var currentTokenTaps: [CGPoint]? {
    let taps = tokenTaps.compactMap { $0 }
    return taps.count == tokenTaps.count && !taps.isEmpty ? taps : nil
  }
}

// MARK: - Finishing a word

extension TypingEngine {
  /// Punctuation that closes a word, as Apple's keyboard treats it: , . ! ? ; : ) and ".
  static let wordEnders: Set<Character> = SmartPunctuation.wordEnders

  /// Punctuation right after a word corrects it as space does ("teh," becomes "the,"), and goes in
  /// after the fix. Delete right after takes only the mark, as after a space. False when there is
  /// nothing to fix: the caller types the mark as usual. A "/" ends a word too ("teh/the"), with a
  /// sure fix only and no text replacement: it also joins paths and names in code
  /// (`AutocorrectEngine.replacementBeforeSlash`).
  func correctWord(endingWith text: String) -> Bool {
    guard text.count == 1, let mark = text.first, swipedWord == nil else { return false }
    let beforeSlash = mark == "/"
    guard beforeSlash || Self.wordEnders.contains(mark) else { return false }
    if !beforeSlash, applyTextReplacement(ending: text) { return true }
    let before = editableContext
    guard let last = before?.last, last.isLetter || last == "'",
      let token = AutocorrectEngine.wordAtCursor(in: before)
    else { return false }
    // "approx." and "etc." are abbreviations, not typos.
    if mark == ".", AutocorrectEngine.abbreviations.contains(token.lowercased()) { return false }
    autocorrect.decoderTaps = currentTokenTaps
    guard finishWord(ending: text, sureOnly: beforeSlash) else { return false }
    finishedWord = nil
    lastSpaceAt = nil
    layerState.didInsert(text, field: field)
    rebuildLayoutIfNeeded()
    didEdit()
    return true
  }

  /// Corrects the word before the cursor as `ending` (a space or a closing mark) finishes it, and
  /// revises the word before it now that this one follows (`RetroactiveWordRepair`). `sureOnly` (a
  /// "/"): only this word, and only a sure fix; nothing joined or revised. With Autocorrect off,
  /// nothing changes: false, and the caller types the ending.
  func finishWord(ending: String, sureOnly: Bool = false) -> Bool {
    guard options.autocorrects, let before = editableContext,
      let token = AutocorrectEngine.wordAtCursor(in: before)
    else { return false }
    // The person's own spelling of a word they dictated: it stays as typed.
    if keepsAsTyped?(token) == true { return false }
    let corrects = field.takesWords && target.autocorrectionType != .no
    // Typed again just as it was before autocorrect changed it: it stays.
    if corrects, autocorrect.consumeDismantledRetype(beforeInput: before) != nil { return false }
    if corrects, !sureOnly,
      takeBackPeriod(token: token, before: before, ending: ending)
        || joinWithFinishedWord(token: token, before: before, ending: ending)
    {
      return true
    }
    let fix =
      sureOnly
      ? autocorrect.replacementBeforeSlash(
        beforeInput: before, field: field, autocorrectionType: target.autocorrectionType)
      : autocorrect.replacementOnSpace(
        beforeInput: before, field: field, autocorrectionType: target.autocorrectionType)
    let word = fix?.replacement ?? token
    if !sureOnly, let finished = finishedWord,
      let revision = retroactiveRevision(
        of: finished, plainToken: token, nextWord: word, ending: ending, before: before)
    {
      swipedWord = nil
      commitRetroactiveRevision(
        revision, token: token, word: word, fix: fix, ending: ending, before: before)
      return true
    }
    guard let fix else { return false }
    retroactiveRepair.clearTransient()
    return applyCorrection(
      of: fix.original, to: word, ending: ending, before: before,
      changes: [.init(from: fix.original, to: word)])
  }

  /// The second of two quick spaces was the next word's first letter: "grab. offee" is "grab
  /// coffee", and so is "grab  offee" where they made no period.
  private func takeBackPeriod(token: String, before: String, ending: String) -> Bool {
    guard let period = periodSpace else { return false }
    periodSpace = nil
    let separator = period.before.hasSuffix(". ") ? ". " : "  "
    guard before == period.before + token, target.documentIdentifier == period.document,
      clock() - period.at <= 5,
      let previous = period.previous, before.hasSuffix(previous + separator + token),
      let word = autocorrect.restoringFirstLetter(
        to: token, space: period.point, previous: previous.lowercased())
    else { return false }
    retroactiveRepair.clearTransient()
    return applyCorrection(
      of: previous + separator + token, to: previous + " " + word, ending: ending, before: before,
      changes: [.init(from: token, to: word)])
  }

  /// Two words typed with a space hit by mistake between them ("th" "ere") become one.
  private func joinWithFinishedWord(token: String, before: String, ending: String) -> Bool {
    guard let finished = finishedWord, before == finished.before + token,
      let tapped = finished.tapped,
      let merged = autocorrect.merge(
        first: tapped.typed, firstTaps: tapped.taps, space: tapped.space, second: token,
        previous: finished.previous)
    else { return false }
    retroactiveRepair.clearTransient()
    return applyCorrection(
      of: finished.text + " " + token, to: merged, ending: ending, before: before,
      changes: [.init(from: token, to: merged)])
  }

  /// Puts `corrected` and `ending` in place of `original`, the end of `before`, and keeps the
  /// change for the strip's revert. False, changing nothing, when `edit` declines.
  private func applyCorrection(
    of original: String, to corrected: String, ending: String, before: String,
    changes: [AutocorrectEngine.AppliedCorrection.Change]
  ) -> Bool {
    let rendered = smartened(
      corrected + ending, after: .some(before.dropLast(original.count).last))
    guard edit(taking: original, typing: rendered) else { return false }
    tokenTaps.removeAll()
    if original != corrected {
      recordCorrection(original: original, corrected: corrected, changes: changes)
    }
    swipedWord = nil
    return true
  }

  /// Keeps the autocorrection just typed for the strip's revert.
  func recordCorrection(
    original: String, corrected: String, changes: [AutocorrectEngine.AppliedCorrection.Change]
  ) {
    let before = typingContext ?? ""
    let anchor =
      before.range(of: corrected, options: .backwards).map { String(before[..<$0.upperBound]) }
      ?? before
    autocorrect.recordAppliedCorrection(
      original: original, corrected: corrected, anchor: anchor, changes: changes)
  }

  /// Puts your text replacement (iPhone Settings, General, Keyboard) in place of its shortcut as
  /// `ending` (a space or a closing mark; nothing for return, whose new line follows) finishes it,
  /// as Apple's keyboard does (iOS 27.2), whatever autocorrect would do. There, delete right after
  /// takes only `ending` back, never the replacement: so no undo is recorded. False, typing
  /// nothing, when no shortcut ends the text.
  func applyTextReplacement(ending: String) -> Bool {
    guard field.takesWords, target.autocorrectionType != .no,
      let replaced = autocorrect.textReplacement(before: editableContext),
      edit(
        taking: replaced.typed,
        typing: replaced.replacement + smartened(ending, after: replaced.replacement.last))
    else { return false }
    tokenTaps.removeAll()
    swipedWord = nil
    finishedWord = nil
    retroactiveRepair.clearTransient()
    lastSpaceAt = nil
    layerState.didInsert(ending, field: field)
    rebuildLayoutIfNeeded()
    didEdit()
    return true
  }
}

// MARK: - Emoji

extension TypingEngine {
  /// An emoji picked from the strip, with its own space as any suggestion: in place of the word
  /// being typed ("smile" to 😊), or after a finished word ("pizza " to "pizza 🍕 "). A word it took
  /// the place of comes back as an autocorrection's does: delete takes the space, and the strip's
  /// left slot offers the word (`offeringRevert`).
  func acceptEmoji(_ suggestion: KeyboardSuggestion) {
    let token = AutocorrectEngine.wordAtCursor(in: editableContext)
    if let token { edit(taking: token) }
    insertPicked(suggestion.replacement)
    if let token {
      recordCorrection(original: token, corrected: suggestion.replacement, changes: [])
    }
  }
}
