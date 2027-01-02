import UIKit

/// One slot in the 3-column suggestion strip above the keys.
nonisolated struct KeyboardSuggestion: Equatable, Sendable {
  enum Kind: Equatable, Sendable {
    /// Left slot (`"typed"`): keeps the exact characters, and the word isn't corrected again.
    case keepLiteral
    /// Center slot: best replacement or completion (`autoReplace` highlights when Space will apply
    /// it).
    case primary(autoReplace: Bool)
    /// Right slot: runner-up completion or spelling guess.
    case secondary
    /// A word that can follow the one just finished. Only an explicit pick inserts it.
    case nextWord
    /// An emoji for the word just finished (`EmojiSuggester`), offered after a space,
    /// when the strip has no words to show.
    case emoji
    /// Another reading of the word just swiped (`SwipeTyping`): tapping it
    /// puts it in that word's place.
    case swiped
    /// What you typed before autocorrect changed it, offered once the cursor is back at the
    /// end of the corrected words (delete takes only their space): tapping it puts it back.
    case revert
  }

  let displayText: String
  let replacement: String
  let kind: Kind

  var willAutoReplace: Bool {
    if case .primary(let auto) = kind { return auto }
    return false
  }
}

/// Suggestions and what space puts in place of a typo: your text replacements and names
/// (`UILexicon`), sure contractions and transpositions, what the taps read as (`TypingDecoder`),
/// and the spelling dictionary's guesses priced by the keyboard's own distances.
@MainActor
final class AutocorrectEngine {
  let checker: TextChecking
  private var lexiconShortcuts: [String: String] = [:]
  /// Your `UILexicon` terms, then your own words (`AutocorrectEngine+Vocabulary`).
  private(set) var lexiconTerms: [String] = []
  private var systemLexiconTerms: [String] = []
  private(set) var vocabulary: [String] = []
  /// Lowercased words kept over a correction since the keyboard loaded, never corrected again.
  private(set) var suppressedInSession: Set<String> = []
  private(set) var lastCorrection: AppliedCorrection?
  /// Set when the user manually erases `lastCorrection` via Backspace all the way to its
  /// start; if they immediately retype the exact original words, Space respects them.
  private(set) var dismantledCorrection: AppliedCorrection?
  private var dismantledTypedAny = false
  /// Reads the word's taps with a language model in place of `UITextChecker`'s one-edit
  /// guesses. Nil without a model.
  var decoder: TypingDecoder? {
    didSet { if oldValue?.model !== decoder?.model { userWordsBuilt = nil } }
  }
  /// The word list and word pairs: chooses between words the same letters spell with and
  /// without an apostrophe by the words around them (`contextChoice`). Nil without one.
  var contextModel: TypingDecoderModel?
  /// The letter keys for `decoder`, from the current layout.
  var decoderKeys: TypingDecoder.Keys?
  /// Where each letter of the word being typed was tapped, one point per letter; nil when
  /// the keys don't know (the cursor moved, the text came from elsewhere).
  var decoderTaps: [CGPoint]?
  var beforeInput: String?
  /// The dictionary's guesses `spellingFix` asked for in this pass, kept for the strip's own
  /// list right after it (`rankedGuesses`): one question a keystroke, as before.
  var spellingGuesses: (token: String, guesses: [String])?
  /// Bumped whenever a source of your own words changes, so the decoder's copy is rebuilt.
  private var userWordsRevision = 0
  private var userWordsBuilt: (revision: Int, model: ObjectIdentifier)?
  /// Swipe typing rebuilds its lists when it changes.
  var ownWordsRevision: Int { userWordsRevision }
  /// Words never suggested or corrected to (`OffensiveWords`).
  let offensiveWords: OffensiveWords
  /// The strip's search, run off the main thread, while its results are being read.
  var preparedSuggestions: SuggestionSearch.Result?
  private var decoderCache: (before: String, taps: [CGPoint], decision: TypingDecoder.Decision?)?

  init(checker: TextChecking? = nil) {
    self.checker = checker ?? SystemTextChecker()
    offensiveWords = .bundled
    useBundledWords(TypingDecoderModel.bundled)
  }

  /// Whether `candidate` may be suggested or corrected to: not an offensive word, nor an offensive
  /// two-word expression with `previous`, unless it is your own from `UILexicon` (a Contacts name,
  /// a text replacement), as Apple's keyboard offers those.
  func mayOffer(_ candidate: String, after previous: String? = nil) -> Bool {
    guard offensiveWords.blocks(candidate, after: previous) else { return true }
    return lexiconTerms.contains { $0.caseInsensitiveCompare(candidate) == .orderedSame }
      || lexiconShortcuts.values.contains { $0.caseInsensitiveCompare(candidate) == .orderedSame }
  }

  /// `mayOffer` for a candidate in place of `token`, after the word before it.
  private func mayOffer(_ candidate: String, replacing token: String) -> Bool {
    mayOffer(candidate, after: Self.previousWord(beforeInput ?? "", token: token))
  }

  func loadLexicon(_ lexicon: UILexicon) {
    loadLexiconEntries(lexicon.entries.map { ($0.userInput, $0.documentText) })
  }

  func loadLexiconEntries(_ entries: [(userInput: String, documentText: String)]) {
    var shortcuts: [String: String] = [:]
    var terms: [String] = []
    for (input, output) in entries {
      let trimmedInput = input.trimmingCharacters(in: .whitespacesAndNewlines)
      let trimmedOutput = output.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmedInput.isEmpty, !trimmedOutput.isEmpty else { continue }
      if trimmedInput.lowercased() != trimmedOutput.lowercased() {
        shortcuts[trimmedInput.lowercased()] = trimmedOutput
      } else {
        terms.append(trimmedOutput)
      }
    }
    lexiconShortcuts = shortcuts
    systemLexiconTerms = terms
    lexiconTerms = terms + Self.vocabularyWords(vocabulary)
    userWordsRevision += 1
  }

  /// The person's own words (`AutocorrectEngine+Vocabulary`).
  func setVocabulary(_ terms: [String]) {
    guard terms != vocabulary else { return }
    vocabulary = terms
    lexiconTerms = systemLexiconTerms + Self.vocabularyWords(terms)
    userWordsRevision += 1
    decoderCache = nil
  }

  /// Your text replacement for `token`, cased as Apple's keyboard writes it (iOS
  /// 27.2): a shortcut typed with a leading capital, yours or auto-capitalisation's ("Brb"),
  /// capitalises the replacement's first letter ("Be right back"); one typed in lowercase or
  /// all caps ("BRB") gets the replacement as stored, and stored capitals always stay
  /// ("mip" and "MIP" both give "My iPhone").
  private func shortcut(for token: String) -> String? {
    guard let stored = lexiconShortcuts[token.lowercased()] else { return nil }
    let letters = token.filter(\.isLetter)
    let leadingCapital =
      token.first?.isUppercase == true && (letters.count < 2 || letters != letters.uppercased())
    guard leadingCapital, let first = stored.first, first.isLowercase else { return stored }
    return first.uppercased() + stored.dropFirst()
  }

  /// Your text replacement whose shortcut ends `before`, as Apple's keyboard finds one
  /// (iOS 27.2): a shortcut may hold digits and punctuation ("ad2", "s.o"), and may
  /// follow an opening bracket or a comma ("(myem", "hi,myem"), but never the end of a longer
  /// word ("xmyem"). The longest one wins. `typed` is the shortcut as typed, `replacement`
  /// cased as `shortcut(for:)` writes it. Nothing turns one off: Apple's keyboard applies a
  /// text replacement every time, however often you kept the shortcut.
  func textReplacement(before: String?) -> (typed: String, replacement: String)? {
    guard !lexiconShortcuts.isEmpty, let before, before.last.map({ !$0.isWhitespace }) == true
    else { return nil }
    let chunk = before.suffix(64).reversed().prefix { !$0.isWhitespace }.reversed()
    let joins: (Character) -> Bool = { $0.isLetter || $0.isNumber || $0 == "'" || $0 == "\u{2019}" }
    var start = chunk.startIndex
    while start < chunk.endIndex {
      let atBoundary =
        start == chunk.startIndex || !joins(chunk[chunk.index(before: start)])
        || !joins(chunk[start])
      let typed = String(chunk[start...])
      if atBoundary, let replacement = shortcut(for: typed) {
        return (typed, replacement)
      }
      start = chunk.index(after: start)
    }
    return nil
  }

  func forgetCorrection() {
    lastCorrection = nil
    clearDismantledCorrection()
  }

  func clearDismantledCorrection() {
    dismantledCorrection = nil
    dismantledTypedAny = false
  }

  func recordAppliedCorrection(
    original: String, corrected: String, anchor: String, changes: [AppliedCorrection.Change]
  ) {
    lastCorrection = AppliedCorrection(
      original: original, corrected: corrected, changes: changes, anchor: anchor)
    clearDismantledCorrection()
  }

  /// Records when Backspace erased a just-applied autocorrection back to where it began.
  func noteDeleteAcrossCorrection(beforeDelete: String?, afterDelete: String?) {
    guard let lastCorrection,
      let after = afterDelete,
      lastCorrection.suffixAfterPrefix(in: after)?.isEmpty == true,
      let before = beforeDelete,
      let remaining = lastCorrection.suffixAfterPrefix(in: before),
      !remaining.isEmpty,
      remaining.count <= lastCorrection.corrected.count + 2,
      lastCorrection.corrected.hasPrefix(remaining.prefix(lastCorrection.corrected.count))
    else { return }
    dismantledCorrection = lastCorrection
    dismantledTypedAny = false
  }

  /// Drops `dismantledCorrection` when the host moves the cursor away from its prefix or
  /// clears text typed since the erase (such as after Send), while keeping delayed echoes.
  func hostDidChange(beforeInput: String?) {
    guard let dismantled = dismantledCorrection else { return }
    guard let typed = dismantled.suffixAfterPrefix(in: beforeInput ?? "") else {
      return clearDismantledCorrection()
    }
    if typed.isEmpty, dismantledTypedAny {
      forgetCorrection()
    }
  }

  /// Whether `beforeInput` has retyped `dismantledCorrection.original` in full at its anchor.
  func isDismantledRetype(beforeInput: String?) -> Bool {
    guard let dismantled = dismantledCorrection,
      let typed = dismantled.suffixAfterPrefix(in: beforeInput ?? "")
    else { return false }
    if !typed.isEmpty { dismantledTypedAny = true }
    return typed.caseInsensitiveCompare(dismantled.original) == .orderedSame
  }

  /// Consumes `dismantledCorrection` once `beforeInput` finishes retyping its original text
  /// at the same anchor, suppressing the unwanted correction and returning its undone changes.
  @discardableResult
  func consumeDismantledRetype(beforeInput: String?) -> [AppliedCorrection.Change]? {
    guard let dismantled = dismantledCorrection else { return nil }
    guard let typed = dismantled.suffixAfterPrefix(in: beforeInput ?? ""), !typed.isEmpty else {
      clearDismantledCorrection()
      return nil
    }
    dismantledTypedAny = true
    if typed.caseInsensitiveCompare(dismantled.original) == .orderedSame {
      clearDismantledCorrection()
      lastCorrection = nil
      for change in dismantled.changes {
        suppressAndKeep(change.from)
      }
      return dismantled.changes
    }
    if dismantled.original.count > typed.count,
      dismantled.original.lowercased().hasPrefix(typed.lowercased() + " ")
    {
      return nil
    }
    clearDismantledCorrection()
    return nil
  }

  /// The latest autocorrection when the cursor is right after it (`AppliedCorrection.isAtEnd`).
  func revertibleCorrection(before: String?) -> AppliedCorrection? {
    guard let lastCorrection, lastCorrection.isAtEnd(of: before) else { return nil }
    return lastCorrection
  }

  /// Leaves `word` as typed until the keyboard is loaded again.
  func suppressAndKeep(_ word: String) {
    suppressedInSession.insert(word.lowercased())
  }

  // MARK: - Predictions between words

  /// The empty field, or after a sentence's end and a space, or a new line.
  static func isSentenceStart(_ beforeInput: String?) -> Bool {
    guard let beforeInput else { return true }
    guard let last = beforeInput.last else { return true }
    if last.isNewline { return true }
    guard last == " " else { return false }
    var trimmed = Substring(beforeInput)
    while trimmed.last == " " { trimmed = trimmed.dropLast() }
    guard let written = trimmed.last else { return true }
    return written.isNewline || written == "." || written == "!" || written == "?"
  }

  /// Common sentence starters, capitalised only if always.
  static let sentenceStarters = ["I", "the", "I'm"]
  /// Common first words of a clause, after a comma.
  static let clauseStarters = ["I", "but", "and"]
  /// The commonest words, for next-word slots the model can't fill.
  static let commonWords = ["the", "to", "and", "a", "I", "of"]

  /// Marks after which a sentence goes on.
  static let midSentenceMarks: Set<Character> = [
    ",", ";", ":", ")", "\"", "'", "\u{201D}", "\u{2019}", "\u{2014}",
  ]

  /// Up to three distinct, allowed words as tap-only predictions, capitalized when shift
  /// would be on.
  private func predictions(_ words: [String], previous: String?, capitalized: Bool)
    -> [KeyboardSuggestion]
  {
    var out: [KeyboardSuggestion] = []
    for word in words where out.count < 3 {
      guard previous.map({ word.lowercased() != $0 }) ?? true, mayOffer(word, after: previous)
      else { continue }
      let text = capitalized ? word.prefix(1).uppercased() + word.dropFirst() : word
      guard !out.contains(where: { $0.replacement.caseInsensitiveCompare(text) == .orderedSame })
      else { continue }
      out.append(KeyboardSuggestion(displayText: text, replacement: text, kind: .nextWord))
    }
    return out
  }

  // MARK: - Suggestions & Replace-on-Space

  /// `capitalizesNext`: shift would turn itself on for the next letter (the start of a
  /// sentence, or every word in a Words field), so predictions start with a capital.
  func suggestions(
    beforeInput: String?,
    field: KeyboardFieldKind,
    autocorrectionType: UITextAutocorrectionType?,
    predictionModel: TypingDecoderModel? = nil,
    capitalizesNext: Bool = false
  ) -> [KeyboardSuggestion] {
    spellingGuesses = nil
    guard field.takesWords, autocorrectionType != .no else { return [] }
    // Your text replacement shows as Apple's keyboard shows it ("myem": "myem", then the
    // address Space puts in), whatever the word's history.
    let replaced = textReplacement(before: beforeInput)
    let replacementOnly = replaced.map { typed, replacement in
      [
        KeyboardSuggestion(displayText: "“\(typed)”", replacement: typed, kind: .keepLiteral),
        KeyboardSuggestion(
          displayText: replacement, replacement: replacement, kind: .primary(autoReplace: true)),
      ]
    }
    // An empty field, or a new sentence (". ", "! ", "? ", a new line): three common
    // first words, as Apple's keyboard offers.
    if Self.isSentenceStart(beforeInput) {
      return predictions(Self.sentenceStarters, previous: nil, capitalized: capitalizesNext)
    }
    if let beforeInput, beforeInput.last == " " {
      let before = beforeInput.dropLast()
      // After a comma or other mid-sentence mark and a space: words that start a clause, as
      // Apple's bar offers there (not after a handle, a path, a number or a second space).
      if let mark = before.last, Self.midSentenceMarks.contains(mark) {
        return predictions(Self.clauseStarters, previous: nil, capitalized: capitalizesNext)
      }
      guard let finished = Self.currentToken(in: String(before)) else { return [] }
      let previous = finished.lowercased()
      let words =
        predictionModel?.nextWords(after: previous, allowing: { mayOffer($0, after: previous) })
        ?? []
      // Fewer than three from the model: the commonest words fill the rest, so no slot
      // stays empty.
      return predictions(words + Self.commonWords, previous: previous, capitalized: capitalizesNext)
    }
    guard let token = Self.wordAtCursor(in: beforeInput) else { return replacementOnly ?? [] }
    // A shortcut with digits or punctuation ("ad2", "s.o"): only it.
    if let replaced, replaced.typed.count != token.count { return replacementOnly ?? [] }
    self.beforeInput = beforeInput

    let lower = token.lowercased()
    // Chat shorthand ("brb") and an autocorrection you just erased and retyped stay as typed.
    let allowAuto =
      !suppressedInSession.contains(lower)
      && !Self.shorthandAllowlist.contains(lower)
      && !isDismantledRetype(beforeInput: beforeInput)

    let autoFix =
      replaced?.replacement
      ?? autoCorrection(for: token, before: beforeInput, allowAuto: allowAuto)?.replacement
    var pool: [String] = autoFix.map { [$0] } ?? []
    pool += candidates(for: token, autoFix: autoFix, limit: 2 - pool.count, model: predictionModel)

    let literal = KeyboardSuggestion(
      displayText: "“\(token)”", replacement: token, kind: .keepLiteral)
    // Nothing better than what you typed: the strip shows it once, not again in the centre.
    guard let first = pool.first else { return [literal] }
    let primary = KeyboardSuggestion(
      displayText: first,
      replacement: first,
      kind: .primary(autoReplace: autoFix != nil)
    )
    let secondary: KeyboardSuggestion? =
      if pool.count >= 2 {
        KeyboardSuggestion(displayText: pool[1], replacement: pool[1], kind: .secondary)
      } else {
        nil
      }
    return [literal, primary] + (secondary.map { [$0] } ?? [])
  }

  /// The most a completion may cost (-ln P after the word before) to take a half typed word's
  /// place from a spelling guess; it keeps out rare words ("untill" -> "untilled"). 12 and 14
  /// measured nearly the same.
  static let halfTypedCompletionCost = 13.0

  /// The strip's candidates for `token` after `autoFix` (already in the strip), at most
  /// `limit`: a contraction space won't apply, your own word, a half typed word's likeliest
  /// completion, other readings of your taps, spelling guesses for a word the dictionary doesn't
  /// know, then more completions.
  private func candidates(
    for token: String, autoFix: String?, limit: Int, model: TypingDecoderModel?
  ) -> [String] {
    let lower = token.lowercased()
    var pool: [String] = autoFix.map { [$0] } ?? []
    let start = pool.count
    let end = start + max(0, limit)
    func has(_ item: String) -> Bool {
      pool.contains { $0.caseInsensitiveCompare(item) == .orderedSame }
    }

    if autoFix == nil, let suggested = Self.suggestOnlyContractions[lower] {
      pool.append(Self.matchCase(of: token, onto: suggested))
    }
    if autoFix == nil, let possessive = suggestedCustomNamePossessive(for: token), !has(possessive)
    {
      pool.append(possessive)
    }
    // Your own word that starts with what you typed, before the dictionary's.
    if pool.count < end, let term = vocabularyCompletion(for: token), !has(term) {
      pool.append(term)
    }

    // A half typed word keeps a place for its likeliest completion in this phrase, without
    // changing what space does to the literal: any word of up to three letters, and from the
    // fourth on one the dictionary doesn't know, which spelling guesses would else crowd out.
    let halfTyped = token.count > 3 && autoFix?.lowercased() != lower && !knowsAsTyped(token)
    var predictions: [String] = []
    if pool.count < end, token.count <= 6 || halfTyped, let model {
      let previous = Self.previousWord(beforeInput ?? "", token: token)
      let words =
        preparedSuggestions?.completions
        ?? model.completions(
          of: lower, after: previous, allowing: { mayOffer($0, after: previous) })
      predictions = words.map { Self.matchCase(of: token, onto: stripSpelling(of: $0)) }
      if token.count <= 3 {
        if autoFix == nil, let first = predictions.first(where: { !has($0) }) { pool.append(first) }
      } else if halfTyped, let word = words.first, let first = predictions.first, !has(first),
        let cost = model.cost(of: word, after: previous), cost <= Self.halfTypedCompletionCost
      {
        pool.append(first)
      }
      // Past six letters the model's completion only takes that place: the checker's fill the
      // rest.
      if token.count > 6 { predictions = [] }
    }

    // Other readings of your taps.
    if let decision = decoderDecision(for: token) {
      for reading in decision.readings
      where pool.count < end && mayOffer(reading.text, replacing: token) {
        let text = cased(stripSpelling(of: reading.text), typed: token)
        if !has(text) {
          pool.append(text)
        }
      }
    }

    // Spelling guesses for a word the dictionary doesn't know.
    if pool.count < end && token.count >= 2 {
      if !knowsAsTyped(token) {
        for guess in rankedGuesses(for: token) {
          let fixed = cased(guess, typed: token)
          if fixed.caseInsensitiveCompare(token) != .orderedSame, mayOffer(guess, replacing: token),
            !has(fixed)
          {
            pool.append(fixed)
          }
          if pool.count >= end { break }
        }
      }
    }

    // Spatial near-misses for unknown words (never auto-replaced on space, strip-only).
    if pool.count < end, let decision = decoderDecision(for: token) {
      for reading in decision.nearMisses
      where pool.count < end && mayOffer(reading.text, replacing: token) {
        let text = cased(stripSpelling(of: reading.text), typed: token)
        if !has(text) {
          pool.append(text)
        }
      }
    }

    // Completions of what you're typing, the likeliest first.
    for item in predictions where pool.count < end && !has(item) { pool.append(item) }
    if pool.count < end {
      for item in rankedCompletions(for: token) where item != token && !has(item) {
        pool.append(item)
        if pool.count >= end { break }
      }
    }
    return Array(pool.dropFirst(start).prefix(max(0, limit)))
  }

  /// Words that start with `token`, the likeliest first, cased like `token`.
  ///
  /// `UITextChecker` already lists completions most probable first (its documented order,
  /// and on iOS 27 plainly by frequency: "b" gives but, be, because), so that order is
  /// kept. Your own words from `UILexicon` (Contacts names, text replacements) come
  /// after the dictionary's, and a capitalised name comes last of all unless you typed a
  /// capital, so "th" offers "the" and "they", not a contact called Thompson.
  private func rankedCompletions(for token: String) -> [String] {
    let lower = token.lowercased()
    let typedCapital = token.first?.isUppercase == true
    let isName: (String) -> Bool = { $0.first?.isUppercase == true }
    var seen: Set<String> = [lower]
    var common: [String] = []
    var yours: [String] = []
    var names: [String] = []
    for rawItem in checker.completions(for: lower) {
      let item = SmartPunctuation.plain(rawItem)
      guard item.count > token.count, item.count <= token.count + 8,
        mayOffer(item, replacing: token), seen.insert(item.lowercased()).inserted
      else { continue }
      if isName(item) && !typedCapital { names.append(item) } else { common.append(item) }
    }
    if lower.contains("'") {
      for contraction in Self.englishContractions
      where contraction.count > token.count && contraction.lowercased().hasPrefix(lower)
        && mayOffer(contraction, replacing: token) && seen.insert(contraction.lowercased()).inserted
      {
        common.append(contraction)
      }
    }
    for term in lexiconTerms
    where term.count > token.count && term.lowercased().hasPrefix(lower)
      && seen.insert(term.lowercased()).inserted
    {
      if isName(term) && !typedCapital { names.append(term) } else { yours.append(term) }
    }
    return (common + yours + names).map { cased($0, typed: token) }
  }

  /// Non-mutating automatic replacement lookup shared by `suggestions(...)` and
  /// `replacementOnSpace(...)` (keeping `consumeDismantledRetype` strictly in the commit path).
  private func autoCorrection(
    for token: String, before beforeInput: String?, allowAuto: Bool
  ) -> (original: String, replacement: String)? {
    guard allowAuto else { return nil }
    if let pronoun = pronounCapital(before: beforeInput) {
      return (pronoun.typed, pronoun.replacement)
    }
    return cautiousReplacement(for: token).map { (token, $0) }
  }

  /// Returns `(tokenToDelete, replacement)` only when cautious autocorrect is confident, or
  /// for a text replacement.
  func replacementOnSpace(
    beforeInput: String?,
    field: KeyboardFieldKind,
    autocorrectionType: UITextAutocorrectionType?
  ) -> (original: String, replacement: String)? {
    guard field.takesWords, autocorrectionType != .no else { return nil }
    // Your own text replacement comes first, as on Apple's keyboard: before the chat
    // shorthand left alone ("brb"), and however often you kept the shortcut.
    if let replaced = textReplacement(before: beforeInput) {
      return (replaced.typed, replaced.replacement)
    }
    guard let token = Self.wordAtCursor(in: beforeInput) else { return nil }
    self.beforeInput = beforeInput
    if consumeDismantledRetype(beforeInput: beforeInput) != nil {
      return nil
    }
    let lower = token.lowercased()
    let allowAuto =
      !suppressedInSession.contains(lower) && !Self.shorthandAllowlist.contains(lower)
    return autoCorrection(for: token, before: beforeInput, allowAuto: allowAuto)
  }

  /// What space puts in place of `token`, if anything.
  func cautiousReplacement(for token: String) -> String? {
    if let shortcut = shortcut(for: token) { return shortcut }
    if let term = vocabularyTerm(for: token) { return Self.vocabularySpelling(of: token, as: term) }
    return ownReplacement(for: token)
  }

  /// Whether `token` is a word as typed: the dictionary's, one of your own (`UILexicon`, your
  /// words) or chat shorthand. A name it knows only capitalised doesn't count ("paris"), and
  /// a two-letter title-case token ("Js", "Jt") needs evidence beyond `UITextChecker`'s
  /// title-case answer (`hasTwoLetterNameEvidence`).
  func knowsAsTyped(_ token: String) -> Bool {
    let lower = token.lowercased()
    if Self.shorthandAllowlist.contains(lower)
      || lexiconTerms.contains(where: { $0.lowercased() == lower })
    {
      return true
    }
    guard checker.isWordValid(token) else { return false }
    if isTitleCaseTwoLetter(token), !checker.isWordValid(lower), !hasTwoLetterNameEvidence(lower) {
      return false
    }
    return true
  }

  /// The cost (-ln P) of about the 2,000 commonest words: "please" 9.25, "capable" 9.9.
  static let commonWordCost = 10.0

  /// `cautiousReplacement` for a word that is neither a shortcut nor one of yours.
  func ownReplacement(for token: String) -> String? {
    let lower = token.lowercased()
    // A word that may not be offered, typed in full, is a word you meant: never corrected
    // into another.
    if offensiveWords.blocks(lower, after: Self.previousWord(beforeInput ?? "", token: token)) {
      return nil
    }
    // Leave ALL-CAPS acronyms (`API`, `PR`, `NYC`) alone unless matched in `UILexicon` above,
    // except unambiguous all-caps contractions/typos of 3+ letters (`DONT` -> `DON'T`, `TEH` ->
    // `THE`).
    let isAllCaps = token.count >= 2 && token == token.uppercased() && token != token.lowercased()
    // Leave camelCase / PascalCase identifiers (`KeyPath`, `iOS`) alone.
    let hasInternalCaps = token.dropFirst().contains(where: \.isUppercase) && !isAllCaps
    if hasInternalCaps { return properNameSplit(token, before: beforeInput ?? token) }

    // A word the same letters spell with an apostrophe ("id", "I'd"), chosen by the word
    // before when it says so clearly ("yes id" -> "yes I'd", "the id" stays). The next
    // word may still revise it (`revision(of:before:next:)`).
    if !isAllCaps, !token.contains("'"),
      let choice = contextChoice(
        for: token, previous: Self.previousWord(beforeInput ?? "", token: token), next: nil,
        startsSentence: Self.startsSentence(before: beforeInput ?? "", token: token)
      ), mayOffer(choice, replacing: token)
    {
      return choice
    }

    // Deterministic contractions and common QWERTY transpositions.
    if let fixed = Self.unambiguousFixes[lower] {
      if isAllCaps && (token.count < 3 || Self.allCapsProtectedKeys.contains(lower)) { return nil }
      if Self.lowercaseOnlyFixes.contains(lower) && token != lower { return nil }
      return Self.matchCase(of: token, onto: fixed)
    }

    if isAllCaps { return nil }

    if let possessive = properNamePossessive(token) { return possessive }
    // Lowercase plural of a capitalized custom word/contact ("saurabhs") stays literal on
    // Space rather than collapsing into the singular name ("Saurabh"); `"Saurabh's"` is
    // offered tap-only in the candidate strip.
    if suggestedCustomNamePossessive(for: token) != nil { return nil }
    // With no spatial evidence of a slip, an unknown title-case name is intentional.
    // Deterministic spelling fixes and explicit Shift/possessive evidence above still work.
    if token.first?.isUppercase == true, !knowsAsTyped(token),
      let keys = decoderKeys,
      let taps = decoderTaps, TypingDecoder.areCentered(taps, on: token, keys: keys)
    {
      return capitalised(token)
    }

    // With a model for the taps, they decide alone: your taps, the word before, and a margin.
    if let decision = decoderDecision(for: token) {
      if let replacement = decision.replacement, mayOffer(replacement, replacing: token) {
        // A precise initial letter may be an identifier's prefix, not an accidental
        // insertion. Preserve it rather than deleting it to make a familiar word.
        if replacement == String(token.dropFirst()), !knowsAsTyped(token),
          let keys = decoderKeys, let taps = decoderTaps,
          TypingDecoder.areCentered(taps, on: token, keys: keys)
        {
          return nil
        }
        var cased = self.cased(replacement, typed: token)
        // A missed space after "i" ("iwant") gives "I want", as "i" alone does.
        if cased.contains(" ") {
          cased = cased.split(separator: " ").map { $0 == "i" ? "I" : String($0) }.joined(
            separator: " ")
        }
        // The model is lowercase throughout: a corrected word the dictionary knows only
        // capitalised ("mray" -> "Mary") or the model spells its own way ("chatgtp" ->
        // "ChatGPT") takes that. One word only: a split reading keeps its second word
        // as read.
        if !cased.contains(" ") { cased = capitalised(cased) ?? cased }
        return cased
      }
      // The taps name no word: a misspelling typed as it was meant is the dictionary's to
      // name (`spellingFix`: "independant" -> "independent").
      if let spelled = spellingFix(for: token) { return spelled }
      // A word the model knows lowercase that the dictionary knows only capitalised (a
      // name, day or place), typed in lowercase, is capitalised ("mary" -> "Mary").
      return capitalised(token)
    }

    // A two-letter non-word one neighbouring key from a very common two-letter word
    // ("tk" -> "to"); `UITextChecker` guesses skip two letters.
    if token.count == 2, !token.contains("'"), let fix = commonTwoLetterFix(for: lower),
      !checker.isWordValid(token)
    {
      return Self.matchCase(of: token, onto: fix)
    }

    // Single-edit `UITextChecker` typo on words of 3+ characters, never rewriting valid words.
    guard token.count >= 3, !token.hasSuffix("'") else { return nil }
    guard !checker.isWordValid(token),
      !checker.isWordValid(token.replacingOccurrences(of: "'", with: SmartPunctuation.apostrophe))
    else { return nil }

    var bestGuess: String?
    var bestScore = Double.greatestFiniteMagnitude
    let strippedLower = lower.replacingOccurrences(of: "'", with: "")
    let guesses = checker.guesses(for: token)
    for (rank, checkerGuess) in guesses.prefix(8).enumerated() {
      guard let rawGuess = usableGuess(checkerGuess, typed: token, among: guesses),
        !token.contains("'") || rawGuess.contains("'"),
        mayOffer(rawGuess, replacing: token)
      else { continue }
      let normalizedGuess = rawGuess.replacingOccurrences(of: "'", with: "").lowercased()
      guard let editCost = Self.singleEditKeyboardCost(from: strippedLower, to: normalizedGuess)
      else { continue }
      let editScore = editCost + Double(rank) * 0.08
      guard editScore <= 1.35 else { continue }
      let lmTieBreak =
        (contextModel ?? decoder?.model).map { model in
          let splitParts = normalizedGuess.split(separator: " ").map(String.init)
          if splitParts.count == 2 {
            let phraseCost =
              model.hasPair(splitParts[0], splitParts[1])
              ? min(
                16.0,
                model.calibratedPairCost(
                  of: splitParts[1], after: splitParts[0], unknownCost: 16.0))
              : 24.0
            return phraseCost * 0.03
          }
          return (model.index(of: normalizedGuess).map { min(16.0, model.unigramCost($0)) } ?? 16.0)
            * 0.03
        } ?? 0
      let totalScore = editScore + lmTieBreak
      if totalScore < bestScore {
        bestScore = totalScore
        bestGuess = rawGuess
      }
    }
    guard let bestGuess else { return nil }
    return cased(bestGuess, typed: token)
  }

  /// `candidate` cased as `token` was typed (`matchCase`), less a capital it only has
  /// from its source (`withoutStrayCapital`).
  func cased(_ candidate: String, typed token: String) -> String {
    withoutStrayCapital(Self.matchCase(of: token, onto: candidate), typed: token)
  }

  /// The commonest two-letter words, commonest first.
  static let commonTwoLetterWords = [
    "to", "of", "in", "it", "is", "be", "as", "at", "so", "we", "he", "by", "or", "on", "do", "if",
    "me", "my",
    "up", "an", "go", "no", "us", "am",
  ]

  /// The very common two-letter word one neighbouring key or one swap away from `lower`, if any.
  private func commonTwoLetterFix(for lower: String) -> String? {
    var best: (word: String, cost: Double)?
    for word in Self.commonTwoLetterWords {
      guard let cost = Self.singleEditKeyboardCost(from: lower, to: word), cost > 0, cost <= 0.65
      else { continue }
      if best == nil || cost < best!.cost { best = (word, cost) }
    }
    return best?.word
  }

  /// What the taps make of `token`, or nil when it doesn't apply: no model, an apostrophe or
  /// one letter typed, a letter the model lacks, or taps that don't match the word.
  func decoderDecision(for token: String) -> TypingDecoder.Decision? {
    if let preparedSuggestions { return preparedSuggestions.decision }
    syncUserWords()
    guard decoder != nil, decoderKeys != nil, let taps = decoderTaps,
      token.count >= 2, taps.count == token.count, !token.contains("'")
    else { return nil }
    let before = beforeInput ?? ""
    if let cache = decoderCache, cache.before == before, cache.taps == taps {
      return cache.decision
    }
    let decision = suggestionSearch(token: token, before: before, predictionModel: nil).decision
    decoderCache = (before, taps, decision)
    return decision
  }

  /// Maximum normalised distance from each key's geometric centre for an unknown two-letter
  /// token's taps to count as precise deliberate hits (keeps the real-word 7-nat wall without
  /// adding a stray title-case capital). Measured on 50 two-letter abbreviations.
  static let preciseTwoLetterMaxPitch = 0.25

  /// Captures the dictionaries and your own words before crossing to the worker, which only
  /// reads value snapshots and immutable mapped models.
  func suggestionSearch(token: String, before: String?, predictionModel: TypingDecoderModel?)
    -> SuggestionSearch
  {
    syncUserWords()
    let known = knowsAsTyped(token) || properNoun(for: token) != nil
    let taps = decoderTaps ?? []
    let preciseUnknownTwoLetter =
      !known && token.count == 2
      && decoderKeys.map {
        TypingDecoder.arePrecise(taps, on: token, keys: $0, maxPitch: Self.preciseTwoLetterMaxPitch)
      } == true
    var search = SuggestionSearch(
      decoder: decoder, keys: decoderKeys, taps: taps,
      token: token, previous: Self.previousWord(before ?? "", token: token),
      valid: known || preciseUnknownTwoLetter,
      vocabularySpellings: Set(Self.vocabularyWords(vocabulary)),
      model: predictionModel, offensive: offensiveWords,
      ownTerms: lexiconTerms + Array(lexiconShortcuts.values)
    )
    if preciseUnknownTwoLetter, let validMargin = search.decoder?.parameters.validMargin {
      search.decoder?.parameters.validMargin = max(validMargin, 8.0)
    }
    if token.first?.isLowercase == true {
      search.decoder?.properNouns = SortedWordList.names
    }
    return search
  }

  /// `token` capitalised when it is all lowercase and the dictionary knows it only that way (a
  /// name, day or place: "mary" -> "Mary", "monday" -> "Monday"), else nil. Two-letter tokens need
  /// evidence beyond `UITextChecker`'s title-case answer (`hasTwoLetterNameEvidence`), because
  /// UIKit accepts arbitrary capitalised two-letter pairs ("Js", "Jt", "Jn").
  func properNoun(for token: String) -> String? {
    guard token.count >= 2, token == token.lowercased(), let first = token.first else { return nil }
    let capitalised = first.uppercased() + token.dropFirst()
    guard checker.isWordValid(capitalised), !checker.isWordValid(token) else { return nil }
    if token.count == 2, !hasTwoLetterNameEvidence(token) { return nil }
    return capitalised
  }

  private func isTitleCaseTwoLetter(_ token: String) -> Bool {
    guard token.count == 2, let first = token.first, let second = token.last else { return false }
    return first.isUppercase && second.isLowercase
  }

  /// Evidence that a two-letter lowercase token is a real word or name beyond
  /// `UITextChecker`'s title-case validity check: the typing model, the list of names, or your
  /// own terms.
  func hasTwoLetterNameEvidence(_ lower: String) -> Bool {
    if let model = contextModel ?? decoder?.model,
      model.index(of: lower) != nil || modelSpelling(of: lower) != nil
    {
      return true
    }
    if SortedWordList.names?.contains(lower) == true { return true }
    return vocabularyTerm(for: lower) != nil
      || lexiconTerms.contains { $0.lowercased() == lower }
      || lexiconShortcuts.keys.contains { $0.lowercased() == lower }
      || lexiconShortcuts.values.contains { $0.lowercased() == lower }
  }

  /// A lowercase word that is always written with capitals: the model's spelling or a name.
  private func capitalised(_ word: String) -> String? {
    modelSpelling(of: word) ?? properNoun(for: word)
  }

  /// One word in place of `first`, a space tapped near the letter row's edge (`space`) and
  /// the word being finished (`decoderTaps`), when the taps read the space as a
  /// letter ("deli ate" -> "delicate"); nil to keep both. `before` is the text up to the
  /// end of `first`. `first` and `firstTaps` are as you typed them.
  func merge(
    first: String, firstTaps: [CGPoint], space: CGPoint, second: String, previous: String?
  ) -> String? {
    guard let decoder, let keys = decoderKeys, let taps = decoderTaps, !first.contains("'"),
      !second.contains("'")
    else { return nil }
    for word in [first, second] {
      let lower = word.lowercased()
      if suppressedInSession.contains(lower) || Self.shorthandAllowlist.contains(lower)
        || lexiconTerms.contains(where: { $0.lowercased() == lower })
        || vocabularyTerm(for: word) != nil
      {
        return nil
      }
    }
    guard
      let merged = decoder.merge(
        first: first, firstTaps: firstTaps, space: space, second: second, secondTaps: taps,
        previous: previous, firstIsValid: knowsAsTyped(first), secondIsValid: knowsAsTyped(second),
        keys: keys
      ), mayOffer(merged, after: previous)
    else { return nil }
    return Self.matchCase(of: first, onto: merged)
  }

  /// Your own words for Swipe typing: Contacts names and other `UILexicon` terms, your words,
  /// and one-word text replacements.
  var ownWords: [String] {
    lexiconTerms + lexiconShortcuts.values.filter { !$0.contains(" ") }
  }

  /// The contractions autocorrect puts in or offers ("I'm", "don't", "we'll"), which
  /// Swipe typing reads as common words.
  static let englishContractions: [String] = Set(
    unambiguousFixes.values.filter { $0.contains("'") } + suggestOnlyContractions.values
  ).sorted()

  /// Gives the decoder your own words and the ones never to offer. Rebuilt only when one of
  /// them, or the model, changed.
  func syncUserWords() {
    guard let model = decoder?.model else { return }
    let id = ObjectIdentifier(model)
    if let built = userWordsBuilt, built.revision == userWordsRevision, built.model == id { return }
    decoder?.userWords = TypingDecoder.UserWords(
      lexiconTerms + Array(lexiconShortcuts.values), model: model)
    decoder?.neverSuggest = TypingDecoder.NeverSuggest(offensiveWords.entries, model: model)
    userWordsBuilt = (userWordsRevision, id)
    decoderCache = nil
  }

  /// A `UITextChecker` guess as autocorrect and the strip may use it, or nil. A guess adds
  /// no character you didn't type but letters and a contraction's apostrophe (never "t.b."
  /// for "tb"). One that splits what you typed into two words ("up-to" or "up to" for
  /// "upto") is used only as two words with a space, never hyphenated, and only when its
  /// letters are exactly yours (a missed space), both parts are words, and the checker
  /// offers the spaced form itself.
  func usableGuess(_ guess: String, typed token: String, among guesses: [String]) -> String? {
    let plainGuess = SmartPunctuation.plain(guess)
    let isSeparator: (Character) -> Bool = { $0 == " " || $0 == "-" }
    guard plainGuess.contains(where: isSeparator) else {
      let typed = Set(token)
      let addsOnlyLetters = plainGuess.allSatisfy { $0.isLetter || $0 == "'" || typed.contains($0) }
      return addsOnlyLetters ? plainGuess : nil
    }
    let parts = guess.split(separator: " ", omittingEmptySubsequences: false)
      .flatMap { $0.split(separator: "-", omittingEmptySubsequences: false) }
      .map(String.init)
    guard parts.count == 2,
      parts.joined().lowercased() == token.lowercased(),
      parts.allSatisfy({ isSplitWord($0) })
    else { return nil }
    let spaced = parts.joined(separator: " ")
    guard guesses.contains(where: { $0.caseInsensitiveCompare(spaced) == .orderedSame }) else {
      return nil
    }
    return spaced
  }

  /// One half of a split guess: a word of two or more letters the dictionary knows, or
  /// "a" and "I" (`UITextChecker` accepts every single letter as a word).
  private func isSplitWord(_ part: String) -> Bool {
    guard !part.isEmpty, part.allSatisfy(\.isLetter) else { return false }
    if part.count == 1 {
      return part.lowercased() == "a" || part.lowercased() == "i"
    }
    return checker.isWordValid(part)
  }

  private func rankedGuesses(for token: String) -> [String] {
    let lower = token.lowercased()
    let strippedLower = lower.replacingOccurrences(of: "'", with: "")
    let requiresApostrophe = token.contains("'")
    let guesses =
      spellingGuesses.flatMap { $0.token == token ? $0.guesses : nil }
      ?? checker.guesses(for: token)
    return
      guesses
      .compactMap { usableGuess($0, typed: token, among: guesses) }
      .filter { !requiresApostrophe || $0.contains("'") }
      .prefix(8)
      .enumerated()
      .sorted { a, b in
        let costA =
          Self.singleEditKeyboardCost(
            from: strippedLower,
            to: a.element.replacingOccurrences(of: "'", with: "").lowercased()
          ) ?? (2.0 + Double(abs(a.element.count - token.count)) * 0.3)
        let costB =
          Self.singleEditKeyboardCost(
            from: strippedLower,
            to: b.element.replacingOccurrences(of: "'", with: "").lowercased()
          ) ?? (2.0 + Double(abs(b.element.count - token.count)) * 0.3)
        return (costA + Double(a.offset) * 0.08) < (costB + Double(b.offset) * 0.08)
      }
      .map(\.element)
  }
}
