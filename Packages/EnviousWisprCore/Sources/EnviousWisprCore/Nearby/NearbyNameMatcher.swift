import Foundation

/// Matches visible single-word and multi-word names around the cursor against dictated text,
/// combining `WordCorrector` scoring and phonetic name similarity while preserving ordinary words,
/// contractions, digits, distinct real first names, user diacritics, and user-saved words
/// (`macos-5772-saved-name-screen-write`).
///
/// Pure and ephemeral: uses `OrdinaryEnglishWords` (memory-mapped) and invocation-local
/// `WordCorrector.LevenshteinScratch` with zero retained heap caches and zero persistence.
package struct NearbyNameMatcher: Sendable {
  private let names: [String]
  private let ordinaryWords: OrdinaryEnglishWords?

  package init(names: [String], ordinaryWords: OrdinaryEnglishWords? = OrdinaryEnglishWords.shared)
  {
    self.names = names
    self.ordinaryWords = ordinaryWords
  }

  package func applying(to text: String, savedWords: [String] = []) -> String {
    let found = edits(in: text, savedWords: savedWords)
    guard !found.isEmpty else { return text }
    var out = text
    for edit in found.reversed() {
      out.replaceSubrange(edit.range, with: edit.replacement)
    }
    return out
  }

  package func edits(
    in text: String, savedWords: [String] = []
  ) -> [(range: Range<String.Index>, replacement: String)] {
    let eligible = names.filter { !NearbySavedWords.conflictsWithSaved($0, savedWords: savedWords) }
    guard !eligible.isEmpty else { return [] }

    let tokens = Self.tokenize(text, ordinaryWords: ordinaryWords)
    guard !tokens.isEmpty else { return [] }

    let candidates = eligible.map(Candidate.init)
    let multiWord = candidates.filter(\.isMultiWord)
    let singleWord = candidates.filter { !$0.isMultiWord }
    let exactSingleNames = Set(singleWord.map(\.shown))
    let compoundSingle = singleWord.filter { $0.subParts.count >= 2 || $0.hasInternalCapital }

    var scratch = WordCorrector.LevenshteinScratch()
    var savedMatcher = NearbySavedWords.Matcher(
      savedWords: savedWords, tokens: tokens, scratch: &scratch)
    var taken = Array(repeating: false, count: tokens.count)
    var found: [(range: Range<String.Index>, replacement: String)] = []

    // Pass 1: Multi-word spans (longest token span first: 3, then 2), then joined-stem matches.
    if !multiWord.isEmpty {
      for spanLength in [3, 2] where spanLength <= tokens.count {
        for start in 0...(tokens.count - spanLength) {
          let sliceIndices = start..<(start + spanLength)
          guard !sliceIndices.contains(where: { taken[$0] }) else { continue }
          guard Self.isContiguousSpan(tokens, start: start, count: spanLength) else { continue }
          let slice = tokens[sliceIndices]
          guard
            let resolution = bestMultiWordMatch(
              slice, among: multiWord, savedMatcher: &savedMatcher, sliceIndices: sliceIndices,
              scratch: &scratch)
          else { continue }
          for idx in sliceIndices { taken[idx] = true }
          if case .replace(let match) = resolution {
            let replacement = match.shown + tokens[start + spanLength - 1].possessiveSuffix
            let lower = tokens[start].coreRange.lowerBound
            let upper = tokens[start + spanLength - 1].coreRange.upperBound
            let range = lower..<upper
            if String(text[range]) != replacement {
              found.append((range, replacement))
            }
          }
        }
      }

      // Single spoken token matching a joined multi-word name (e.g. "ananyarao" -> "Ananya Rao").
      for index in tokens.indices where !taken[index] {
        let token = tokens[index]
        guard token.folded.count >= 6, !isKnownWord(token.stem),
          !exactSingleNames.contains(token.stem)
        else { continue }
        guard
          let match = bestJoinedMultiWordMatch(
            token, among: multiWord, savedMatcher: &savedMatcher, tokenIndex: index,
            scratch: &scratch)
        else { continue }
        taken[index] = true
        let replacement = match.shown + token.possessiveSuffix
        if String(text[token.coreRange]) != replacement {
          found.append((token.coreRange, replacement))
        }
      }
    }

    // Pass 2: Split spoken words joining into a single camelCase/hyphenated name
    // (e.g. "post hog" -> "PostHog", "jean luc" -> "Jean-Luc").
    if !compoundSingle.isEmpty {
      for spanLength in [3, 2] where spanLength <= tokens.count {
        for start in 0...(tokens.count - spanLength) {
          let sliceIndices = start..<(start + spanLength)
          guard !sliceIndices.contains(where: { taken[$0] }) else { continue }
          guard Self.isContiguousSpan(tokens, start: start, count: spanLength) else { continue }
          let slice = tokens[sliceIndices]
          guard
            let match = bestCompoundSingleMatch(
              slice, among: compoundSingle, savedMatcher: &savedMatcher, sliceIndices: sliceIndices,
              scratch: &scratch)
          else { continue }
          for idx in sliceIndices { taken[idx] = true }
          let replacement = match.shown + tokens[start + spanLength - 1].possessiveSuffix
          let lower = tokens[start].coreRange.lowerBound
          let upper = tokens[start + spanLength - 1].coreRange.upperBound
          let range = lower..<upper
          if String(text[range]) != replacement {
            found.append((range, replacement))
          }
        }
      }
    }

    // Pass 3: Single-word visible names.
    if !singleWord.isEmpty {
      for index in tokens.indices where !taken[index] {
        let token = tokens[index]
        guard token.folded.count >= 2 else { continue }
        guard
          let resolution = bestSingleWordMatch(
            token, among: singleWord, savedMatcher: &savedMatcher, tokenIndex: index,
            scratch: &scratch)
        else { continue }
        taken[index] = true
        if case .replace(let match) = resolution {
          let replacement = match.shown + token.possessiveSuffix
          if String(text[token.coreRange]) != replacement {
            found.append((token.coreRange, replacement))
          }
        }
      }
    }

    return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
  }

  private enum SpanResolution {
    case exactNoOp
    case replace(Candidate)
  }

  // MARK: - Multi-word matching

  private func bestMultiWordMatch(
    _ slice: ArraySlice<Token>,
    among candidates: [Candidate],
    savedMatcher: inout NearbySavedWords.Matcher,
    sliceIndices: Range<Int>,
    scratch: inout WordCorrector.LevenshteinScratch
  ) -> SpanResolution? {
    let spoken = Array(slice)
    let spokenJoinedRaw = spoken.map(\.stem).joined(separator: " ")

    // Exact, case-sensitive span match takes first priority and reserves the span as a no-op
    // so homophone alternatives cannot rewrite already-exact visible text.
    if candidates.contains(where: { $0.shown == spokenJoinedRaw }) {
      return .exactNoOp
    }

    var scored: [(candidate: Candidate, score: Double)] = []
    for candidate in candidates {
      let targetParts: [String]
      if candidate.spaceParts.count == spoken.count {
        targetParts = candidate.spaceParts
      } else if candidate.subParts.count == spoken.count {
        targetParts = candidate.subParts
      } else {
        continue
      }
      guard
        let score = scoreAlignedMultiWord(
          spoken: spoken, targetParts: targetParts, scratch: &scratch)
      else { continue }
      scored.append((candidate, score))
    }

    guard let best = pickUnambiguous(scored) else { return nil }
    guard
      !savedMatcher.isProtected(
        spoken: spoken, sliceIndices: sliceIndices, replacingWith: best, scratch: &scratch)
    else { return nil }
    return .replace(best)
  }

  private func scoreAlignedMultiWord(
    spoken: [Token], targetParts: [String], scratch: inout WordCorrector.LevenshteinScratch
  ) -> Double? {
    // Reject when every aligned lowercase dictated token is an ordinary English word, calendar
    // word, or contraction (e.g. "i will chin up" must never become "i Will Chen up").
    let allLowercaseOrdinary = spoken.allSatisfy { token in
      token.stem.first?.isLowercase == true && isOrdinaryWordOrContraction(token.stem)
    }
    if allLowercaseOrdinary { return nil }

    // Preserve digits across the entire span before scoring.
    guard spoken.map(\.digits) == targetParts.map(NameSound.digits) else { return nil }

    var scores: [Double] = []
    scores.reserveCapacity(spoken.count)
    var allExact = true

    for (token, targetPart) in zip(spoken, targetParts) {
      // Preserve user-level diacritics per aligned token (e.g. "Renée Chen" vs "Renee Chen").
      if NearbySavedWords.losesDiacritics(from: token.stem, to: targetPart) {
        return nil
      }

      if token.hasInternalApostrophe && !(targetPart.contains("'") || targetPart.contains("’")) {
        return nil
      }

      let targetFolded = NameSound.plainAlnum(targetPart)
      if token.folded == targetFolded {
        scores.append(1.0)
        continue
      }
      allExact = false
      let targetLower = targetPart.lowercased()
      // Never replace one distinct known real first name with another (e.g. Christina vs Christine).
      if InverseTextNormalizer.firstNames.contains(token.lower),
        InverseTextNormalizer.firstNames.contains(targetLower),
        !NameSound.soundTheSame(token.stem, targetPart)
      {
        return nil
      }
      if NameSound.differsByS(token.folded, targetFolded) { return nil }
      let minLen = min(token.folded.count, targetFolded.count)
      let maxLen = max(token.folded.count, targetFolded.count)
      guard maxLen > 0, Double(minLen) / Double(maxLen) >= 0.45 else { return nil }

      let wc = WordCorrector.score(
        WordCorrector.ScoringSurface(token.lower),
        WordCorrector.ScoringSurface(targetLower),
        scratch: &scratch)
      let ph = NameSound.similarity(token.stem, targetPart)
      let compScore = min(0.94, max(wc, ph))

      if TextCleanup.englishCalendarWords.contains(token.lower) {
        guard compScore >= 0.90 else { return nil }
      } else if isOrdinaryWordOrContraction(token.stem) {
        guard ph >= 0.73 || wc >= 0.85 else { return nil }
      }
      scores.append(compScore)
    }

    if allExact { return 1.0 }
    let minScore = scores.min() ?? 0
    let maxScore = scores.max() ?? 0
    let avgScore = scores.reduce(0, +) / Double(scores.count)
    guard minScore >= 0.72 else { return nil }
    if maxScore < 0.90 {
      guard minScore >= 0.78, avgScore >= 0.84 else { return nil }
    }
    // Cap non-exact span scores so an exact-letter visible name always clears the ambiguity
    // margin over a phonetic near-homophone (e.g. "ananya rao" -> "Ananya Rao" over "Ananya Row").
    return min(0.94, avgScore)
  }

  private func bestJoinedMultiWordMatch(
    _ token: Token,
    among candidates: [Candidate],
    savedMatcher: inout NearbySavedWords.Matcher,
    tokenIndex: Int,
    scratch: inout WordCorrector.LevenshteinScratch
  ) -> Candidate? {
    var scored: [(candidate: Candidate, score: Double)] = []
    for candidate in candidates {
      guard token.digits == candidate.digits else { continue }
      guard !NearbySavedWords.losesDiacritics(from: token.stem, to: candidate.shown) else {
        continue
      }
      let targetJoined = candidate.joinedFolded
      guard targetJoined.count >= 6 else { continue }
      let minLen = min(token.folded.count, targetJoined.count)
      let maxLen = max(token.folded.count, targetJoined.count)
      guard Double(minLen) / Double(maxLen) >= 0.75 else { continue }
      if token.folded == targetJoined {
        scored.append((candidate, 1.0))
        continue
      }
      guard !NameSound.differsByS(token.folded, targetJoined) else { continue }
      let wc = WordCorrector.score(
        WordCorrector.ScoringSurface(token.lower),
        WordCorrector.ScoringSurface(targetJoined),
        scratch: &scratch)
      let ph = NameSound.similarity(token.stem, targetJoined)
      let best = min(0.94, max(wc, ph))
      if best >= 0.86 {
        scored.append((candidate, best))
      }
    }
    guard let best = pickUnambiguous(scored) else { return nil }
    guard
      !savedMatcher.isProtected(
        spoken: [token], sliceIndices: tokenIndex..<(tokenIndex + 1), replacingWith: best,
        scratch: &scratch)
    else { return nil }
    return best
  }

  // MARK: - Compound & single-word matching

  private func bestCompoundSingleMatch(
    _ slice: ArraySlice<Token>,
    among candidates: [Candidate],
    savedMatcher: inout NearbySavedWords.Matcher,
    sliceIndices: Range<Int>,
    scratch: inout WordCorrector.LevenshteinScratch
  ) -> Candidate? {
    let spoken = Array(slice)
    let spokenDigits = spoken.map(\.digits).joined()
    let joined = spoken.map(\.folded).joined()
    guard joined.count >= 3 else { return nil }
    let hasStopword = spoken.contains { WordCorrector.stopwords.contains($0.lower) }
    var scored: [(candidate: Candidate, score: Double)] = []

    for candidate in candidates {
      guard spokenDigits == candidate.digits, candidate.joinedFolded == joined else { continue }
      guard
        !spoken.contains(where: {
          NearbySavedWords.losesDiacritics(from: $0.stem, to: candidate.shown)
        })
      else { continue }
      if hasStopword {
        let spokenWords = spoken.map(\.lower)
        let targetWords = candidate.subParts.map { $0.lowercased() }
        guard spokenWords == targetWords else { continue }
      }
      scored.append((candidate, 1.0))
    }
    guard let best = pickUnambiguous(scored) else { return nil }
    guard
      !savedMatcher.isProtected(
        spoken: spoken, sliceIndices: sliceIndices, replacingWith: best, scratch: &scratch)
    else { return nil }
    return best
  }

  private func bestSingleWordMatch(
    _ token: Token,
    among candidates: [Candidate],
    savedMatcher: inout NearbySavedWords.Matcher,
    tokenIndex: Int,
    scratch: inout WordCorrector.LevenshteinScratch
  ) -> SpanResolution? {
    // Exact, case-sensitive match takes first priority and reserves the token.
    if candidates.contains(where: { $0.shown == token.stem }) {
      return .exactNoOp
    }

    var scored: [(candidate: Candidate, score: Double)] = []
    let tokenIsKnown = isKnownWord(token.stem)

    for candidate in candidates {
      guard token.digits == candidate.digits else { continue }
      guard !NearbySavedWords.losesDiacritics(from: token.stem, to: candidate.shown) else {
        continue
      }
      if token.folded == candidate.joinedFolded {
        scored.append((candidate, 1.0))
        continue
      }

      // Hard protection: never overwrite an ordinary English word, contraction, calendar word,
      // or distinct known real first name (e.g. "Christina" vs "Christine", "can't" vs "Kant",
      // "will", "may", "june", "mark") with a single-word fuzzy or phonetic screen match.
      guard ordinaryWords != nil, !tokenIsKnown else { continue }
      // Reject tokens with internal apostrophes unless the visible candidate also carries one
      // (protects contractions like "can't"/"don't"/"we'll" while preserving "o'brian" -> "O'Brien").
      if token.hasInternalApostrophe, !candidate.hasInternalApostrophe { continue }
      guard token.folded.count >= 3, candidate.joinedFolded.count >= 3 else { continue }
      guard !NameSound.differsByS(token.folded, candidate.joinedFolded) else { continue }
      let minLen = min(token.folded.count, candidate.joinedFolded.count)
      let maxLen = max(token.folded.count, candidate.joinedFolded.count)
      guard Double(minLen) / Double(maxLen) >= 0.5 else { continue }

      let wc = WordCorrector.score(
        WordCorrector.ScoringSurface(token.lower),
        WordCorrector.ScoringSurface(candidate.shown.lowercased()),
        scratch: &scratch)
      let ph = NameSound.similarity(token.stem, candidate.shown)
      let wcThreshold = candidate.joinedFolded.count <= 4 ? 0.90 : 0.82
      let phThreshold = candidate.joinedFolded.count <= 3 ? 0.92 : 0.84
      if wc >= wcThreshold || ph >= phThreshold {
        scored.append((candidate, min(0.94, max(wc, ph))))
      }
    }

    guard let best = pickUnambiguous(scored) else { return nil }
    guard
      !savedMatcher.isProtected(
        spoken: [token], sliceIndices: tokenIndex..<(tokenIndex + 1), replacingWith: best,
        scratch: &scratch)
    else { return nil }
    return .replace(best)
  }

  private func pickUnambiguous(_ scored: [(candidate: Candidate, score: Double)]) -> Candidate? {
    guard !scored.isEmpty else { return nil }
    let sorted = scored.sorted { $0.score > $1.score }
    let best = sorted[0]
    if let runnerUp = sorted.first(where: { $0.candidate.shown != best.candidate.shown }),
      best.score - runnerUp.score < WordCorrector.ambiguityMargin
    {
      return nil
    }
    return best.candidate
  }

  // MARK: - Word & contraction checks

  private func isOrdinaryWordOrContraction(_ word: String) -> Bool {
    let lower = word.lowercased()
    if TextCleanup.englishCalendarWords.contains(lower) { return true }
    if ordinaryWords?.contains(lower) == true { return true }
    return Self.isEnglishContraction(lower, ordinaryWords: ordinaryWords)
  }

  private func isKnownWord(_ word: String) -> Bool {
    let lower = word.lowercased()
    if InverseTextNormalizer.firstNames.contains(lower) { return true }
    return isOrdinaryWordOrContraction(word)
  }

  private static let contractionBases: Set<String> = [
    "i", "you", "he", "she", "it", "we", "they", "that", "there", "here", "what", "who", "where",
    "when", "why", "how", "let", "can", "don", "won", "shan", "isn", "aren", "wasn", "weren",
    "hasn", "haven", "hadn", "doesn", "didn", "couldn", "shouldn", "wouldn", "mustn", "mightn",
    "needn", "daren", "ain", "y", "ma", "someone", "anyone", "everyone", "something", "anything",
    "everything", "nothing",
  ]

  private static let irregularContractions: Set<String> = [
    "can't", "won't", "shan't", "ain't", "ma'am", "o'clock", "y'all",
  ]

  private static let contractionSuffixes = ["'t", "'ll", "'ve", "'re", "'d", "'m", "'s"]

  static func isEnglishContraction(_ word: String, ordinaryWords: OrdinaryEnglishWords?) -> Bool {
    let normalized = word.lowercased().replacingOccurrences(of: "’", with: "'")
    guard normalized.contains("'") else { return false }
    if irregularContractions.contains(normalized) { return true }
    if normalized.hasSuffix("n't") {
      let stem = String(normalized.dropLast(3))
      if contractionBases.contains(stem) || ordinaryWords?.contains(stem) == true { return true }
    }
    for suffix in contractionSuffixes where normalized.hasSuffix(suffix) {
      let stem = String(normalized.dropLast(suffix.count))
      if contractionBases.contains(stem) || ordinaryWords?.contains(stem) == true { return true }
    }
    return false
  }

  // MARK: - Models & tokenization

  struct Candidate {
    let shown: String
    let spaceParts: [String]
    let subParts: [String]
    let savedEntry: NearbySavedWords.Entry?
    let joinedFolded: String
    let digits: String
    let isMultiWord: Bool
    let hasInternalCapital: Bool
    let hasInternalApostrophe: Bool

    init(_ shown: String) {
      self.shown = shown
      let spaceParts = shown.split(whereSeparator: \.isWhitespace).map(String.init)
      let subParts = shown.split(whereSeparator: { $0.isWhitespace || $0 == "-" }).map(String.init)
      self.spaceParts = spaceParts
      self.subParts = subParts
      self.savedEntry = NearbySavedWords.Entry(shown)
      self.joinedFolded = subParts.map(NameSound.plainAlnum).joined()
      self.digits = NameSound.digits(shown)
      self.isMultiWord = spaceParts.count >= 2
      self.hasInternalCapital = !isMultiWord && shown.dropFirst().contains(where: \.isUppercase)
      self.hasInternalApostrophe = shown.contains("'") || shown.contains("’")
    }
  }

  struct Token {
    let stem: String
    let subTokens: [String]
    let possessiveSuffix: String
    let coreRange: Range<String.Index>
    let folded: String
    let lower: String
    let digits: String
    let hasInternalApostrophe: Bool
    let breaksBefore: Bool
    let endsPhrase: Bool
  }

  static func isContiguousSpan(_ tokens: [Token], start: Int, count: Int) -> Bool {
    guard count >= 2 else { return true }
    for idx in start..<(start + count - 1) {
      if tokens[idx].endsPhrase || !tokens[idx].possessiveSuffix.isEmpty { return false }
      if tokens[idx + 1].breaksBefore { return false }
    }
    return true
  }

  private static func tokenize(_ text: String, ordinaryWords: OrdinaryEnglishWords?) -> [Token] {
    var tokens: [Token] = []
    var nextBreaksBefore = false

    func recordBreak() {
      if let last = tokens.indices.last {
        let prev = tokens[last]
        tokens[last] = Token(
          stem: prev.stem, subTokens: prev.subTokens, possessiveSuffix: prev.possessiveSuffix,
          coreRange: prev.coreRange, folded: prev.folded, lower: prev.lower, digits: prev.digits,
          hasInternalApostrophe: prev.hasInternalApostrophe, breaksBefore: prev.breaksBefore,
          endsPhrase: true)
      }
      nextBreaksBefore = true
    }

    var cursor = text.startIndex
    while cursor < text.endIndex {
      let wsEnd = text[cursor...].firstIndex(where: { !$0.isWhitespace }) ?? text.endIndex
      let hasNewlineBreak =
        cursor < wsEnd && text[cursor..<wsEnd].contains(where: \.isNewline)
      if hasNewlineBreak {
        recordBreak()
      }
      cursor = wsEnd
      guard cursor < text.endIndex else { break }

      let pieceEnd = text[cursor...].firstIndex(where: \.isWhitespace) ?? text.endIndex
      var lower = cursor
      var upper = pieceEnd
      var hadLeadingMark = nextBreaksBefore
      while lower < upper, !isCoreEdge(text[lower]) {
        hadLeadingMark = true
        lower = text.index(after: lower)
      }
      var hadTrailingMark = false
      while upper > lower, !isCoreEdge(text[text.index(before: upper)]) {
        hadTrailingMark = true
        upper = text.index(before: upper)
      }

      guard lower < upper else {
        // Standalone punctuation chunk ("/", "-", "\u{2014}", etc.) ends the preceding phrase.
        recordBreak()
        cursor = pieceEnd
        continue
      }

      let raw = String(text[lower..<upper])
      guard hasValidInternalNameCharacters(raw) else {
        // Reject tokens with interior non-name marks (e.g. "Node.js", "foo_bar", "a/b").
        recordBreak()
        cursor = pieceEnd
        continue
      }

      var stem = raw
      var possessiveSuffix = ""
      for suffix in ["'s", "’s", "'S", "’S"] where raw.hasSuffix(suffix) && raw.count > suffix.count
      {
        stem = String(raw.dropLast(suffix.count))
        possessiveSuffix = suffix
        break
      }
      let folded = NameSound.plainAlnum(stem)
      if folded.isEmpty || Self.isEnglishContraction(stem, ordinaryWords: ordinaryWords) {
        recordBreak()
      } else {
        let subTokens = stem.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(
          String.init)
        tokens.append(
          Token(
            stem: stem,
            subTokens: subTokens,
            possessiveSuffix: possessiveSuffix,
            coreRange: lower..<upper,
            folded: folded,
            lower: stem.lowercased(),
            digits: NameSound.digits(stem),
            hasInternalApostrophe: stem.contains("'") || stem.contains("’"),
            breaksBefore: hadLeadingMark,
            endsPhrase: hadTrailingMark))
        nextBreaksBefore = false
      }
      cursor = pieceEnd
    }
    return tokens
  }

  private static func isCoreEdge(_ character: Character) -> Bool {
    character.isLetter || character.isNumber
  }

  private static func hasValidInternalNameCharacters(_ raw: String) -> Bool {
    let chars = Array(raw)
    for (idx, ch) in chars.enumerated() {
      if ch.isLetter || ch.isNumber { continue }
      if ch == "-" || ch == "'" || ch == "’" {
        guard idx > 0, idx + 1 < chars.count else { return false }
        let prev = chars[idx - 1]
        let next = chars[idx + 1]
        guard (prev.isLetter || prev.isNumber) && (next.isLetter || next.isNumber) else {
          return false
        }
        continue
      }
      return false
    }
    return true
  }
}

// MARK: - Shared Saved-Word Normalization & Precedence

/// Single owner for saved-word normalization, per-token diacritic preservation, and
/// `macos-5772-saved-name-screen-write` precedence shared by `NearbyFileNames` and
/// `NearbyNameMatcher`.
package enum NearbySavedWords {
  struct Entry: Sendable {
    let rawWhitespaceTokens: [String]
    let foldedWhitespaceTokens: [String]
    let rawSeparatorTokens: [String]
    let foldedSeparatorTokens: [String]
    let camelParts: [String]
    let joined: String
    let digits: String

    init?(_ text: String) {
      let rawWS = text.split(whereSeparator: \.isWhitespace).map(String.init)
      let foldedWS = rawWS.map(NameSound.plainAlnum).filter { !$0.isEmpty }
      let rawSep = text.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
      let foldedSep = rawSep.map(NameSound.plainAlnum).filter { !$0.isEmpty }
      guard !foldedSep.isEmpty else { return nil }
      self.rawWhitespaceTokens = rawWS
      self.foldedWhitespaceTokens = foldedWS
      self.rawSeparatorTokens = rawSep
      self.foldedSeparatorTokens = foldedSep
      self.camelParts = NearbyFileNames.parts(text)
      self.joined = foldedSep.joined()
      self.digits = NameSound.digits(text)
    }
  }

  enum SameOrSubsetRelation {
    case sameOrSubset
    case losesDiacritics
  }

  /// Whether `from` carries a diacritic on a letter that `to` strips (per-token / whole-word).
  static func losesDiacritics(from source: String, to target: String) -> Bool {
    guard containsDiacritics(source) else { return false }
    let sFolded = NameSound.plainAlnum(source)
    let tFolded = NameSound.plainAlnum(target)
    if sFolded == tFolded {
      return source.folding(options: .caseInsensitive, locale: nil)
        != target.folding(options: .caseInsensitive, locale: nil)
    }
    return !containsDiacritics(target)
  }

  static func containsDiacritics(_ text: String) -> Bool {
    text.folding(options: .diacriticInsensitive, locale: nil) != text
  }

  static func sameOrSubsetRelation(saved: Entry, target: Entry) -> SameOrSubsetRelation? {
    // Check aligned whitespace tokens first so formatting/boundary choices ("Session Store" vs
    // "SessionStore", "Jean Luc" vs "Jean-Luc") are never treated as the same target.
    if saved.foldedWhitespaceTokens == target.foldedWhitespaceTokens {
      let loses = zip(saved.rawWhitespaceTokens, target.rawWhitespaceTokens).contains {
        losesDiacritics(from: $0, to: $1)
      }
      return loses ? .losesDiacritics : .sameOrSubset
    }
    if let range = contiguousSubrange(
      saved.foldedWhitespaceTokens, in: target.foldedWhitespaceTokens)
    {
      let loses = zip(saved.rawWhitespaceTokens, target.rawWhitespaceTokens[range]).contains {
        losesDiacritics(from: $0, to: $1)
      }
      return loses ? .losesDiacritics : .sameOrSubset
    }
    if let range = contiguousSubrange(
      target.foldedWhitespaceTokens, in: saved.foldedWhitespaceTokens)
    {
      let loses = zip(saved.rawWhitespaceTokens[range], target.rawWhitespaceTokens).contains {
        losesDiacritics(from: $0, to: $1)
      }
      return loses ? .losesDiacritics : .sameOrSubset
    }
    return nil
  }

  static func conflictsWithSaved(_ name: String, savedWords: [String]) -> Bool {
    guard !savedWords.isEmpty, let target = Entry(name) else { return false }
    var scratch = WordCorrector.LevenshteinScratch()
    var similarityCache: [String: Double] = [:]

    for savedWord in savedWords {
      guard let saved = Entry(savedWord) else { continue }
      if let relation = sameOrSubsetRelation(saved: saved, target: target) {
        if relation == .losesDiacritics { return true }
        continue
      }
      if saved.joined == target.joined { return true }

      if saved.foldedSeparatorTokens.count == target.foldedSeparatorTokens.count,
        saved.foldedSeparatorTokens.count > 1
      {
        let allClose = zip(saved.rawSeparatorTokens, target.rawSeparatorTokens).allSatisfy {
          savedPart, targetPart in
          cachedTokenSimilarity(
            savedPart, targetPart, cache: &similarityCache, scratch: &scratch) >= 0.85
        }
        if allClose { return true }
      }

      if target.foldedSeparatorTokens.count == 1 {
        let targetToken = target.rawSeparatorTokens[0]
        let hitsSavedPart = saved.camelParts.contains { part in
          guard !NameSound.plainAlnum(part).isEmpty else { return false }
          return cachedTokenSimilarity(
            part, targetToken, cache: &similarityCache, scratch: &scratch)
            >= 0.85
        }
        if hitsSavedPart { return true }
      }
    }
    return false
  }

  struct Matcher {
    private let entries: [Entry]
    private let protectedTokenIndices: [Int: [Entry]]
    private var similarityCache: [String: Double] = [:]

    init(
      savedWords: [String],
      tokens: [NearbyNameMatcher.Token],
      scratch: inout WordCorrector.LevenshteinScratch
    ) {
      let entries = savedWords.compactMap(Entry.init)
      self.entries = entries
      var similarityCache: [String: Double] = [:]
      self.protectedTokenIndices = Self.computeProtectedTokenIndices(
        in: tokens, entries: entries, similarityCache: &similarityCache, scratch: &scratch)
      self.similarityCache = similarityCache
    }

    mutating func isProtected(
      spoken: [NearbyNameMatcher.Token],
      sliceIndices: Range<Int>,
      replacingWith target: NearbyNameMatcher.Candidate,
      scratch: inout WordCorrector.LevenshteinScratch
    ) -> Bool {
      guard !entries.isEmpty, let targetEntry = target.savedEntry else { return false }

      for idx in sliceIndices {
        if let hits = protectedTokenIndices[idx] {
          for hit in hits {
            // Never let a shorter visible name rewrite part of a matched full saved phrase.
            if targetEntry.foldedSeparatorTokens.count < hit.foldedSeparatorTokens.count {
              return true
            }
            if let relation = NearbySavedWords.sameOrSubsetRelation(saved: hit, target: targetEntry)
            {
              if relation == .losesDiacritics { return true }
              continue
            }
            return true
          }
        }
      }

      let spokenWS = spoken.map(\.folded)
      let spokenSep = spoken.flatMap(\.subTokens).map(NameSound.plainAlnum).filter { !$0.isEmpty }
      let spokenRawSep = spoken.flatMap(\.subTokens)
      let spokenJoined = spokenSep.joined()

      for saved in entries {
        if targetEntry.foldedSeparatorTokens.count >= saved.foldedSeparatorTokens.count,
          let relation = NearbySavedWords.sameOrSubsetRelation(saved: saved, target: targetEntry)
        {
          if relation == .losesDiacritics { return true }
          continue
        }
        if spokenWS == saved.foldedWhitespaceTokens || spokenJoined == saved.joined {
          return true
        }
        if spokenRawSep.count == saved.rawSeparatorTokens.count {
          let allClose = zip(spokenRawSep, saved.rawSeparatorTokens).allSatisfy {
            spokenPart, savedPart in
            NearbySavedWords.cachedTokenSimilarity(
              spokenPart, savedPart, cache: &similarityCache, scratch: &scratch) >= 0.90
          }
          if allClose { return true }
        }
      }
      return false
    }

    private static func computeProtectedTokenIndices(
      in tokens: [NearbyNameMatcher.Token],
      entries: [Entry],
      similarityCache: inout [String: Double],
      scratch: inout WordCorrector.LevenshteinScratch
    ) -> [Int: [Entry]] {
      guard !entries.isEmpty, !tokens.isEmpty else { return [:] }
      struct SubTokenRef {
        let tokenIndex: Int
        let raw: String
      }
      let flatSubs: [SubTokenRef] = tokens.enumerated().flatMap { idx, token in
        token.subTokens.map { SubTokenRef(tokenIndex: idx, raw: $0) }
      }
      guard !flatSubs.isEmpty else { return [:] }

      var map: [Int: [Entry]] = [:]
      for entry in entries {
        let count = entry.rawSeparatorTokens.count
        guard count > 0, count <= flatSubs.count else { continue }
        for start in 0...(flatSubs.count - count) {
          let slice = flatSubs[start..<(start + count)]
          var contiguous = true
          for idx in start..<(start + count - 1) {
            let tA = flatSubs[idx].tokenIndex
            let tB = flatSubs[idx + 1].tokenIndex
            if tA != tB, !NearbyNameMatcher.isContiguousSpan(tokens, start: tA, count: tB - tA + 1)
            {
              contiguous = false
              break
            }
          }
          guard contiguous else { continue }
          let matched = zip(slice, entry.rawSeparatorTokens).allSatisfy { sub, savedPart in
            NearbySavedWords.cachedTokenSimilarity(
              sub.raw, savedPart, cache: &similarityCache, scratch: &scratch) >= 0.90
          }
          if matched {
            var seenTokens: Set<Int> = []
            for ref in slice where seenTokens.insert(ref.tokenIndex).inserted {
              map[ref.tokenIndex, default: []].append(entry)
            }
          }
        }
      }
      return map
    }
  }

  static func cachedTokenSimilarity(
    _ a: String, _ b: String,
    cache: inout [String: Double],
    scratch: inout WordCorrector.LevenshteinScratch
  ) -> Double {
    let aLower = a.lowercased()
    let bLower = b.lowercased()
    let key = "\(aLower)\u{0}\(bLower)"
    if let cached = cache[key] { return cached }
    let score = tokenSimilarity(a, b, scratch: &scratch)
    cache[key] = score
    return score
  }

  private static func tokenSimilarity(
    _ a: String, _ b: String, scratch: inout WordCorrector.LevenshteinScratch
  ) -> Double {
    let aFolded = NameSound.plainAlnum(a)
    let bFolded = NameSound.plainAlnum(b)
    if aFolded == bFolded { return 1.0 }
    guard NameSound.digits(a) == NameSound.digits(b) else { return 0.0 }
    let wc = WordCorrector.score(
      WordCorrector.ScoringSurface(a.lowercased()),
      WordCorrector.ScoringSurface(b.lowercased()),
      scratch: &scratch)
    let ph = NameSound.similarity(a, b)
    return max(wc, ph)
  }

  private static func contiguousSubrange(
    _ needle: [String], in haystack: [String]
  ) -> Range<Int>? {
    guard !needle.isEmpty, needle.count < haystack.count else { return nil }
    for start in 0...(haystack.count - needle.count) {
      let range = start..<(start + needle.count)
      if Array(haystack[range]) == needle { return range }
    }
    return nil
  }
}

// MARK: - Phonetic Name Similarity

private enum NameSound {
  private struct Reading: Equatable {
    let text: String
    let symbols: [Int]
    let weight: Double

    init(_ text: String) {
      self.text = text
      let scalars = Array(text.unicodeScalars)
      self.symbols = scalars.map { (64...122).contains($0.value) ? Int($0.value) - 64 : 0 }
      self.weight = symbols.reduce(0) { $0 + NameSound.gaps[$1] }
    }
  }

  static func digits(_ text: String) -> String {
    String(text.filter(\.isNumber))
  }

  static func plainAlnum(_ word: String) -> String {
    let folded = word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    var out = ""
    for ch in folded {
      switch ch {
      case "ß": out += "ss"
      case "ø": out += "o"
      case "ł": out += "l"
      case "æ": out += "ae"
      case "œ": out += "oe"
      case "đ", "ð": out += "d"
      case "þ": out += "th"
      default: if ch.isASCII, ch.isLetter || ch.isNumber { out.append(ch) }
      }
    }
    return out
  }

  static func plain(_ word: String) -> String {
    String(plainAlnum(word).filter(\.isLetter))
  }

  static func differsByS(_ a: String, _ b: String) -> Bool {
    a.hasSuffix("s") != b.hasSuffix("s")
      && ![a, b].contains { word in ["x", "z", "ce", "se"].contains(where: word.hasSuffix) }
  }

  static func soundTheSame(_ said: String, _ shown: String) -> Bool {
    if plain(said) == plain(shown) { return true }
    let heard = readings(said)
    let visible = readings(shown)
    if similarity(heard, visible) >= 1 { return true }
    guard let first = heard.first.map({ withWeakVowels($0.text) }) else { return false }
    let visibleSubset =
      InverseTextNormalizer.firstNames.contains(shown.lowercased())
      ? Array(visible.prefix(1)) : visible
    return visibleSubset.contains { withWeakVowels($0.text) == first }
  }

  private static func withWeakVowels(_ reading: String) -> String {
    var isFirst = true
    return String(
      reading.map { sound in
        guard "aeiouAEIOU@".contains(sound) else { return sound }
        defer { isFirst = false }
        return isFirst || sound.isUppercase ? sound : "@"
      })
  }

  static func similarity(_ a: String, _ b: String) -> Double {
    similarity(readings(a), readings(b))
  }

  private static func similarity(_ a: [Reading], _ b: [Reading]) -> Double {
    var best = 0.0
    for x in a {
      for y in b {
        best = max(best, pair(x, y))
        if best >= 1 { return 1 }
      }
    }
    return best
  }

  private static let irregular: [String: [String]] = [
    "sean": ["Son"], "shaun": ["Son"], "shawn": ["Son"], "siobhan": ["Siv@n"],
    "sioban": ["Siv@n"], "niamh": ["nEv"], "aoife": ["Efa"], "saoirse": ["sErSa"],
    "caoimhe": ["kEva", "kwEva"], "eoin": ["On"], "owen": ["O@n"], "ewan": ["U@n"],
    "euan": ["U@n"], "stephen": ["stEv@n"], "steven": ["stEv@n"], "john": ["jon"],
    "jon": ["jon"], "thomas": ["tom@s"], "tomas": ["tom@s"], "geoffrey": ["JefrE"],
    "jeffrey": ["JefrE"], "geoff": ["Jef"], "leigh": ["lE"], "lee": ["lE"], "li": ["lE"],
    "isla": ["Ila"], "nguyen": ["win"], "phoebe": ["fEbE"], "zoe": ["zOE"], "chloe": ["klOE"],
    "yvonne": ["ivon"], "yves": ["Ev"], "jacques": ["Jok"], "philippe": ["filEp"],
    "joaquin": ["wokEn"], "jorge": ["horhA"], "jose": ["hOzA"], "javier": ["havEer"],
    "kathryn": ["kaTrin"], "katherine": ["kaTrin"], "catherine": ["kaTrin"],
    "cathryn": ["kaTrin"], "naomi": ["nAOmE"], "priya": ["prEa"], "ciara": ["kEra"],
    "kira": ["kEra"], "kiera": ["kEra"], "keira": ["kEra"], "roisin": ["roSEn"],
    "sinead": ["SinAd"], "aisling": ["aSlin"], "orlaith": ["orla"], "orla": ["orla"],
    "cian": ["kEan"], "kian": ["kEan"], "maeve": ["mAv"], "xavier": ["zAvEer"],
    "camille": ["kamEl"], "aurelie": ["orelE"], "rao": ["rO", "row"], "chen": ["Cun", "Cen"],
    "ananya": ["ananya", "ununya"],
  ]

  private static func readings(_ word: String) -> [Reading] {
    let letters = plain(word)
    guard !letters.isEmpty else { return [] }
    var out: [String] = []
    if let fixed = irregular[letters] {
      out.append(contentsOf: fixed)
    }
    let reg = regular(Array(letters.unicodeScalars))
    if !reg.isEmpty, !out.contains(reg) {
      out.append(reg)
    }
    if letters.contains("ph") {
      let ph = regular(Array(letters.replacingOccurrences(of: "ph", with: "f").unicodeScalars))
      if !ph.isEmpty, !out.contains(ph) { out.append(ph) }
    }
    if letters.contains("bh") {
      let bh = regular(Array(letters.replacingOccurrences(of: "bh", with: "v").unicodeScalars))
      if !bh.isEmpty, !out.contains(bh) { out.append(bh) }
    }
    if letters.contains("mh") {
      let mh = regular(Array(letters.replacingOccurrences(of: "mh", with: "v").unicodeScalars))
      if !mh.isEmpty, !out.contains(mh) { out.append(mh) }
    }
    return out.map(Reading.init)
  }

  private static func regular(_ c: [Unicode.Scalar]) -> String {
    var out: [Unicode.Scalar] = []
    var i = 0
    func at(_ n: Int) -> Unicode.Scalar? { n >= 0 && n < c.count ? c[n] : nil }
    func has(_ s: String) -> Bool {
      let scalars = Array(s.unicodeScalars)
      guard i + scalars.count <= c.count else { return false }
      return scalars.indices.allSatisfy { c[i + $0] == scalars[$0] }
    }
    func isEnd(_ n: Int) -> Bool { i + n == c.count }
    func put(_ scalar: Unicode.Scalar, _ n: Int) {
      if out.last != scalar { out.append(scalar) }
      i += n
    }
    func isVowel(_ s: Unicode.Scalar?) -> Bool {
      switch s {
      case "a", "e", "i", "o", "u": true
      default: false
      }
    }

    while i < c.count {
      if has("eigh") {
        put("A", 4)
        continue
      }
      if has("augh") {
        put("o", 4)
        continue
      }
      if has("ough") {
        put("O", 4)
        continue
      }
      if has("igh") {
        put("I", 3)
        continue
      }
      if has("iew") {
        put("U", 3)
        continue
      }
      if has("eau") {
        put("O", 3)
        continue
      }
      if has("ey") || has("ay") || has("ai") {
        put(has("ey") && isEnd(2) && i > 1 ? "E" : "A", 2)
        continue
      }
      if has("ei") {
        put(isEnd(2) ? "I" : "E", 2)
        continue
      }
      if has("ee") || has("ea") {
        put("E", 2)
        continue
      }
      if has("ie") {
        put(isEnd(2) && i <= 1 ? "I" : "E", 2)
        continue
      }
      if has("oa") {
        put("O", 2)
        continue
      }
      if has("oe"), isEnd(2) {
        put("O", 2)
        continue
      }
      if has("oo") || has("ou") || has("ew") || has("ue") {
        put("U", 2)
        continue
      }
      if has("au") || has("aw") {
        put("o", 2)
        continue
      }
      if has("oy") || has("oi") {
        put("O", 0)
        put("E", 2)
        continue
      }
      if has("ow") {
        put("O", 2)
        continue
      }
      if has("sh") {
        put("S", 2)
        continue
      }
      if has("tch") {
        put("C", 3)
        continue
      }
      if has("ch") {
        put(at(i + 2) == "r" || at(i + 2) == "l" ? "k" : "C", 2)
        continue
      }
      if has("ph") {
        put("f", 2)
        continue
      }
      if has("th") {
        put("T", 2)
        continue
      }
      if has("ck") {
        put("k", 2)
        continue
      }
      if has("gh") {
        put("g", 2)
        continue
      }
      if has("wh") {
        put("w", 2)
        continue
      }
      if has("wr") {
        put("r", 2)
        continue
      }
      if has("qu") {
        put("k", 0)
        put("w", 2)
        continue
      }
      if has("ng"), isEnd(2) {
        put("N", 2)
        continue
      }

      let ch = c[i]
      let next = at(i + 1)
      switch ch {
      case "a", "e", "i", "o", "u":
        if ch == "e", isEnd(1), out.count > 1, let last = out.last,
          !vowelSymbols.contains(Character(last))
        {
          i += 1
          continue
        }
        let afterNext = at(i + 2)
        let magic =
          !isVowel(next) && next != "y" && next != "h" && next != "x"
          && afterNext == "e" && i + 3 == c.count
        if magic {
          put(Unicode.Scalar(UInt8(ch.value) - 32), 1)
        } else if ch == "i", isEnd(1) || isVowel(next) {
          put("E", 1)
        } else if ch == "o", isEnd(1) || isVowel(next) {
          put("O", 1)
        } else {
          put(ch, 1)
        }
      case "y":
        if i == 0 || (isVowel(at(i - 1)) && isVowel(next)) {
          put(isVowel(next) ? "y" : "i", 1)
        } else if isEnd(1) || isVowel(next) {
          put("E", 1)
        } else if at(i + 2) == "e", i + 3 == c.count {
          put("I", 1)
        } else {
          put("i", 1)
        }
      case "h":
        let sounded = (isVowel(next) || next == "y") && (i == 0 || isVowel(at(i - 1)))
        if sounded { put("h", 0) }
        i += 1
      case "c":
        put(next == "e" || next == "i" || next == "y" ? "s" : "k", 1)
      case "q":
        put("k", 1)
      case "x":
        put("k", 0)
        put("s", 1)
      case "g":
        put(next == "e" || next == "i" || next == "y" ? "J" : "g", 1)
      case "j":
        put("J", 1)
      default:
        put(ch, 1)
      }
    }
    return String(String.UnicodeScalarView(out))
  }

  private static let vowelSymbols: Set<Character> = [
    "a", "e", "i", "o", "u", "A", "E", "I", "O", "U", "@",
  ]
  private static let symbols = (64...122).map { Character(UnicodeScalar(UInt8($0))) }
  private static let gaps = symbols.map(gap)
  private static let swaps = symbols.map { x in symbols.map { swap(x, $0) } }
  private static let h = Reading("h").symbols[0]

  private static func pair(_ x: Reading, _ y: Reading) -> Double {
    let (a, b) = (x.symbols, y.symbols)
    if a == b { return 1 }
    guard !a.isEmpty, !b.isEmpty else { return 0 }
    let weight = max(x.weight, y.weight)
    let first = swaps[a[0]][b[0]]
    let start = first <= 0.55 ? 0 : (a[0] == h) != (b[0] == h) ? 0.1 : 0.25
    var row = [Double](repeating: 0, count: b.count + 1)
    for j in 1...b.count { row[j] = row[j - 1] + gaps[b[j - 1]] }
    for symbol in a {
      let (lost, rowSwaps) = (gaps[symbol], swaps[symbol])
      var corner = row[0]
      row[0] += lost
      for j in 1...b.count {
        let ySym = b[j - 1]
        let above = row[j]
        row[j] = min(above + lost, row[j - 1] + gaps[ySym], corner + rowSwaps[ySym])
        corner = above
      }
    }
    return max(0, 1 - row[b.count] / weight - start)
  }

  private static func gap(_ c: Character) -> Double {
    if c == "@" { return 0.3 }
    if c == "r" { return 0.6 }
    if c == "h" { return 0.3 }
    return vowelSymbols.contains(c) ? 0.5 : (c == "w" || c == "y" ? 0.6 : 1)
  }

  private static let close: [Set<Character>] = [
    ["s", "z"], ["S", "C", "J"], ["t", "d", "T"], ["k", "g"], ["p", "b"], ["f", "v"],
    ["m", "n", "N"], ["s", "S"], ["T", "f"], ["z", "J"],
  ]

  private static func swap(_ x: Character, _ y: Character) -> Double {
    if x == y { return 0 }
    let vx = vowelSymbols.contains(x)
    let vy = vowelSymbols.contains(y)
    if vx, vy {
      if x == "@" || y == "@" { return 0.1 }
      return 0.25
    }
    if vx != vy { return 1.2 }
    return close.contains { $0.contains(x) && $0.contains(y) } ? 0.4 : 1
  }
}
