import UIKit

/// The emoji key, its panel, the emoji search (the letter keys type into it while the results sit
/// above), and the strip's emoji for the word typed or just finished ("pizza " offers 🍕).
///
/// The index (`EmojiLibrary`, a mapped file and about 0.7 MB of offsets) loads on the first emoji
/// key press or finished word and stays while the keyboard runs, apart from memory warnings; the
/// panel, its grid and the search go when the panel closes.
extension TypingKeyboardView {
  /// Emoji go in text fields that take any text: not web or email addresses or ASCII-only fields.
  func refreshEmojiKey() {
    let document = routedTarget.document
    let takesEmoji =
      KeyboardFieldRouting.route(for: document).field.takesWords
      && document.keyboardType != .asciiCapable
    showsEmojiSuggestions = takesEmoji
    guard engine.showsEmoji != takesEmoji else { return }
    engine.showsEmoji = takesEmoji
    plane.setNeedsDisplay()
    setNeedsLayout()
  }

  func loadEmojiLibrary() -> EmojiLibrary? {
    if emojiLibrary == nil { emojiLibrary = EmojiLibrary.bundled() }
    return emojiLibrary
  }

  // MARK: Panel

  func emojiKeyTapped() {
    // The panel would cover the only key that stops a recording.
    guard !microphone.isRecording else { return }
    if routedTarget.isSearching { endEmojiSearch() } else { openEmojiPanel() }
  }

  func openEmojiPanel() {
    guard emojiPanel == nil, let library = loadEmojiLibrary() else { return }
    plane.cancelAllTouches()
    let panel = EmojiPanelView(library: library, usage: emojiUsage)
    panel.palette = palette
    panel.onKeyDown = { [weak self] in
      self?.feedback.keyDown()
      self?.onTouch?()
    }
    panel.onSelectionStep = { [weak self] in self?.feedback.selectionChanged() }
    panel.onInsert = { [weak self] in self?.insertEmoji($0, entry: $1) }
    panel.onDelete = { [weak self] in self?.engine.deleteBackward() }
    panel.onDeleteRepeat = { [weak self] in self?.engine.repeatDelete(heldFor: $0) }
    panel.onLetters = { [weak self] in self?.closeEmojiPanel() }
    panel.onSearch = { [weak self] in self?.beginEmojiSearch() }
    insertSubview(panel, belowSubview: callout)
    emojiPanel = panel
    for view in [plane, strip, microphone, globe] { view.isHidden = true }
    callout.show(nil, label: "")
    accentCallout.isHidden = true
    fillEmojiPanel()
    setNeedsLayout()
    layoutIfNeeded()
  }

  /// The row's suggestions for the text before the cursor and your use, and the grid's
  /// "Frequently used".
  private func fillEmojiPanel() {
    guard let panel = emojiPanel else { return }
    // How many Frequently used holds goes by the rows.
    panel.metrics = engine.layout.metrics
    panel.fill(before: engine.typingContext)
  }

  func closeEmojiPanel() {
    guard let panel = emojiPanel else { return }
    endEmojiSearch(restoringPanel: false)
    panel.tearDown()
    panel.removeFromSuperview()
    emojiPanel = nil
    for view in [plane, strip, microphone] { view.isHidden = false }
    // Closing the panel changes no text: a space held after a dictation stays held.
    engine.refreshAutoCapitalization()
    engine.refreshSuggestions()
    refreshReturnKey()
    refreshStrip()
    setNeedsLayout()
  }

  private func insertEmoji(_ text: String, entry: Int) {
    if routedTarget.isSearching {
      // The keys type into the search; the emoji goes into the field.
      routedTarget.document.insertText(text)
    } else {
      engine.insert(text, literally: true)
    }
    if let library = emojiPanel?.library { emojiUsage.record(library.entries[entry].emoji) }
  }

  /// An emoji picked from the strip: counted like one from the panel.
  func recordEmojiUse(_ emoji: String) {
    guard let library = emojiLibrary, let entry = library.entryByEmoji[emoji] else { return }
    emojiUsage.record(library.entries[entry].emoji)
  }

  /// An entry's emoji with your skin tone for it.
  private func emojiText(_ entry: Int, library: EmojiLibrary) -> String {
    let item = library.entries[entry]
    let tone = item.hasTones ? emojiUsage.tone(for: item.emoji) : 0
    return tone > 0 ? item.tones[tone - 1] : item.emoji
  }

  // MARK: Search

  func beginEmojiSearch() {
    guard let panel = emojiPanel, !routedTarget.isSearching else { return }
    routedTarget.query = ""
    panel.releaseRenderedImages()
    panel.isHidden = true
    let field = EmojiSearchField()
    field.palette = palette
    field.onClose = { [weak self] in self?.endEmojiSearch() }
    addSubview(field)
    emojiSearchField = field
    let results = EmojiRowView()
    results.renderer = panel.glyphs
    results.palette = palette
    results.fontSize = panel.rowFontSize
    results.emptyText = String(localized: "No emoji", bundle: .module)
    results.onPick = { [weak self] in
      self?.onTouch?()
      self?.pickEmojiResult($0)
    }
    addSubview(results)
    emojiResults = results
    plane.isHidden = false
    emojiSearchLift = engine.layout.metrics.stripHeight
    onPreferredHeightChange?()
    engine.configureForField()
    refreshReturnKey()
    refreshEmojiSearch()
    setNeedsLayout()
  }

  private func pickEmojiResult(_ index: Int) {
    guard let panel = emojiPanel, emojiResultEntries.indices.contains(index) else { return }
    feedback.keyDown()
    let entry = emojiResultEntries[index]
    insertEmoji(panel.display(for: entry), entry: entry)
  }

  /// Typing changed the query: the results follow, your suggestions while it's empty.
  func refreshEmojiSearch() {
    guard let panel = emojiPanel, let query = routedTarget.query else { return }
    emojiSearchField?.query = query
    let library = panel.library
    var boost: [Int: Float] = [:]
    for (emoji, score) in emojiUsage.ranked(limit: 32) {
      if let entry = library.entryByEmoji[emoji] { boost[entry] = score }
    }
    emojiResultEntries =
      query.trimmingCharacters(in: .whitespaces).isEmpty
      ? panel.suggestions : EmojiSuggester.search(query, library: library, usage: boost)
    emojiResults?.setItems(
      emojiResultEntries.map { (panel.display(for: $0), library.name(of: $0)) })
  }

  func endEmojiSearch(restoringPanel: Bool = true) {
    guard routedTarget.isSearching else { return }
    routedTarget.query = nil
    plane.cancelAllTouches()
    emojiSearchField?.removeFromSuperview()
    emojiSearchField = nil
    emojiResults?.clearBitmaps()
    emojiResults?.removeFromSuperview()
    emojiResults = nil
    emojiResultEntries = []
    emojiSearchLift = 0
    onPreferredHeightChange?()
    engine.configureForField()
    refreshEmojiKey()
    refreshReturnKey()
    if restoringPanel, let panel = emojiPanel {
      plane.isHidden = true
      panel.isHidden = false
      fillEmojiPanel()
    }
    setNeedsLayout()
    // The field was last read while the search stood in for it.
    if restoringPanel { onTouch?() }
  }

  func layoutEmoji(lift: CGFloat) {
    let layout = engine.layout
    let metrics = layout.metrics
    let inset = layout.horizontalInset
    // The panel keeps its size while the search hides it and until iOS takes the search's room
    // away: another size would send its grid back to the start.
    if let panel = emojiPanel, !routedTarget.isSearching {
      let height = min(bounds.height, preferredHeight)
      panel.frame = CGRect(
        x: 0, y: bounds.height - height, width: bounds.width, height: height)
      panel.metrics = metrics
      panel.horizontalInset = inset
    }
    // Centred on the strip's words' line, as the emoji panel's top row.
    let band = metrics.stripLineBand
    emojiSearchField?.frame = CGRect(
      x: inset, y: lift + band.top, width: bounds.width - 2 * inset, height: band.height)
    emojiResults?.frame = CGRect(
      x: inset + metrics.side, y: 0, width: bounds.width - 2 * (inset + metrics.side), height: lift)
  }

  // MARK: Strip

  /// The strip's suggestions with its emoji: in an empty strip or one of next words, the finished
  /// word's; else the typed word's.
  func withStripEmoji(_ suggestions: [KeyboardSuggestion]) -> [KeyboardSuggestion] {
    guard showsEmojiSuggestions, emojiPanel == nil, engine.target.autocorrectionType != .no,
      !engine.hasSelection
    else { return suggestions }
    guard suggestions.isEmpty || suggestions.first?.kind == .nextWord else {
      return withTypedWordEmoji(suggestions) ?? suggestions
    }
    let emoji = emojiForFinishedWord()
    guard !emoji.isEmpty else { return suggestions }
    // Next words beside the emoji, so every slot fills: one emoji takes the centre.
    let words = Array(suggestions.prefix(max(0, 3 - emoji.count)))
    return emoji.count == 1 && words.count == 2 ? [words[0], emoji[0], words[1]] : emoji + words
  }

  /// Up to three emoji for the word just finished.
  private func emojiForFinishedWord() -> [KeyboardSuggestion] {
    guard let before = engine.typingContext, before.hasSuffix(" "), !before.hasSuffix("  "),
      let library = loadEmojiLibrary()
    else { return [] }
    return EmojiSuggester.forFinishedWord(before, library: library).map {
      let emoji = emojiText($0, library: library)
      return KeyboardSuggestion(displayText: emoji, replacement: emoji, kind: .emoji)
    }
  }

  /// The strip while a word that names an emoji is typed ("smile" offers 😊, as Apple's keyboard
  /// does): its emoji in the next empty slot, else in place of the right slot's runner-up word,
  /// else the centre's; never in place of what you typed, a revert, the word space will put in, or
  /// your own words, and never while space would put in another word. Not for a swiped word. Nil
  /// leaves the strip as it is.
  private func withTypedWordEmoji(_ suggestions: [KeyboardSuggestion]) -> [KeyboardSuggestion]? {
    guard !suggestions.contains(where: { $0.kind == .swiped }),
      let token = AutocorrectEngine.wordAtCursor(in: engine.typingContext),
      token.count >= 2, token.allSatisfy(\.isLetter),
      !(engine.target.documentContextAfterInput?.first.map { $0.isLetter || $0.isNumber } ?? false),
      !suggestions.contains(where: {
        $0.willAutoReplace && $0.replacement.caseInsensitiveCompare(token) != .orderedSame
      }),
      let library = loadEmojiLibrary(),
      let entry = EmojiSuggester.forWord(EmojiText.fold(token), library: library, limit: 1).first
    else { return nil }
    let emoji = emojiText(entry, library: library)
    let chip = KeyboardSuggestion(displayText: emoji, replacement: emoji, kind: .emoji)
    if suggestions.count < 3 { return suggestions + [chip] }
    let autocorrect = engine.autocorrect
    func keeps(_ item: KeyboardSuggestion) -> Bool {
      item.kind == .keepLiteral || item.kind == .revert || item.willAutoReplace
        || autocorrect.isVocabularySpelling(item.replacement)
        || autocorrect.vocabularyCompletion(for: token) == item.replacement
    }
    guard let slot = [2, 1].first(where: { !keeps(suggestions[$0]) }) else { return nil }
    var strip = suggestions
    strip[slot] = chip
    return strip
  }
}
