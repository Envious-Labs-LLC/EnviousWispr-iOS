import Foundation

public struct CustomWordEntry: Codable, Equatable, Hashable, Sendable {
  public let word: String
  public let aliases: [String]
  public let caseSensitive: Bool
  public let minSimilarityOverride: Double?

  public init(
    word: String,
    aliases: [String] = [],
    caseSensitive: Bool = false,
    minSimilarityOverride: Double? = nil
  ) {
    self.word = word
    self.aliases = aliases
    self.caseSensitive = caseSensitive
    self.minSimilarityOverride = minSimilarityOverride
  }
}

public struct TextCleanupOptions: Equatable, Sendable {
  public let removeFillers: Bool
  public let spokenPunctuation: Bool
  public let normalizeText: Bool
  public let spokenEmoji: Bool
  public let language: String
  public let protectedSentinels: [String]

  public init(
    language: String,
    removeFillers: Bool = true,
    spokenPunctuation: Bool = false,
    normalizeText: Bool = true,
    spokenEmoji: Bool = false,
    protectedSentinels: [String] = []
  ) {
    self.language = language
    self.removeFillers = removeFillers
    self.spokenPunctuation = spokenPunctuation
    self.normalizeText = normalizeText
    self.spokenEmoji = spokenEmoji
    self.protectedSentinels = protectedSentinels
  }
}

public struct TextCleanup: Sendable {
  static let englishCalendarWords: Set<String> = [
    "january", "february", "march", "april", "may", "june",
    "july", "august", "september", "october", "november", "december",
    "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
  ]

  private let options: TextCleanupOptions
  private let baseLanguage: String?
  private let userDictionary: [CustomWordEntry]
  private let savedAddresses: Set<String>
  private let lookups: WordCorrector.Lookups?
  private let loadOrdinaryEnglishWords: @Sendable () -> OrdinaryEnglishWords?

  public init(
    dictionary: [CustomWordEntry] = [],
    packWords: [CustomWordEntry] = [],
    options: TextCleanupOptions
  ) {
    self.init(
      dictionary: dictionary,
      packWords: packWords,
      options: options,
      loadOrdinaryEnglishWords: { OrdinaryEnglishWords.shared }
    )
  }

  package init(
    dictionary: [CustomWordEntry] = [],
    packWords: [CustomWordEntry] = [],
    options: TextCleanupOptions,
    loadOrdinaryEnglishWords: @escaping @Sendable () -> OrdinaryEnglishWords?
  ) {
    self.options = options
    self.baseLanguage = LanguageNormalizer.baseCode(options.language)
    self.userDictionary = dictionary
    self.savedAddresses = Set(
      dictionary.compactMap {
        SavedEmailAddress($0.word.trimmingCharacters(in: .whitespacesAndNewlines))?.address
      }
    )
    self.loadOrdinaryEnglishWords = loadOrdinaryEnglishWords

    let customWords =
      Self.makeCustomWords(from: dictionary, source: .user)
      + (baseLanguage == "en" ? Self.makeCustomWords(from: packWords, source: .pack) : [])

    self.lookups = customWords.isEmpty ? nil : WordCorrector.buildLookups(words: customWords)
  }

  private static func makeCustomWords(
    from entries: [CustomWordEntry],
    source: WordSource
  ) -> [CustomWord] {
    entries.compactMap { entry -> CustomWord? in
      let canonical = entry.word.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !canonical.isEmpty else { return nil }
      let cleanedAliases = entry.aliases
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      return CustomWord(
        canonical: canonical,
        aliases: cleanedAliases,
        caseSensitive: entry.caseSensitive,
        source: source,
        minSimilarityOverride: entry.minSimilarityOverride
      )
    }
  }

  /// Lets go of what cleaning keeps for the next text, over 1 MB. That text then takes longer,
  /// unless something was cleaned before it.
  public static func rest() {
    forgetPatterns()
    VocabularyPackStore.clearCache()
    SpokenEmojiFormatter.forgetCache()
    BritishSpellingConverter.forgetCache()
    LanguagePassCatalog.forgetCache()
    LanguagePhoneMetadata.shared.forgetCache()
  }

  public func clean(_ raw: String) -> String {
    cleanWithMetadata(raw).text
  }

  public func cleanWithMetadata(
    _ raw: String
  ) -> (text: String, spokenFinalFullStop: Bool, onlySpokenLineBreaks: Bool) {
    if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return ("", false, false)
    }

    var text = raw
    let isEnglishRoute = baseLanguage == "en"
    var protectedValues: [String] = []
    var sentinelPrefix = ""
    var sentinelSuffix = ""

    if let lookups {
      var loadedOrdinaryWords = false
      var cachedOrdinaryWords: OrdinaryEnglishWords?
      let result = WordCorrector().correctProtectingMatches(
        text,
        using: lookups,
        isKnownWord: { word in
          let lower = word.lowercased()
          let stem: String =
            if lower.hasSuffix("'s") || lower.hasSuffix("\u{2019}s"), lower.count > 2 {
              String(lower.dropLast(2))
            } else {
              ""
            }
          if InverseTextNormalizer.firstNames.contains(lower)
            || (!stem.isEmpty && InverseTextNormalizer.firstNames.contains(stem))
          {
            return true
          }
          guard isEnglishRoute else {
            return false
          }
          if Self.englishCalendarWords.contains(lower)
            || (!stem.isEmpty && Self.englishCalendarWords.contains(stem))
          {
            return true
          }
          if !loadedOrdinaryWords {
            cachedOrdinaryWords = loadOrdinaryEnglishWords()
            loadedOrdinaryWords = true
          }
          return cachedOrdinaryWords?.contains(word) ?? false
        }
      )
      text = result.protectedText
      protectedValues = result.protectedValues
      sentinelPrefix = result.sentinelPrefix
      sentinelSuffix = result.sentinelSuffix
    }

    if options.removeFillers {
      text = FillerRemoval.removingFillers(
        from: text,
        language: baseLanguage ?? options.language,
        englishVetoed: baseLanguage == nil,
        // The number rules read capitals, and give sentences theirs once they are done.
        handsOnCapital: !(isEnglishRoute && options.normalizeText)
      )
    }

    if isEnglishRoute, options.spokenEmoji {
      text = SpokenEmojiFormatter().format(
        text,
        spokenPunctuation: options.spokenPunctuation,
        protectedSentinels: options.protectedSentinels
      )
    }

    let finalize: (String) -> String = { input in
      var out = Self.restoreLeadingCapital(in: input, like: raw)
      if !protectedValues.isEmpty {
        out = Self.restoreSentinels(
          in: out,
          values: protectedValues,
          prefix: sentinelPrefix,
          suffix: sentinelSuffix
        )
      }
      return out
    }

    let normalizer = InverseTextNormalizer(
      loadOrdinaryEnglishWords: loadOrdinaryEnglishWords
    )
    var result: (text: String, spokenFinalFullStop: Bool, onlySpokenLineBreaks: Bool)
    if isEnglishRoute, options.normalizeText {
      result = normalizer.normalizeReportingFinalFullStop(
        text,
        spokenPunctuation: InverseTextNormalizer.bareEnglishSettings(
          enabled: options.spokenPunctuation),
        savedAddresses: savedAddresses,
        restoreSentinels: finalize
      )
    } else if isEnglishRoute, options.spokenPunctuation {
      result = normalizer.normalizeSpokenPunctuationOnlyReportingFinalFullStop(
        text,
        restoreSentinels: finalize
      )
    } else {
      var spokenFinalFullStop = false
      var onlySpokenLineBreaks = false
      if !isEnglishRoute {
        if options.normalizeText {
          if let ruleSet = LanguageRuleRegistry.production.ruleSet(forLanguage: baseLanguage) {
            text = normalizer.normalize(
              text,
              language: ruleSet,
              savedAddresses: savedAddresses
            )
          } else {
            text = normalizer.neutralSubset(
              text,
              savedAddresses: savedAddresses,
              german: baseLanguage == "de"
            )
          }
        }
        if options.spokenPunctuation,
          let baseLanguage,
          SpokenPunctuationRules.rules(for: baseLanguage) != nil,
          let startWord = SpokenPunctuationRules.defaultStartWord(for: baseLanguage),
          !startWord.isEmpty
        {
          let sentinels =
            protectedValues.indices.map { "\(sentinelPrefix)\($0)\(sentinelSuffix)" }
            + options.protectedSentinels
          let punctuated = normalizer.applyStartWordPunctuation(
            text,
            language: baseLanguage,
            startWord: startWord,
            englishPeriodWord: true,
            protectedSentinels: sentinels
          )
          spokenFinalFullStop = punctuated.spokenFinalFullStop
          onlySpokenLineBreaks = punctuated.onlySpokenLineBreaks
          text = punctuated.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
      }
      result = (finalize(text), spokenFinalFullStop, onlySpokenLineBreaks)
    }

    result.text = BritishSpellingConverter.convertIfUK(
      result.text,
      locale: options.language,
      userProtectedWords: userDictionary,
      protectedSpans: options.protectedSentinels
    )
    if result.onlySpokenLineBreaks,
      !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      result.onlySpokenLineBreaks = false
    }
    return result
  }

  private static func restoreLeadingCapital(in text: String, like heard: String) -> String {
    guard let heardFirst = heard.first(where: { !$0.isWhitespace }), heardFirst.isUppercase else {
      return text
    }
    return capitalizingFirstWord(in: text)
  }

  /// Gives the first word its capital, unless it is no ordinary word: iPhone, package.json, k8s.
  static func capitalizingFirstWord(in text: String) -> String {
    guard let firstIndex = text.firstIndex(where: { !$0.isWhitespace }),
      text[firstIndex].isLowercase
    else {
      return text
    }
    let firstWord = text[firstIndex...].prefix(while: { !$0.isWhitespace })
    let strippedFirstWord = WordCorrector.stripPunctuationStatic(String(firstWord))
    let isOrdinaryProseWord =
      !strippedFirstWord.isEmpty
      && strippedFirstWord.allSatisfy {
        $0.isLetter || $0 == "'" || $0 == "\u{2019}" || $0 == "-"
      }
    guard isOrdinaryProseWord, !firstWord.contains(where: \.isUppercase) else {
      return text
    }
    return String(text[..<firstIndex])
      + text[firstIndex].uppercased()
      + String(text[text.index(after: firstIndex)...])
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
