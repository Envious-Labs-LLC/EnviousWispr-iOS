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
    spokenPunctuation: Bool = false,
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
  private let loadOrdinaryEnglishWords: @Sendable () -> OrdinaryEnglishWords?

  public init(dictionary: [CustomWordEntry] = [], options: TextCleanupOptions) {
    self.init(
      dictionary: dictionary,
      options: options,
      loadOrdinaryEnglishWords: { OrdinaryEnglishWords.shared }
    )
  }

  package init(
    dictionary: [CustomWordEntry] = [],
    options: TextCleanupOptions,
    loadOrdinaryEnglishWords: @escaping @Sendable () -> OrdinaryEnglishWords?
  ) {
    self.options = options
    self.baseLanguage = LanguageNormalizer.baseCode(options.language)
    self.loadOrdinaryEnglishWords = loadOrdinaryEnglishWords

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

    self.lookups = customWords.isEmpty ? nil : WordCorrector.buildLookups(words: customWords)
  }

  public func clean(_ raw: String) -> String {
    if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return ""
    }

    var text = raw
    var protectedValues: [String] = []
    var sentinelPrefix = ""
    var sentinelSuffix = ""

    if let lookups {
      let result = WordCorrector().correctProtectingMatches(text, using: lookups)
      text = result.protectedText
      protectedValues = result.protectedValues
      sentinelPrefix = result.sentinelPrefix
      sentinelSuffix = result.sentinelSuffix
    }

    if options.removeFillers {
      text = FillerRemoval.removingFillers(
        from: text,
        language: baseLanguage ?? options.language,
        englishVetoed: baseLanguage == nil
      )
    }

    let restore: (String) -> String =
      if protectedValues.isEmpty {
        { $0 }
      } else {
        { [protectedValues, sentinelPrefix, sentinelSuffix] input in
          Self.restoreSentinels(
            in: input,
            values: protectedValues,
            prefix: sentinelPrefix,
            suffix: sentinelSuffix
          )
        }
      }

    let isEnglishRoute = baseLanguage == "en"
    let normalizer = InverseTextNormalizer(
      loadOrdinaryEnglishWords: loadOrdinaryEnglishWords
    )
    if isEnglishRoute {
      if options.normalizeText {
        text = normalizer.normalize(
          text,
          spokenPunctuation: options.spokenPunctuation,
          restoreSentinels: restore
        )
      } else if options.spokenPunctuation {
        text = normalizer.normalizeSpokenPunctuationOnly(
          text,
          restoreSentinels: restore
        )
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
        let sentinels = protectedValues.indices.map { "\(sentinelPrefix)\($0)\(sentinelSuffix)" }
        text =
          normalizer.applyStartWordPunctuation(
            text,
            language: baseLanguage,
            startWord: startWord,
            englishPeriodWord: true,
            protectedSentinels: sentinels
          ).text
        text =
          normalizer
          .capitalizingSentenceStarts(text)
          .trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }

    if !protectedValues.isEmpty {
      text = restore(text)
    }

    return text
  }

  private static func restoreSentinels(
    in text: String,
    values: [String],
    prefix: String,
    suffix: String
  ) -> String {
    var out = ""
    out.reserveCapacity(text.count)
    var cursor = text.startIndex
    while let startRange = text.range(of: prefix, range: cursor..<text.endIndex) {
      out += text[cursor..<startRange.lowerBound]
      let digitsStart = startRange.upperBound
      if let endRange = text.range(of: suffix, range: digitsStart..<text.endIndex),
        let index = Int(text[digitsStart..<endRange.lowerBound]),
        values.indices.contains(index)
      {
        out += values[index]
        cursor = endRange.upperBound
      } else {
        out += text[startRange]
        cursor = startRange.upperBound
      }
    }
    out += text[cursor..<text.endIndex]
    return out
  }
}
