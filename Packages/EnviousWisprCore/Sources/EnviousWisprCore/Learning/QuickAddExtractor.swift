import Foundation

/// A word and any spoken mishearings extracted from dictation or corrected text.
public struct QuickAddCandidate: Equatable, Hashable, Sendable {
  public let word: String
  public let heardAs: [String]

  public init(word: String, heardAs: [String] = []) {
    self.word = word
    self.heardAs = heardAs
  }
}

/// Extracts and ranks dictionary candidates from optional heard text, current text, and existing
/// dictionary records.
public struct QuickAddExtractor: Sendable {
  private static let stopwords: Set<String> = [
    "about", "above", "after", "again", "against", "also", "and", "are", "because", "been",
    "before", "being", "below", "between", "both", "but", "can", "could", "did", "does",
    "doing", "done", "down", "during", "each", "either", "else", "even", "ever", "every",
    "few", "first", "for", "from", "further", "had", "has", "have", "having", "her", "here",
    "hers", "herself", "him", "himself", "his", "how", "however", "into", "just", "more",
    "most", "much", "must", "myself", "neither", "never", "nor", "not", "now", "off", "often",
    "once", "only", "onto", "other", "others", "our", "ours", "ourselves", "out", "over", "own",
    "same", "she", "should", "some", "someone", "something", "such", "than", "that", "the",
    "their", "them", "then", "there", "these", "they", "this", "those", "through", "too",
    "under", "until", "upon", "very", "want", "was", "way", "well", "were", "what", "when",
    "where", "which", "while", "who", "whom", "whose", "why", "will", "with", "would", "you",
    "your", "yours", "yourself",
  ]

  private static let outerTrimSet = CharacterSet.punctuationCharacters
    .union(.symbols)
    .union(.whitespacesAndNewlines)

  public let heard: String?
  public let current: String
  public let existing: [CustomWordRecord]

  public init(heard: String?, current: String, existing: [CustomWordRecord] = []) {
    self.heard = heard
    self.current = current
    self.existing = existing
  }

  public static func extract(
    heard: String?,
    current: String,
    existing: [CustomWordRecord] = []
  ) -> [QuickAddCandidate] {
    QuickAddExtractor(heard: heard, current: current, existing: existing).extract()
  }

  public func extract() -> [QuickAddCandidate] {
    let normalizedCurrent = Self.collapseWhitespace(current)
    guard !normalizedCurrent.isEmpty else { return [] }

    let normalizedHeard = heard.map(Self.collapseWhitespace)
    let hasDiff = normalizedHeard.map { !$0.isEmpty && $0 != normalizedCurrent } ?? false

    var orderedKeys: [String] = []
    var wordsByKey: [String: String] = [:]
    var aliasesByKey: [String: [String]] = [:]
    var tiersByKey: [String: Int] = [:]

    func appendCandidate(word: String, heardAs: [String], tier: Int) {
      let key = word.lowercased()
      if wordsByKey[key] == nil {
        orderedKeys.append(key)
        wordsByKey[key] = word
        aliasesByKey[key] = []
        tiersByKey[key] = tier
      } else if let existingTier = tiersByKey[key], tier < existingTier {
        tiersByKey[key] = tier
      }

      var existingAliases = Set((aliasesByKey[key] ?? []).map { $0.lowercased() })
      existingAliases.insert(key)
      for rawAlias in heardAs {
        let cleanedAlias = Self.cleanPhrase(rawAlias)
        guard Self.isValidPhrase(cleanedAlias) else { continue }
        let aliasKey = cleanedAlias.lowercased()
        guard existingAliases.insert(aliasKey).inserted else { continue }
        aliasesByKey[key, default: []].append(cleanedAlias)
      }
    }

    if hasDiff, let normalizedHeard {
      let finding = CorrectionFinder(dictated: normalizedHeard, before: "", after: "")
        .find(in: normalizedCurrent)
      for correction in finding.corrections {
        let cleanWord = Self.cleanPhrase(correction.right)
        guard Self.isValidCandidateWord(cleanWord) else { continue }
        let cleanHeard = Self.cleanPhrase(correction.heard)
        let hasDistinctAlias =
          Self.isValidPhrase(cleanHeard)
          && cleanHeard.caseInsensitiveCompare(cleanWord) != .orderedSame
        appendCandidate(
          word: cleanWord,
          heardAs: hasDistinctAlias ? [cleanHeard] : [],
          tier: hasDistinctAlias ? 0 : 1
        )
      }
    }

    for token in Self.extractFallbackTokens(from: normalizedCurrent) {
      appendCandidate(word: token.word, heardAs: [], tier: token.tier)
    }

    let existingByKey = Dictionary(
      existing.map { ($0.word.lowercased(), $0) },
      uniquingKeysWith: { first, _ in first }
    )

    let rankedKeys = orderedKeys.enumerated().sorted { lhs, rhs in
      let lhsTier = tiersByKey[lhs.element] ?? Int.max
      let rhsTier = tiersByKey[rhs.element] ?? Int.max
      if lhsTier != rhsTier {
        return lhsTier < rhsTier
      }
      return lhs.offset < rhs.offset
    }.map(\.element)

    var results: [QuickAddCandidate] = []
    for key in rankedKeys {
      guard let word = wordsByKey[key] else { continue }
      let aliases = aliasesByKey[key] ?? []

      if let existingRecord = existingByKey[key] {
        let savedAliases = Set(existingRecord.aliases.map { $0.lowercased() })
        let newAliases = aliases.filter { !savedAliases.contains($0.lowercased()) }
        guard !newAliases.isEmpty else { continue }
        results.append(QuickAddCandidate(word: word, heardAs: newAliases))
      } else {
        results.append(QuickAddCandidate(word: word, heardAs: aliases))
      }
    }

    return results
  }

  // MARK: - Tokenization & Filtering

  private struct FallbackToken {
    let word: String
    let tier: Int
  }

  private static func extractFallbackTokens(from text: String) -> [FallbackToken] {
    let ordinary = OrdinaryEnglishWords.shared
    let rawPieces = text.split { $0.isWhitespace || $0 == "/" }
    var tokens: [FallbackToken] = []

    for piece in rawPieces {
      let cleaned = stripPossessive(cleanPhrase(String(piece)))
      guard isValidCandidateWord(cleaned) else { continue }

      let hasInternalUpper = cleaned.dropFirst().contains(where: \.isUppercase)
      let hasLetterAndDigit =
        cleaned.contains(where: \.isLetter) && cleaned.contains(where: \.isNumber)
      if hasInternalUpper || hasLetterAndDigit {
        tokens.append(FallbackToken(word: cleaned, tier: 2))
        continue
      }

      if let ordinary {
        if cleaned.contains("-") {
          let parts = cleaned.split(separator: "-").map(String.init)
          if !parts.isEmpty,
            parts.allSatisfy({ part in
              ordinary.contains(part) && !part.dropFirst().contains(where: \.isUppercase)
            })
          {
            continue
          }
        }
        guard !ordinary.contains(cleaned) else { continue }
      } else {
        guard cleaned.first?.isUppercase == true else { continue }
      }

      let tier = cleaned.first?.isUppercase == true ? 3 : 4
      tokens.append(FallbackToken(word: cleaned, tier: tier))
    }

    return tokens
  }

  private static func cleanPhrase(_ text: String) -> String {
    let collapsed = collapseWhitespace(text)
    return collapsed.trimmingCharacters(in: outerTrimSet)
  }

  private static func stripPossessive(_ word: String) -> String {
    for suffix in ["'s", "'S", "\u{2019}s", "\u{2019}S"] where word.hasSuffix(suffix) {
      let stem = String(word.dropLast(suffix.count))
      if stem.count >= 2 {
        return stem
      }
    }
    return word
  }

  private static func collapseWhitespace(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  private static func isValidPhrase(_ text: String) -> Bool {
    guard text.count > 1, text.contains(where: \.isLetter) else { return false }
    let lower = text.lowercased()
    return !stopwords.contains(lower) && !TextCleanup.englishCalendarWords.contains(lower)
  }

  private static func isValidCandidateWord(_ text: String) -> Bool {
    guard isValidPhrase(text) else { return false }
    let parts = text.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
    return !parts.contains(where: { TextCleanup.englishCalendarWords.contains($0) })
  }
}
