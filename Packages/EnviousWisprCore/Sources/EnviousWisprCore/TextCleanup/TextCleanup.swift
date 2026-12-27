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
  public let spokenEmoji: Bool
  public let language: String

  public init(
    language: String,
    removeFillers: Bool = true,
    spokenPunctuation: Bool = false,
    normalizeText: Bool = true,
    spokenEmoji: Bool = false
  ) {
    self.language = language
    self.removeFillers = removeFillers
    self.spokenPunctuation = spokenPunctuation
    self.normalizeText = normalizeText
    self.spokenEmoji = spokenEmoji
  }
}

public struct TextCleanupResult: Equatable, Sendable {
  public let text: String
  public let spokenFinalFullStop: Bool

  public init(text: String, spokenFinalFullStop: Bool = false) {
    self.text = text
    self.spokenFinalFullStop = spokenFinalFullStop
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

  /// Lets go of what cleaning keeps for the next text, over 1 MB. That text then takes longer,
  /// unless something was cleaned before it.
  public static func rest() {
    forgetPatterns()
    SpokenEmojiFormatter.forgetCache()
  }

  /// Built-in default start word for languages whose spoken punctuation uses one (`de`, `fr`, `es`,
  /// `it`, `pl`, `pt`, `ru`). Nil for English (bare commands) and unsupported languages.
  public static func defaultSpokenPunctuationStartWord(for language: String) -> String? {
    SpokenPunctuationRules.defaultStartWord(for: language)
  }

  public func clean(_ raw: String) -> String {
    cleanReportingFinalFullStop(raw).text
  }

  public func cleanReportingFinalFullStop(
    _ raw: String,
    protectedSentinels: [String] = []
  ) -> TextCleanupResult {
    if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return TextCleanupResult(text: "")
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

    if options.spokenEmoji, isEnglishRoute {
      text = SpokenEmojiFormatter().format(text, protectedSentinels: protectedSentinels)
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
    var spokenFinalFullStop = false
    if isEnglishRoute {
      if options.normalizeText {
        let result = normalizer.normalizeReportingFinalFullStop(
          text,
          spokenPunctuation: InverseTextNormalizer.bareEnglishSettings(
            enabled: options.spokenPunctuation),
          restoreSentinels: finalize
        )
        return TextCleanupResult(text: result.text, spokenFinalFullStop: result.spokenFinalFullStop)
      } else if options.spokenPunctuation {
        let result = normalizer.normalizeSpokenPunctuationOnlyReportingFinalFullStop(
          text,
          englishPeriodWord: true,
          restoreSentinels: finalize
        )
        return TextCleanupResult(text: result.text, spokenFinalFullStop: result.spokenFinalFullStop)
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
        let wordSentinels = protectedValues.indices.map {
          "\(sentinelPrefix)\($0)\(sentinelSuffix)"
        }
        let punctResult = normalizer.applyStartWordPunctuation(
          text,
          language: baseLanguage,
          startWord: startWord,
          englishPeriodWord: true,
          protectedSentinels: wordSentinels + protectedSentinels
        )
        text = punctResult.text
        spokenFinalFullStop = punctResult.spokenFinalFullStop
        text =
          normalizer
          .capitalizingSentenceStarts(text)
          .trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }

    return TextCleanupResult(text: finalize(text), spokenFinalFullStop: spokenFinalFullStop)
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
