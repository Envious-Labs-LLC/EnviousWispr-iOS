import Foundation

/// Matches visible single-word and multi-word names around the cursor against dictated text,
/// combining `WordCorrector` scoring and phonetic name similarity while preserving ordinary words,
/// distinct real first names, and user-saved words (`macos-5772-saved-name-screen-write`).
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
    let eligible = names.filter { !NearbyFileNames.conflictsWithSaved($0, savedWords: savedWords) }
    guard !eligible.isEmpty else { return [] }

    let tokens = Self.tokenize(text)
    guard !tokens.isEmpty else { return [] }

    let candidates = eligible.map(Candidate.init)
    let multiWord = candidates.filter(\.isMultiWord)
    let singleWord = candidates.filter { !$0.isMultiWord }
    let compoundSingle = singleWord.filter { $0.subParts.count >= 2 || $0.hasInternalCapital }
    let parsedSaved = savedWords.compactMap(SavedEntry.init)
    let protectedTokenIndices = Self.protectedTokenIndices(
      in: tokens, savedEntries: parsedSaved)

    var scratch = WordCorrector.LevenshteinScratch()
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
            let match = bestMultiWordMatch(
              slice, among: multiWord, parsedSaved: parsedSaved,
              protectedTokenIndices: protectedTokenIndices, sliceIndices: sliceIndices,
              scratch: &scratch)
          else { continue }
          for idx in sliceIndices { taken[idx] = true }
          let replacement = match.shown + tokens[start + spanLength - 1].possessiveSuffix
          let range =
            tokens[start].coreRange.lowerBound..<tokens[start + spanLength - 1].coreRange.upperBound
          if String(text[range]) != replacement {
            found.append((range, replacement))
          }
        }
      }

      // Single spoken token matching a joined multi-word name (e.g. "ananyarao" -> "Ananya Rao").
      for index in tokens.indices where !taken[index] {
        let token = tokens[index]
        guard token.folded.count >= 6, !isKnownWord(token.stem) else { continue }
        guard
          let match = bestJoinedMultiWordMatch(
            token, among: multiWord, parsedSaved: parsedSaved,
            protectedTokenIndices: protectedTokenIndices, tokenIndex: index,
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
              slice, among: compoundSingle, parsedSaved: parsedSaved,
              protectedTokenIndices: protectedTokenIndices, sliceIndices: sliceIndices,
              scratch: &scratch)
          else { continue }
          for idx in sliceIndices { taken[idx] = true }
          let replacement = match.shown + tokens[start + spanLength - 1].possessiveSuffix
          let range =
            tokens[start].coreRange.lowerBound..<tokens[start + spanLength - 1].coreRange.upperBound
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
          let match = bestSingleWordMatch(
            token, among: singleWord, parsedSaved: parsedSaved,
            protectedTokenIndices: protectedTokenIndices, tokenIndex: index,
            scratch: &scratch)
        else { continue }
        taken[index] = true
        let replacement = match.shown + token.possessiveSuffix
        if String(text[token.coreRange]) != replacement {
          found.append((token.coreRange, replacement))
        }
      }
    }

    return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
  }

  // MARK: - Multi-word matching

  private func bestMultiWordMatch(
    _ slice: ArraySlice<Token>,
    among candidates: [Candidate],
    parsedSaved: [SavedEntry],
    protectedTokenIndices: [Int: [SavedEntry]],
    sliceIndices: Range<Int>,
    scratch: inout WordCorrector.LevenshteinScratch
  ) -> Candidate? {
    let spoken = Array(slice)
    let spokenJoinedRaw = spoken.map(\.stem).joined(separator: " ")
    var scored: [(candidate: Candidate, score: Double)] = []

    for candidate in candidates {
      guard spokenJoinedRaw != candidate.shown else { continue }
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
      !isProtectedBySaved(
        spoken: spoken, sliceIndices: sliceIndices, replacingWith: best,
        parsedSaved: parsedSaved, protectedTokenIndices: protectedTokenIndices,
        scratch: &scratch)
    else { return nil }
    return best
  }

  private func scoreAlignedMultiWord(
    spoken: [Token], targetParts: [String], scratch: inout WordCorrector.LevenshteinScratch
  ) -> Double? {
    var scores: [Double] = []
    scores.reserveCapacity(spoken.count)
    var allExact = true

    for (token, targetPart) in zip(spoken, targetParts) {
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
      let compScore = max(wc, ph)

      if TextCleanup.englishCalendarWords.contains(token.lower) {
        guard compScore >= 0.90 else { return nil }
      } else if ordinaryWords?.contains(token.lower) == true {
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
    return avgScore
  }

  private func bestJoinedMultiWordMatch(
    _ token: Token,
    among candidates: [Candidate],
    parsedSaved: [SavedEntry],
    protectedTokenIndices: [Int: [SavedEntry]],
    tokenIndex: Int,
    scratch: inout WordCorrector.LevenshteinScratch
  ) -> Candidate? {
    var scored: [(candidate: Candidate, score: Double)] = []
    for candidate in candidates {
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
      let best = max(wc, ph)
      if best >= 0.86 {
        scored.append((candidate, best))
      }
    }
    guard let best = pickUnambiguous(scored) else { return nil }
    guard
      !isProtectedBySaved(
        spoken: [token], sliceIndices: tokenIndex..<(tokenIndex + 1), replacingWith: best,
        parsedSaved: parsedSaved, protectedTokenIndices: protectedTokenIndices,
        scratch: &scratch)
    else { return nil }
    return best
  }

  // MARK: - Compound & single-word matching

  private func bestCompoundSingleMatch(
    _ slice: ArraySlice<Token>,
    among candidates: [Candidate],
    parsedSaved: [SavedEntry],
    protectedTokenIndices: [Int: [SavedEntry]],
    sliceIndices: Range<Int>,
    scratch: inout WordCorrector.LevenshteinScratch
  ) -> Candidate? {
    let spoken = Array(slice)
    let joined = spoken.map(\.folded).joined()
    guard joined.count >= 3 else { return nil }
    let hasStopword = spoken.contains { WordCorrector.stopwords.contains($0.lower) }
    var scored: [(candidate: Candidate, score: Double)] = []

    for candidate in candidates {
      guard candidate.joinedFolded == joined else { continue }
      if hasStopword {
        let spokenWords = spoken.map(\.lower)
        let targetWords = candidate.subParts.map { $0.lowercased() }
        guard spokenWords == targetWords else { continue }
      }
      scored.append((candidate, 1.0))
    }
    guard let best = pickUnambiguous(scored) else { return nil }
    guard
      !isProtectedBySaved(
        spoken: spoken, sliceIndices: sliceIndices, replacingWith: best,
        parsedSaved: parsedSaved, protectedTokenIndices: protectedTokenIndices,
        scratch: &scratch)
    else { return nil }
    return best
  }

  private func bestSingleWordMatch(
    _ token: Token,
    among candidates: [Candidate],
    parsedSaved: [SavedEntry],
    protectedTokenIndices: [Int: [SavedEntry]],
    tokenIndex: Int,
    scratch: inout WordCorrector.LevenshteinScratch
  ) -> Candidate? {
    var scored: [(candidate: Candidate, score: Double)] = []
    let tokenIsKnown = isKnownWord(token.stem)

    for candidate in candidates {
      if token.folded == candidate.joinedFolded {
        guard token.stem != candidate.shown else { continue }
        // Preserve user-level diacritics when the visible name has none.
        if Self.containsDiacritics(token.stem) && !candidate.hasDiacritics { continue }
        scored.append((candidate, 1.0))
        continue
      }

      // Hard protection: never overwrite an ordinary English word, calendar word, or distinct
      // known real first name (e.g. "Christina" vs "Christine", "will", "may", "june", "mark")
      // with a single-word fuzzy or phonetic screen match.
      guard ordinaryWords != nil, !tokenIsKnown else { continue }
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
        scored.append((candidate, max(wc, ph)))
      }
    }

    guard let best = pickUnambiguous(scored) else { return nil }
    guard
      !isProtectedBySaved(
        spoken: [token], sliceIndices: tokenIndex..<(tokenIndex + 1), replacingWith: best,
        parsedSaved: parsedSaved, protectedTokenIndices: protectedTokenIndices,
        scratch: &scratch)
    else { return nil }
    return best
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

  // MARK: - Saved-word precedence (macos-5772-saved-name-screen-write)

  private func isProtectedBySaved(
    spoken: [Token],
    sliceIndices: Range<Int>,
    replacingWith target: Candidate,
    parsedSaved: [SavedEntry],
    protectedTokenIndices: [Int: [SavedEntry]],
    scratch: inout WordCorrector.LevenshteinScratch
  ) -> Bool {
    guard !parsedSaved.isEmpty else { return false }

    // Check if any token in this span belongs to an overlapping saved phrase in the text
    // that is a different entry from `target`.
    for idx in sliceIndices {
      if let entries = protectedTokenIndices[idx] {
        for entry in entries where !isSameOrSubsetTarget(saved: entry, target: target) {
          return true
        }
      }
    }

    let spokenTokens = spoken.map(\.folded)
    let spokenJoined = spokenTokens.joined()
    for saved in parsedSaved {
      if isSameOrSubsetTarget(saved: saved, target: target) { continue }
      if spokenTokens == saved.tokens || spokenJoined == saved.joined { return true }
      if spokenTokens.count == saved.tokens.count {
        let allClose = zip(spoken, saved.rawTokens).allSatisfy { token, savedPart in
          let savedFolded = NameSound.plainAlnum(savedPart)
          if token.folded == savedFolded { return true }
          let wc = WordCorrector.score(
            WordCorrector.ScoringSurface(token.lower),
            WordCorrector.ScoringSurface(savedPart.lowercased()),
            scratch: &scratch)
          let ph = NameSound.similarity(token.stem, savedPart)
          return max(wc, ph) >= 0.90
        }
        if allClose { return true }
      }
    }
    return false
  }

  private func isSameOrSubsetTarget(saved: SavedEntry, target: Candidate) -> Bool {
    if saved.tokens == target.foldedSubParts
      || Self.isContiguousSubset(saved.tokens, of: target.foldedSubParts)
      || Self.isContiguousSubset(target.foldedSubParts, of: saved.tokens)
    {
      return !(saved.hasDiacritics && !target.hasDiacritics)
    }
    return false
  }

  private static func protectedTokenIndices(
    in tokens: [Token], savedEntries: [SavedEntry]
  ) -> [Int: [SavedEntry]] {
    guard !savedEntries.isEmpty else { return [:] }
    var map: [Int: [SavedEntry]] = [:]
    var scratch = WordCorrector.LevenshteinScratch()
    for entry in savedEntries where !entry.tokens.isEmpty {
      let count = entry.tokens.count
      guard count <= tokens.count else { continue }
      for start in 0...(tokens.count - count) {
        if count > 1, !isContiguousSpan(tokens, start: start, count: count) { continue }
        let matched = zip(tokens[start..<(start + count)], entry.rawTokens).allSatisfy {
          token, savedPart in
          let savedFolded = NameSound.plainAlnum(savedPart)
          if token.folded == savedFolded { return true }
          let wc = WordCorrector.score(
            WordCorrector.ScoringSurface(token.lower),
            WordCorrector.ScoringSurface(savedPart.lowercased()),
            scratch: &scratch)
          let ph = NameSound.similarity(token.stem, savedPart)
          return max(wc, ph) >= 0.90
        }
        if matched {
          for idx in start..<(start + count) {
            map[idx, default: []].append(entry)
          }
        }
      }
    }
    return map
  }

  // MARK: - Helpers & tokenization

  private func isKnownWord(_ word: String) -> Bool {
    let lower = word.lowercased()
    if InverseTextNormalizer.firstNames.contains(lower) { return true }
    if TextCleanup.englishCalendarWords.contains(lower) { return true }
    return ordinaryWords?.contains(lower) ?? false
  }

  private struct Candidate {
    let shown: String
    let spaceParts: [String]
    let subParts: [String]
    let foldedSubParts: [String]
    let joinedFolded: String
    let isMultiWord: Bool
    let hasInternalCapital: Bool
    let hasDiacritics: Bool

    init(_ shown: String) {
      self.shown = shown
      let spaceParts = shown.split(whereSeparator: \.isWhitespace).map(String.init)
      let subParts = shown.split(whereSeparator: { $0.isWhitespace || $0 == "-" }).map(String.init)
      self.spaceParts = spaceParts
      self.subParts = subParts
      self.foldedSubParts = subParts.map(NameSound.plainAlnum).filter { !$0.isEmpty }
      self.joinedFolded = foldedSubParts.joined()
      self.isMultiWord = spaceParts.count >= 2
      self.hasInternalCapital = !isMultiWord && shown.dropFirst().contains(where: \.isUppercase)
      self.hasDiacritics = NearbyNameMatcher.containsDiacritics(shown)
    }
  }

  private struct SavedEntry {
    let rawTokens: [String]
    let tokens: [String]
    let joined: String
    let hasDiacritics: Bool

    init?(_ saved: String) {
      let rawTokens = saved.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(
        String.init)
      let tokens = rawTokens.map(NameSound.plainAlnum).filter { !$0.isEmpty }
      guard !tokens.isEmpty else { return nil }
      self.rawTokens = rawTokens
      self.tokens = tokens
      self.joined = tokens.joined()
      self.hasDiacritics = NearbyNameMatcher.containsDiacritics(saved)
    }
  }

  private struct Token {
    let stem: String
    let possessiveSuffix: String
    let coreRange: Range<String.Index>
    let folded: String
    let lower: String
    let breaksBefore: Bool
    let endsPhrase: Bool
  }

  private static func isContiguousSpan(_ tokens: [Token], start: Int, count: Int) -> Bool {
    guard count >= 2 else { return true }
    for idx in start..<(start + count - 1) {
      if tokens[idx].endsPhrase || !tokens[idx].possessiveSuffix.isEmpty { return false }
      if tokens[idx + 1].breaksBefore { return false }
    }
    return true
  }

  private static func tokenize(_ text: String) -> [Token] {
    var tokens: [Token] = []
    var cursor = text.startIndex
    while cursor < text.endIndex {
      let wsEnd = text[cursor...].firstIndex(where: { !$0.isWhitespace }) ?? text.endIndex
      let hasNewlineBreak =
        cursor < wsEnd && text[cursor..<wsEnd].contains(where: \.isNewline)
      if hasNewlineBreak, let last = tokens.indices.last {
        let prev = tokens[last]
        tokens[last] = Token(
          stem: prev.stem, possessiveSuffix: prev.possessiveSuffix, coreRange: prev.coreRange,
          folded: prev.folded, lower: prev.lower, breaksBefore: prev.breaksBefore,
          endsPhrase: true)
      }
      cursor = wsEnd
      guard cursor < text.endIndex else { break }

      let pieceEnd = text[cursor...].firstIndex(where: \.isWhitespace) ?? text.endIndex
      var lower = cursor
      var upper = pieceEnd
      var hadLeadingMark = hasNewlineBreak
      while lower < upper, !isCoreEdge(text[lower]) {
        hadLeadingMark = true
        lower = text.index(after: lower)
      }
      var hadTrailingMark = false
      while upper > lower, !isCoreEdge(text[text.index(before: upper)]) {
        hadTrailingMark = true
        upper = text.index(before: upper)
      }
      if lower < upper {
        let raw = String(text[lower..<upper])
        var stem = raw
        var possessiveSuffix = ""
        for suffix in ["'s", "’s", "'S", "’S"]
        where raw.hasSuffix(suffix) && raw.count > suffix.count {
          stem = String(raw.dropLast(suffix.count))
          possessiveSuffix = suffix
          break
        }
        let folded = NameSound.plainAlnum(stem)
        if !folded.isEmpty {
          tokens.append(
            Token(
              stem: stem,
              possessiveSuffix: possessiveSuffix,
              coreRange: lower..<upper,
              folded: folded,
              lower: stem.lowercased(),
              breaksBefore: hadLeadingMark,
              endsPhrase: hadTrailingMark))
        }
      }
      cursor = pieceEnd
    }
    return tokens
  }

  private static func isCoreEdge(_ character: Character) -> Bool {
    character.isLetter || character.isNumber
  }

  private static func containsDiacritics(_ text: String) -> Bool {
    text.folding(options: .diacriticInsensitive, locale: nil) != text
  }

  private static func isContiguousSubset(_ needle: [String], of haystack: [String]) -> Bool {
    guard !needle.isEmpty, needle.count < haystack.count else { return false }
    for start in 0...(haystack.count - needle.count) {
      if Array(haystack[start..<(start + needle.count)]) == needle { return true }
    }
    return false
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
      case "c": put(next == "e" || next == "i" || next == "y" ? "s" : "k", 1)
      case "q": put("k", 1)
      case "x":
        put("k", 0)
        put("s", 1)
      case "g": put(next == "e" || next == "i" || next == "y" ? "J" : "g", 1)
      case "j": put("J", 1)
      default: put(ch, 1)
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
