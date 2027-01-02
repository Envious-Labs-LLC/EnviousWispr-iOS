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
  private struct Entry {
    var word: String
    var tier: Int
    var heardAs: [String]
  }

  private static let stopwords: Set<String> = [
    "about", "above", "after", "again", "against", "also", "an", "and", "are", "as", "at", "be",
    "because", "been", "before", "being", "below", "between", "both", "but", "by", "can",
    "could", "did", "do", "does", "doing", "done", "down", "during", "each", "either", "else",
    "even", "ever", "every", "few", "first", "for", "from", "further", "go", "had", "has",
    "have", "having", "he", "her", "here", "hers", "herself", "him", "himself", "his", "how",
    "however", "if", "in", "into", "is", "it", "its", "itself", "just", "me", "more", "most",
    "much", "must", "my", "myself", "neither", "never", "no", "nor", "not", "now", "of", "off",
    "often", "ok", "on", "once", "only", "onto", "or", "other", "others", "our", "ours",
    "ourselves", "out", "over", "own", "same", "she", "should", "so", "some", "someone",
    "something", "such", "than", "that", "the", "their", "them", "then", "there", "these",
    "they", "this", "those", "through", "to", "too", "under", "until", "up", "upon", "us",
    "very", "want", "was", "way", "we", "well", "were", "what", "when", "where", "which",
    "while", "who", "whom", "whose", "why", "will", "with", "would", "you", "your", "yours",
    "yourself",
  ]

  private static let webTLDs: Set<String> = [
    "ai", "app", "biz", "ca", "cloud", "co", "com", "de", "dev", "edu", "fr", "gov", "info",
    "io", "jp", "me", "net", "online", "org", "site", "store", "tech", "tv", "uk", "us", "xyz",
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
    var entriesByKey: [String: Entry] = [:]
    var coveredMultiWordComponents: Set<String> = []

    for record in existing {
      let cleanExistingWord = Self.cleanPhrase(record.word)
      let components = Self.componentTokens(of: cleanExistingWord)
      if components.count > 1 {
        for component in components {
          coveredMultiWordComponents.insert(component.lowercased())
        }
      }
    }

    func appendCandidate(word: String, heardAs: [String], tier: Int) {
      let key = word.lowercased()

      func appendAliases(into target: inout [String]) {
        var existingAliases = Set(target.map { $0.lowercased() })
        existingAliases.insert(key)
        for rawAlias in heardAs {
          let cleanedAlias = Self.cleanPhrase(rawAlias)
          guard Self.isValidPhrase(cleanedAlias) else { continue }
          let aliasKey = cleanedAlias.lowercased()
          guard existingAliases.insert(aliasKey).inserted else { continue }
          target.append(cleanedAlias)
        }
      }

      if var existingEntry = entriesByKey[key] {
        if tier < existingEntry.tier {
          existingEntry.word = word
          existingEntry.tier = tier
        }
        appendAliases(into: &existingEntry.heardAs)
        entriesByKey[key] = existingEntry
      } else {
        var normalizedAliases: [String] = []
        appendAliases(into: &normalizedAliases)
        orderedKeys.append(key)
        entriesByKey[key] = Entry(word: word, tier: tier, heardAs: normalizedAliases)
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
        let components = Self.componentTokens(of: cleanWord)
        if components.count > 1 {
          for component in components {
            coveredMultiWordComponents.insert(component.lowercased())
          }
        }
      }
    }

    for token in Self.extractFallbackTokens(
      from: normalizedCurrent,
      excludingComponents: coveredMultiWordComponents
    ) {
      appendCandidate(word: token.word, heardAs: [], tier: token.tier)
    }

    var existingByKey: [String: CustomWordRecord] = [:]
    var existingAliasKeys: Set<String> = []
    for record in existing {
      let wordKey = Self.cleanPhrase(record.word).lowercased()
      if !wordKey.isEmpty, existingByKey[wordKey] == nil {
        existingByKey[wordKey] = record
      }
      for alias in record.aliases {
        let aliasKey = Self.cleanPhrase(alias).lowercased()
        if !aliasKey.isEmpty {
          existingAliasKeys.insert(aliasKey)
        }
      }
    }

    let rankedKeys = orderedKeys.enumerated().sorted { lhs, rhs in
      let lhsTier = entriesByKey[lhs.element]?.tier ?? Int.max
      let rhsTier = entriesByKey[rhs.element]?.tier ?? Int.max
      if lhsTier != rhsTier {
        return lhsTier < rhsTier
      }
      return lhs.offset < rhs.offset
    }.map(\.element)

    var results: [QuickAddCandidate] = []
    for key in rankedKeys {
      guard let entry = entriesByKey[key] else { continue }

      if let existingRecord = existingByKey[key] {
        let savedAliases = Set(
          existingRecord.aliases
            .map { Self.cleanPhrase($0).lowercased() }
            .filter { !$0.isEmpty }
        )
        let newAliases = entry.heardAs.filter { !savedAliases.contains($0.lowercased()) }
        guard !newAliases.isEmpty else { continue }
        results.append(QuickAddCandidate(word: entry.word, heardAs: newAliases))
      } else if existingAliasKeys.contains(key), entry.heardAs.isEmpty {
        continue
      } else {
        results.append(QuickAddCandidate(word: entry.word, heardAs: entry.heardAs))
      }
    }

    return results
  }

  // MARK: - Tokenization & Filtering

  private struct FallbackToken {
    let word: String
    let tier: Int
  }

  private static func extractFallbackTokens(
    from text: String,
    excludingComponents coveredComponents: Set<String>
  ) -> [FallbackToken] {
    let ordinary = OrdinaryEnglishWords.shared
    let whitespacePieces = text.split(whereSeparator: \.isWhitespace)
    var tokens: [FallbackToken] = []

    for rawPiece in whitespacePieces {
      let trimmedOuter = cleanPhrase(String(rawPiece))
      guard !trimmedOuter.isEmpty, !looksLikeURLOrEmailOrDomain(trimmedOuter) else { continue }

      let subPieces = String(rawPiece).split {
        $0 == "/" || $0 == "," || $0 == "\u{2013}" || $0 == "\u{2014}"
      }
      for subPiece in subPieces {
        let cleaned = stripPossessive(cleanPhrase(String(subPiece)))
        guard isValidCandidateWord(cleaned),
          !looksLikeURLOrEmailOrDomain(cleaned),
          !coveredComponents.contains(cleaned.lowercased())
        else { continue }

        let hasMixedCase =
          cleaned.contains(where: \.isLowercase)
          && cleaned.dropFirst().contains(where: \.isUppercase)
        let hasLetterAndDigit =
          cleaned.contains(where: \.isLetter) && cleaned.contains(where: \.isNumber)
        if hasMixedCase || hasLetterAndDigit {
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

        let isAllCapsAcronym =
          cleaned.count >= 2 && cleaned.allSatisfy { !$0.isLetter || $0.isUppercase }
        let tier = isAllCapsAcronym ? 2 : (cleaned.first?.isUppercase == true ? 3 : 4)
        tokens.append(FallbackToken(word: cleaned, tier: tier))
      }
    }

    return tokens
  }

  private static func looksLikeURLOrEmailOrDomain(_ token: String) -> Bool {
    let lower = token.lowercased()
    if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("http:")
      || lower.hasPrefix("https:") || lower.hasPrefix("ftp://") || lower.hasPrefix("mailto:")
      || lower.hasPrefix("www.") || lower.contains("://") || lower.contains("@")
    {
      return true
    }

    let host = lower.split(separator: "/", maxSplits: 1).first.map(String.init) ?? lower
    let hostWithoutPort = host.split(separator: ":", maxSplits: 1).first.map(String.init) ?? host
    let labels = hostWithoutPort.split(separator: ".", omittingEmptySubsequences: false)
    guard labels.count >= 2,
      labels.allSatisfy({ label in
        !label.isEmpty
          && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
      }),
      let tld = labels.last.map(String.init)
    else {
      return false
    }
    return webTLDs.contains(tld)
  }

  private static func componentTokens(of phrase: String) -> [String] {
    phrase
      .split { $0.isWhitespace || $0 == "/" || $0 == "," || $0 == "\u{2013}" || $0 == "\u{2014}" }
      .map { stripPossessive(cleanPhrase(String($0))) }
      .filter { !$0.isEmpty }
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
