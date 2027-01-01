import Foundation
import NaturalLanguage

/// Decides whether a dictation that continues a sentence may lowercase its leading capital across
/// the twelve supported casing languages, keeping names, German nouns, polite address forms,
/// acronyms, and user spellings intact. Every doubt keeps the capital.
public enum ContinuationCasing {
  public typealias OrdinaryWordOracle = @Sendable (_ word: String, _ language: String) -> Bool

  public static let supportedLanguages: Set<String> = [
    "da", "de", "en", "es", "fi", "fr", "it", "nl", "pt", "ru", "sv", "tr",
  ]

  static let keepCapitalFrom = 0.02

  private static let edgePunctuation: Set<Character> = [".", "!", "?", ",", ";", ":"]
  private static let maxTaggerContextCharacters = 120
  private static let nameTags: Set<NLTag> = [.personalName, .placeName, .organizationName]
  private static let politeForms: [String: Set<String>] = [
    "de": ["sie", "ihr", "ihnen", "ihre", "ihrer", "ihres", "ihrem", "ihren"],
    "sv": ["ni", "er", "ert", "era"],
  ]

  private struct CapabilityProfile {
    let requiresNameType: Bool
    let requiresLexicalClass: Bool

    static func forLanguage(_ baseCode: String) -> CapabilityProfile {
      switch baseCode {
      case "de":
        return CapabilityProfile(requiresNameType: true, requiresLexicalClass: true)
      case "fr", "it":
        return CapabilityProfile(requiresNameType: true, requiresLexicalClass: false)
      default:
        return CapabilityProfile(requiresNameType: false, requiresLexicalClass: false)
      }
    }
  }

  /// Normalizes hyphen and underscore BCP-47 tags to one of `supportedLanguages`, or `nil` when
  /// missing or unsupported.
  public static func normalizeLanguage(_ raw: String?) -> String? {
    guard let base = LanguageNormalizer.baseCode(raw), supportedLanguages.contains(base) else {
      return nil
    }
    return base
  }

  /// Extracts the lowercased lookup word for a non-English continuation candidate when structural
  /// and polite-form guards permit checking the system dictionary on `@MainActor`.
  public static func ordinaryWordQuery(for words: String, language: String?) -> String? {
    guard let baseCode = normalizeLanguage(language), baseCode != "en" else { return nil }
    let stripped = words.drop(while: \.isWhitespace)
    guard let candidate = candidateToken(in: stripped, baseCode: baseCode) else { return nil }
    let lower = candidate.bare.lowercased(with: Locale(identifier: baseCode))
      .replacingOccurrences(of: "\u{2019}", with: "'")
    if let polite = politeForms[baseCode], polite.contains(lower) { return nil }
    return lower
  }

  /// Returns `words` with its opening capital lowered if safe to continue `before`, or `nil` when
  /// the existing capital must stay.
  static func loweredContinuation(
    _ words: String,
    before: String,
    spellings: [String],
    language: String?,
    ordinaryWordOracle: OrdinaryWordOracle?
  ) -> String? {
    guard let baseCode = normalizeLanguage(language) else { return nil }
    if baseCode == "en" {
      guard mayLowerEnglish(words, before: before, spellings: spellings), let first = words.first
      else { return nil }
      return first.lowercased() + words.dropFirst()
    }

    let leadingWhitespace = words.prefix(while: \.isWhitespace)
    let stripped = words.dropFirst(leadingWhitespace.count)
    guard let candidate = candidateToken(in: stripped, baseCode: baseCode) else { return nil }
    guard !spellings.contains(where: { starts(stripped, withWhole: $0) }) else { return nil }

    let locale = Locale(identifier: baseCode)
    let lower = candidate.bare.lowercased(with: locale)
      .replacingOccurrences(of: "\u{2019}", with: "'")
    if let polite = politeForms[baseCode], polite.contains(lower) { return nil }

    guard let ordinaryWordOracle, ordinaryWordOracle(lower, baseCode) else { return nil }

    guard !isProtectedByNLTagger(before: before, stripped: stripped, baseCode: baseCode) else {
      return nil
    }

    let loweredHead: String
    let remainderStart: Substring.Index
    if candidate.opensWithDutchIJ {
      loweredHead = "ij"
      remainderStart = stripped.index(stripped.startIndex, offsetBy: 2)
    } else {
      loweredHead = String(stripped.prefix(1)).lowercased(with: locale)
      remainderStart = stripped.index(after: stripped.startIndex)
    }
    return String(leadingWhitespace) + loweredHead + String(stripped[remainderStart...])
  }

  /// "The Who are" starts with "The Who"; "Storefront" does not start with "Store".
  static func starts(_ words: some StringProtocol, withWhole spelling: String) -> Bool {
    guard !spelling.isEmpty, words.hasPrefix(spelling) else { return false }
    let next = words.dropFirst(spelling.count).first
    return next.map { !$0.isLetter && !$0.isNumber } ?? true
  }

  private struct CandidateToken {
    let bare: String
    let opensWithDutchIJ: Bool
  }

  private static func candidateToken(
    in stripped: Substring, baseCode: String
  ) -> CandidateToken? {
    guard stripped.first?.isUppercase == true else { return nil }
    let first = stripped.prefix { !$0.isWhitespace }
    let bare = trimTrailingEdgePunctuation(first)
    guard bare.first?.isUppercase == true else { return nil }
    let opensWithDutchIJ = isDutchIJDigraph(bare, baseCode: baseCode)
    guard !bare.dropFirst().contains(where: \.isUppercase) || opensWithDutchIJ else { return nil }
    guard !bare.contains(where: \.isNumber) else { return nil }
    return CandidateToken(bare: bare, opensWithDutchIJ: opensWithDutchIJ)
  }

  private static func trimTrailingEdgePunctuation(_ token: Substring) -> String {
    var end = token.endIndex
    while end > token.startIndex {
      let prev = token.index(before: end)
      guard edgePunctuation.contains(token[prev]) else { break }
      end = prev
    }
    return String(token[..<end])
  }

  private static func isDutchIJDigraph(_ bare: String, baseCode: String) -> Bool {
    guard baseCode == "nl", bare.hasPrefix("IJ") else { return false }
    let rest = bare.dropFirst(2)
    return rest.first?.isLowercase == true && !rest.contains(where: \.isUppercase)
  }

  private static func mayLowerEnglish(
    _ words: String, before: String, spellings: [String]
  ) -> Bool {
    guard words.first?.isUppercase == true else { return false }
    let first = words.prefix { !$0.isWhitespace }
    let bare = trimTrailingEdgePunctuation(first)
    // GitHub, USA, iPhone, V2.
    guard bare.first?.isUppercase == true, !bare.dropFirst().contains(where: \.isUppercase),
      !bare.contains(where: \.isNumber),
      !spellings.contains(where: { starts(words, withWhole: $0) })
    else { return false }
    let word = bare.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
    let parts = word.split { $0 == "'" || $0 == "-" }.map(String.init)
    // "I", "I'm", days and months.
    guard let head = parts.first, head != "i",
      !TextCleanup.englishCalendarWords.contains(word),
      !TextCleanup.englishCalendarWords.contains(head),
      // A name, a foreign word: whatever is not an ordinary word in small letters.
      let ordinary = OrdinaryEnglishWords.shared,
      ordinary.contains(word)
        || (parts.count > 1 && parts.allSatisfy { $0.count == 1 || ordinary.contains($0) }),
      // A word that is also a name is told by the words around it.
      let model = CapitalModel.shared
    else { return false }
    return model.keepProbability(left: before, words: words) < keepCapitalFrom
  }

  private static func isProtectedByNLTagger(
    before: String, stripped: Substring, baseCode: String
  ) -> Bool {
    let nlLanguage = NLLanguage(baseCode)
    let schemes = NLTagger.availableTagSchemes(for: .word, language: nlLanguage)
    let profile = CapabilityProfile.forLanguage(baseCode)
    let hasNameType = schemes.contains(.nameType)
    let hasLexicalClass = schemes.contains(.lexicalClass)

    if profile.requiresNameType, !hasNameType {
      return true
    }
    if profile.requiresLexicalClass, !hasLexicalClass {
      return true
    }
    guard hasNameType || profile.requiresLexicalClass else {
      return false
    }

    let leftSuffix = String(before.suffix(maxTaggerContextCharacters))
    let rightPrefix = String(stripped.prefix(maxTaggerContextCharacters))
    let prefix = leftSuffix + " "
    let joined = prefix + rightPrefix
    let targetIndex = joined.index(joined.startIndex, offsetBy: prefix.count)

    let requestedSchemes: [NLTagScheme] =
      (profile.requiresLexicalClass ? [.lexicalClass] : [])
      + (hasNameType ? [.nameType] : [])
    let tagger = NLTagger(tagSchemes: requestedSchemes)
    tagger.string = joined
    tagger.setLanguage(nlLanguage, range: joined.startIndex..<joined.endIndex)

    if hasNameType,
      let nameTag = tagger.tag(at: targetIndex, unit: .word, scheme: .nameType).0,
      nameTags.contains(nameTag)
    {
      return true
    }

    if profile.requiresLexicalClass {
      guard let lexicalTag = tagger.tag(at: targetIndex, unit: .word, scheme: .lexicalClass).0,
        lexicalTag != .noun
      else {
        return true
      }
    }

    return false
  }
}
