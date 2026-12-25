import Foundation

public struct CustomWordEntry: Codable, Equatable, Hashable, Sendable {
  public let word: String
  public let aliases: [String]
  public let caseSensitive: Bool

  public init(word: String, aliases: [String] = [], caseSensitive: Bool = false) {
    self.word = word
    self.aliases = aliases
    self.caseSensitive = caseSensitive
  }
}

public struct TextCleanupOptions: Equatable, Sendable {
  public let removeFillers: Bool
  public let spokenPunctuation: Bool
  public let normalizeText: Bool
  public let language: String

  public init(
    language: String,
    removeFillers: Bool = true,
    spokenPunctuation: Bool = true,
    normalizeText: Bool = true
  ) {
    self.language = language
    self.removeFillers = removeFillers
    self.spokenPunctuation = spokenPunctuation
    self.normalizeText = normalizeText
  }
}

public struct TextCleanup: Sendable {
  private let options: TextCleanupOptions
  private let baseLanguage: String?
  private let lookups: WordCorrector.Lookups?
  private let protectedCustomTokens: Set<String>

  public init(dictionary: [CustomWordEntry] = [], options: TextCleanupOptions) {
    self.options = options
    self.baseLanguage = LanguageNormalizer.baseCode(options.language)

    let customWords = dictionary.compactMap { entry -> CustomWord? in
      let canonical = entry.word.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !canonical.isEmpty else { return nil }
      let cleanedAliases = entry.aliases
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      return CustomWord(
        canonical: canonical,
        aliases: cleanedAliases,
        caseSensitive: entry.caseSensitive,
        source: .user
      )
    }

    if customWords.isEmpty {
      self.lookups = nil
      self.protectedCustomTokens = []
    } else {
      self.lookups = WordCorrector.buildLookups(words: customWords)
      var protected: Set<String> = []
      for word in customWords {
        let lower = word.canonical.lowercased()
        protected.insert(lower)
        for token in lower.split(whereSeparator: { $0.isWhitespace }) {
          protected.insert(String(token))
        }
      }
      self.protectedCustomTokens = protected
    }
  }

  public func clean(_ raw: String) -> String {
    if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return ""
    }

    var text = raw

    if let lookups {
      text = WordCorrector().correctProtectingHardSwaps(text, using: lookups).corrected
    }

    if options.removeFillers {
      text = FillerRemoval.removingFillers(
        from: text,
        language: baseLanguage ?? options.language,
        englishVetoed: baseLanguage == nil,
        extraProtectedTokens: protectedCustomTokens
      )
    }

    let isEnglishRoute = baseLanguage == "en"
    let normalizer = InverseTextNormalizer()
    if isEnglishRoute {
      if options.normalizeText {
        text = normalizer.normalize(text, spokenPunctuation: options.spokenPunctuation)
      } else if options.spokenPunctuation {
        text = normalizer.normalizeSpokenPunctuationOnly(text)
      }
    } else {
      if options.normalizeText {
        text = normalizer.neutralSubset(
          text,
          savedAddresses: [],
          german: baseLanguage == "de"
        )
      }
      if options.spokenPunctuation,
        let baseLanguage,
        SpokenPunctuationRules.rules(for: baseLanguage) != nil,
        let startWord = SpokenPunctuationRules.defaultStartWord(for: baseLanguage),
        !startWord.isEmpty
      {
        text =
          normalizer.applyStartWordPunctuation(
            text,
            language: baseLanguage,
            startWord: startWord,
            englishPeriodWord: true,
            protectedSentinels: []
          ).text
        text =
          normalizer
          .capitalizingSentenceStarts(text)
          .trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }

    return text
  }
}
