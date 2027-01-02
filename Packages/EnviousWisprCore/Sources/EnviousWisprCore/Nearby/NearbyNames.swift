import Foundation

/// The names already written around the cursor, so that dictated words spell them the same way.
/// What is read lives only as long as the call: it is never saved, logged or sent.
enum NearbyNames {
  /// The nearest ones count; a long box does not make a long list.
  private static let most = 30
  private static let shortest = 3
  private static let maxSpanWords = 3

  /// Surname particles allowed to lead or join a capitalized multi-word name when paired with a
  /// non-ordinary, non-calendar proper component (e.g. `"Van Rossum"`, `"De La Cruz"`).
  private static let surnameParticles: Set<String> = [
    "al", "bin", "da", "de", "del", "den", "der", "di", "du", "el", "ibn", "la", "le", "mac",
    "mc", "san", "santa", "st", "ten", "ter", "van", "von",
  ]

  /// Capitalized sentence-openers, greetings, determiners, connectors, titles, verbs, and time
  /// adverbs that are never part of a person or entity name span.
  private static let nonNameWords: Set<String> = [
    "a", "an", "and", "another", "any", "are", "as", "ask", "at", "be", "because", "been",
    "before", "being", "both", "but", "by", "call", "can", "check", "could", "create", "dear",
    "delete", "did", "do", "doctor", "does", "dr", "each", "edit", "every", "find", "for", "from",
    "get", "give", "had", "has", "have", "hello", "her", "here", "hey", "hi", "his", "hiya", "how",
    "if", "in", "into", "is", "its", "keep", "let", "look", "madam", "make", "many", "may",
    "message", "might", "miss", "misses", "missus", "mister", "more", "most", "mr", "mrs", "ms",
    "must", "my", "no", "not", "now", "of", "ok", "okay", "on", "one", "only", "open", "or", "our",
    "please", "prof", "professor", "put", "read", "run", "say", "see", "send", "several", "should",
    "show", "sir", "so", "some", "start", "stop", "such", "take", "tell", "than", "thank",
    "thanks", "that", "the", "their", "then", "there", "these", "this", "those", "three", "through",
    "to", "today", "tomorrow", "try", "two", "until", "update", "use", "via", "visit", "was", "we",
    "well", "were", "what", "when", "where", "which", "while", "who", "whose", "why", "will",
    "with", "without", "would", "write", "yes", "yesterday", "you", "your",
  ]

  /// `parts` in the order of their nearness to the cursor; each is read from its end.
  static func pick(from parts: [String], ordinaryWords: OrdinaryEnglishWords?) -> [String] {
    // Without the list there is no telling a name from a word that starts a sentence.
    guard let ordinaryWords else { return [] }
    var names: [String] = []
    var seen: Set<String> = []

    func appendUnique(_ candidate: String) -> Bool {
      guard seen.insert(candidate.lowercased()).inserted else { return false }
      names.append(candidate)
      return names.count == most
    }

    for part in parts {
      for line in part.split(whereSeparator: \.isNewline).reversed() {
        let extracted = extractNames(from: line, ordinaryWords: ordinaryWords)
        for candidate in extracted.reversed() {
          if appendUnique(candidate) { return names }
        }
      }
    }
    return names
  }

  private struct Token {
    let text: String
    let breaksBefore: Bool
    let endsPhrase: Bool
  }

  private static func extractNames(
    from line: Substring, ordinaryWords: OrdinaryEnglishWords
  ) -> [String] {
    let tokens = tokenize(line)
    guard !tokens.isEmpty else { return [] }
    var out: [String] = []

    // Collect contiguous capitalized runs, then emit multi-word spans and standalone proper names
    // in left-to-right order (reversed by caller so nearest-to-cursor comes first).
    var run: [Token] = []

    func flushRun() {
      defer { run.removeAll(keepingCapacity: true) }
      guard !run.isEmpty else { return }

      // Emit standalone non-ordinary single tokens first, and trim leading/trailing non-name
      // ordinary components before checking for multi-word spans.
      var trimmed = run
      while let first = trimmed.first,
        !isNonOrdinaryProper(first.text, ordinaryWords),
        !canLeadSpanIfOrdinary(first.text)
      {
        trimmed.removeFirst()
      }
      while let last = trimmed.last,
        !isNonOrdinaryProper(last.text, ordinaryWords),
        !canFollowSpanIfOrdinary(last.text)
      {
        trimmed.removeLast()
      }

      if trimmed.count >= 2,
        trimmed.contains(where: { isNonOrdinaryProper($0.text, ordinaryWords) })
      {
        if trimmed.count <= maxSpanWords {
          for token in trimmed where isStandaloneProper(token.text, ordinaryWords) {
            out.append(token.text)
          }
          out.append(trimmed.map(\.text).joined(separator: " "))
        } else {
          for token in trimmed where isStandaloneProper(token.text, ordinaryWords) {
            out.append(token.text)
          }
          // Slide 2-word and 3-word windows across longer runs.
          for start in trimmed.indices {
            for length in 2...maxSpanWords where start + length <= trimmed.count {
              let slice = trimmed[start..<(start + length)]
              guard let first = slice.first, let last = slice.last,
                isNonOrdinaryProper(first.text, ordinaryWords)
                  || canLeadSpanIfOrdinary(first.text),
                isNonOrdinaryProper(last.text, ordinaryWords)
                  || canFollowSpanIfOrdinary(last.text),
                slice.contains(where: { isNonOrdinaryProper($0.text, ordinaryWords) })
              else { continue }
              out.append(slice.map(\.text).joined(separator: " "))
            }
          }
        }
      } else {
        for token in run where isStandaloneProper(token.text, ordinaryWords) {
          out.append(token.text)
        }
      }
    }

    for token in tokens {
      if token.breaksBefore {
        flushRun()
      }
      let lower = token.text.lowercased()
      let isStrictNonName = nonNameWords.contains(lower) && !canLeadSpanIfOrdinary(token.text)
      if !hasProperShape(token.text) || isStrictNonName {
        flushRun()
        continue
      }
      run.append(token)
      if token.endsPhrase {
        flushRun()
      }
    }
    flushRun()

    return out
  }

  private static func tokenize(_ line: Substring) -> [Token] {
    var tokens: [Token] = []
    var nextBreaksBefore = false
    for chunk in line.split(whereSeparator: \.isWhitespace) {
      // Addresses and links are not names, and break any adjacent multi-word span.
      if chunk.contains("@") || chunk.contains("://") || chunk.lowercased().contains("www.") {
        if let last = tokens.indices.last {
          tokens[last] = Token(
            text: tokens[last].text, breaksBefore: tokens[last].breaksBefore, endsPhrase: true)
        }
        nextBreaksBefore = true
        continue
      }

      // Split on characters that cannot appear inside a name token (preserving internal `-`, `'`,
      // `’` when flanked by letters/numbers, e.g. `"Jean-Luc"`, `"O'Brien"`).
      let rawSlices = splitChunk(chunk)
      if rawSlices.isEmpty {
        // Standalone punctuation chunks ("/", "-", etc.) end any preceding span.
        if let last = tokens.indices.last {
          tokens[last] = Token(
            text: tokens[last].text, breaksBefore: tokens[last].breaksBefore, endsPhrase: true)
        }
        nextBreaksBefore = true
        continue
      }

      var appendedInChunk = false
      for (index, slice) in rawSlices.enumerated() {
        var word = String(slice.text)
        for possessive in ["'s", "’s", "'S", "’S"] where word.hasSuffix(possessive) {
          word = String(word.dropLast(possessive.count))
        }
        word = word.trimmingCharacters(in: CharacterSet(charactersIn: "-'’"))
        guard !word.isEmpty else { continue }
        let breaksBefore = nextBreaksBefore || index > 0 || slice.hadLeadingMark
        let endsPhrase = index + 1 < rawSlices.count || slice.hadTrailingMark
        tokens.append(Token(text: word, breaksBefore: breaksBefore, endsPhrase: endsPhrase))
        nextBreaksBefore = false
        appendedInChunk = true
      }
      if !appendedInChunk {
        if let last = tokens.indices.last {
          tokens[last] = Token(
            text: tokens[last].text, breaksBefore: tokens[last].breaksBefore, endsPhrase: true)
        }
        nextBreaksBefore = true
      }
    }
    return tokens
  }

  private struct ChunkSlice {
    let text: Substring
    let hadLeadingMark: Bool
    let hadTrailingMark: Bool
  }

  private static func splitChunk(_ chunk: Substring) -> [ChunkSlice] {
    var slices: [ChunkSlice] = []
    let chars = Array(chunk.indices)
    var i = 0
    var hadLeadingGap = false

    func isCore(_ idx: Int) -> Bool {
      let c = chunk[chars[idx]]
      if c.isLetter || c.isNumber { return true }
      if c == "-" || c == "'" || c == "’" {
        guard idx > 0, idx + 1 < chars.count else { return false }
        let prev = chunk[chars[idx - 1]]
        let next = chunk[chars[idx + 1]]
        return (prev.isLetter || prev.isNumber) && (next.isLetter || next.isNumber)
      }
      return false
    }

    while i < chars.count {
      while i < chars.count, !isCore(i) {
        hadLeadingGap = true
        i += 1
      }
      guard i < chars.count else { break }
      let start = i
      while i < chars.count, isCore(i) {
        i += 1
      }
      let endIdx = i < chars.count ? chars[i] : chunk.endIndex
      let hadTrailingMark = i < chars.count
      slices.append(
        ChunkSlice(
          text: chunk[chars[start]..<endIdx],
          hadLeadingMark: hadLeadingGap,
          hadTrailingMark: hadTrailingMark))
      hadLeadingGap = hadTrailingMark
    }
    return slices
  }

  private static func hasProperShape(_ word: String) -> Bool {
    guard word.count >= 2, let first = word.first, first.isLetter,
      word.contains(where: \.isLowercase), word.contains(where: \.isUppercase)
    else { return false }
    return true
  }

  private static func hasInternalUppercaseBrand(_ word: String) -> Bool {
    guard word.dropFirst().contains(where: \.isUppercase) else { return false }
    // Hyphenated Title-Case like "Self-Aware" has uppercase after '-' rather than camelCase brand.
    if word.contains("-") {
      return word.split(separator: "-").contains { segment in
        segment.dropFirst().contains(where: \.isUppercase)
      }
    }
    return true
  }

  private static func isOrdinaryWord(_ word: String, _ ordinaryWords: OrdinaryEnglishWords) -> Bool
  {
    let lower = word.lowercased()
    if ordinaryWords.contains(lower) { return true }
    if NearbyNameMatcher.isEnglishContraction(lower, ordinaryWords: ordinaryWords) { return true }
    if word.contains("-") {
      let parts = word.split(separator: "-").map(String.init)
      return !parts.isEmpty && parts.allSatisfy { ordinaryWords.contains($0.lowercased()) }
    }
    return false
  }

  private static func isNonOrdinaryProper(_ word: String, _ ordinaryWords: OrdinaryEnglishWords)
    -> Bool
  {
    guard hasProperShape(word) else { return false }
    let lower = word.lowercased()
    guard !TextCleanup.englishCalendarWords.contains(lower) else { return false }
    if hasInternalUppercaseBrand(word) { return true }
    return !isOrdinaryWord(word, ordinaryWords)
  }

  private static func isStandaloneProper(_ word: String, _ ordinaryWords: OrdinaryEnglishWords)
    -> Bool
  {
    guard word.count >= shortest else { return false }
    return isNonOrdinaryProper(word, ordinaryWords)
  }

  private static func canLeadSpanIfOrdinary(_ word: String) -> Bool {
    let lower = word.lowercased()
    return InverseTextNormalizer.firstNames.contains(lower) || surnameParticles.contains(lower)
  }

  private static func canFollowSpanIfOrdinary(_ word: String) -> Bool {
    let lower = word.lowercased()
    return !TextCleanup.englishCalendarWords.contains(lower) && !nonNameWords.contains(lower)
  }
}
