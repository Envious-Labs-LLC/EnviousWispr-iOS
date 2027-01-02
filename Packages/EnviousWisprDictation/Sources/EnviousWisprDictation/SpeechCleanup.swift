import EnviousWisprCore
import Foundation

/// What an engine heard, and what is written for it.
struct Transcript: Sendable, Equatable {
  let heard: String
  var text: String
  /// The words as cleanup writes them, whatever the switch says. AI polish counts these, so the
  /// switch never changes which dictations are sent. Empty for words read back from disk.
  var tidied = ""
  /// Sentinel-masked text sent to AI polish when snippets fired. Empty when none fired or when read
  /// back from disk.
  var maskedText = ""
  var snippetRecords: [SnippetExpansionRecord] = []
  var preservedFollowingMarksBySentinel: [String: Set<Character>] = [:]
  var skipsPolish = false
  var snippets: SnippetPresence = .none
  var casualMode = false
  var spokenFinalFullStop = false
  var languageCode: String?
  var userProtectedWords: [CustomWordEntry] = []

  var textForPolish: String { snippetRecords.isEmpty ? text : maskedText }

  func finalizedText(_ text: String, snippets: SnippetPresence) -> String {
    guard casualMode, !snippets.atEnd else { return text }
    return CasualEnding.removingFinalFullStop(
      text, language: languageCode, spokenFinalFullStop: spokenFinalFullStop)
  }

  func shouldPolish(locale: Locale) -> Bool {
    !skipsPolish
      && AIPolish.isLongEnough(
        tidied, locale: locale, excludingSentinels: snippetRecords.map(\.sentinel))
  }

  func resolvingPolish(_ result: CloudPolishResult, recoverEmptyOutput: Bool = false) -> (
    text: String, snippets: SnippetPresence, didPolish: Bool,
    fallbackReason: CloudPolishFallbackReason?
  ) {
    let resolved = resolvingPolishWithoutFloor(result)
    guard recoverEmptyOutput else { return resolved }
    let recovered = EmptyOutputFloor.recover(
      candidate: resolved.text,
      deterministicFallback: text,
      rawASR: heard,
      language: languageCode,
      englishVetoed: EmptyOutputFloor.isExplicitUnmappedLanguage(languageCode)
    )
    guard recovered != resolved.text else { return resolved }
    return (
      recovered,
      snippets,
      false,
      resolved.fallbackReason ?? .outputRejected
    )
  }

  private func resolvingPolishWithoutFloor(_ result: CloudPolishResult) -> (
    text: String, snippets: SnippetPresence, didPolish: Bool,
    fallbackReason: CloudPolishFallbackReason?
  ) {
    let polishedText =
      result.didPolish
      ? BritishSpellingConverter.convertIfUK(
        result.text,
        locale: languageCode,
        userProtectedWords: userProtectedWords,
        protectedSpans: snippetRecords.map(\.sentinel)
      )
      : result.text

    guard !snippetRecords.isEmpty else {
      let restored =
        result.didPolish
        ? Self.restoreEmoji(
          prePolish: textForPolish,
          originalPolished: polishedText,
          strippedPolished: polishedText
        )
        : result.text
      return (
        finalizedText(restored, snippets: snippets),
        snippets, result.didPolish, result.fallbackReason
      )
    }
    let finalized = SnippetFinalizer.resolve(
      deterministicText: maskedText,
      polishedText: result.didPolish ? polishedText : nil,
      records: snippetRecords,
      preservedFollowingMarksBySentinel: preservedFollowingMarksBySentinel
    ) { strippedMaskedPolish in
      Self.restoreEmoji(
        prePolish: maskedText,
        originalPolished: polishedText,
        strippedPolished: strippedMaskedPolish
      )
    }
    let finalText = finalizedText(finalized.finalText, snippets: finalized.snippets)
    if result.didPolish, finalized.rejectedPolish {
      return (finalText, finalized.snippets, false, .outputRejected)
    }
    return (
      finalText, finalized.snippets, result.didPolish, result.fallbackReason
    )
  }

  private static func restoreEmoji(
    prePolish: String,
    originalPolished: String,
    strippedPolished: String
  ) -> String {
    let sourceForEmoji: String
    if let deleted = SpokenTakeBack.deletedRange(explaining: originalPolished, of: prePolish) {
      var trimmed = prePolish
      trimmed.replaceSubrange(deleted, with: " ")
      sourceForEmoji = trimmed
    } else {
      sourceForEmoji = prePolish
    }
    return EmojiRestorer().restore(prePolish: sourceForEmoji, polished: strippedPolished)
  }
}

/// Tidies what an engine heard: the person's own words get their spelling, "um" goes, and numbers,
/// money, times and addresses are written the way people write them. With cleanup off, only the
/// person's own words get their spelling.
public struct SpeechCleanup: Sendable {
  private let ownWords: @Sendable () -> [CustomWordEntry]
  private let packWords: @Sendable () -> [CustomWordEntry]
  private let isOn: @Sendable () -> Bool
  private let cleanupSettings: (@Sendable () -> CleanupSettings)?
  private let snippets: @Sendable () -> SnippetVocabulary
  private let now: @Sendable () -> SnippetDynamicValues

  /// Asked for each dictation, so a word or snippet counts from the moment it is added, and the
  /// switches from the moment they are flipped.
  public init(
    ownWords: @escaping @Sendable () -> [CustomWordEntry] = { [] },
    packWords: @escaping @Sendable () -> [CustomWordEntry] = { [] },
    isOn: @escaping @Sendable () -> Bool = { true },
    cleanupSettings: (@Sendable () -> CleanupSettings)? = nil,
    snippets: @escaping @Sendable () -> SnippetVocabulary = { .empty },
    now: @escaping @Sendable () -> SnippetDynamicValues = { .current() }
  ) {
    self.ownWords = ownWords
    self.packWords = packWords
    self.isOn = isOn
    self.cleanupSettings = cleanupSettings
    self.snippets = snippets
    self.now = now
  }

  /// Gets ready for the words before they come, so they do not wait for it.
  @concurrent func prepare(for locale: Locale) async {
    let settings = activeSettings()
    _ = TextCleanup(
      options: Self.tidying(
        locale,
        spokenPunctuation: settings.isOn && settings.spokenPunctuation
      )
    ).clean(Self.example)
  }

  /// Has something of all that cleanup looks for.
  private static let example = """
    Um, email john dot smith at gmail dot com on March third at four thirty pm: it costs twenty \
    five dollars and fifty cents, one hundred and ten percent, at 9 Main Street, Hartford, \
    Connecticut 06103.
    """

  /// Lets go of what cleanup keeps for the next words, over 1 MB.
  func rest() { TextCleanup.rest() }

  /// Applies British spelling conversion to polished text when `locale` is `en-GB` / `en_GB`,
  /// protecting the user's own Custom Words while leaving non-UK locales untouched.
  public static func applyingUKSpellingIfNeeded(
    _ text: String,
    locale: Locale,
    customWords: [CustomWordEntry] = []
  ) -> String {
    BritishSpellingConverter.convertIfUK(
      text,
      locale: locale.identifier,
      userProtectedWords: customWords
    )
  }

  private func activeSettings() -> CleanupSettings {
    cleanupSettings?() ?? CleanupSettings(isOn: isOn())
  }

  private static func tidying(
    _ locale: Locale,
    spokenPunctuation: Bool = false,
    spokenEmoji: Bool = false,
    protectedSentinels: [String] = []
  ) -> TextCleanupOptions {
    TextCleanupOptions(
      language: locale.identifier,
      spokenPunctuation: spokenPunctuation,
      spokenEmoji: spokenEmoji,
      protectedSentinels: protectedSentinels
    )
  }

  @concurrent func clean(
    _ heard: String, locale: Locale, forceCleanup: Bool = false
  ) async -> Transcript {
    // Apple's engine writes speech in a language it was not asked for as ", , , ,": no words.
    guard heard.contains(where: { $0.isLetter || $0.isNumber }) else {
      return Transcript(heard: heard, text: "")
    }
    let words = ownWords()
    let packs = packWords()
    let makeCleanup = { (options: TextCleanupOptions) in
      TextCleanup(dictionary: words, packWords: packs, options: options)
    }
    let settings = activeSettings()
    let useCleanup = forceCleanup || settings.isOn
    let useSpokenPunctuation = useCleanup && settings.spokenPunctuation
    let useCasualMode = useCleanup && settings.casualMode
    let useSpokenEmoji = useCleanup && settings.spokenEmoji
    let expansion = SnippetExpander().expand(heard, using: snippets(), values: now())
    let input = expansion.text
    let snippetSentinels = expansion.records.map(\.sentinel)
    let tidiedResult = makeCleanup(
      Self.tidying(
        locale,
        spokenPunctuation: useSpokenPunctuation,
        spokenEmoji: useSpokenEmoji,
        protectedSentinels: snippetSentinels
      )
    ).cleanWithMetadata(input)
    if useCleanup, tidiedResult.onlySpokenLineBreaks, !expansion.didFire {
      return Transcript(heard: heard, text: "")
    }
    let tidied = tidiedResult.text
    let maskedText: String
    let spokenFinalFullStop: Bool
    if useCleanup {
      maskedText = tidied
      spokenFinalFullStop = tidiedResult.spokenFinalFullStop
    } else {
      let asHeard = TextCleanupOptions(
        language: locale.identifier, removeFillers: false, spokenPunctuation: false,
        normalizeText: false, protectedSentinels: snippetSentinels)
      maskedText = makeCleanup(asHeard).clean(input)
      spokenFinalFullStop = false
    }
    let ukProtectedWords = BritishSpellingConverter.isUKLocale(locale) ? words : []
    let englishVetoed = EmptyOutputFloor.isExplicitUnmappedLanguage(locale.identifier)
    guard expansion.didFire else {
      var transcript = Transcript(
        heard: heard,
        text: maskedText,
        tidied: tidied,
        casualMode: useCasualMode,
        spokenFinalFullStop: spokenFinalFullStop,
        languageCode: locale.identifier,
        userProtectedWords: ukProtectedWords
      )
      let finalized = transcript.finalizedText(maskedText, snippets: .none)
      transcript.text = EmptyOutputFloor.recover(
        candidate: finalized,
        deterministicFallback: maskedText,
        rawASR: heard,
        language: locale.identifier,
        englishVetoed: englishVetoed
      )
      return transcript
    }
    let preservedMarks: [String: Set<Character>]
    if useCleanup, useSpokenPunctuation,
      expansion.records.contains(where: \.suppressFollowingSentenceEnding)
    {
      let unspokenMasked = makeCleanup(
        Self.tidying(
          locale,
          spokenPunctuation: false,
          spokenEmoji: useSpokenEmoji,
          protectedSentinels: snippetSentinels
        )
      ).clean(input)
      preservedMarks = Self.spokenMarksAfterSentinels(
        records: expansion.records,
        unspokenMasked: unspokenMasked,
        spokenMasked: maskedText
      )
    } else {
      preservedMarks = [:]
    }
    let deterministic = SnippetFinalizer.resolve(
      deterministicText: maskedText,
      polishedText: nil,
      records: expansion.records,
      preservedFollowingMarksBySentinel: preservedMarks
    )
    var transcript = Transcript(
      heard: heard,
      text: deterministic.finalText,
      tidied: tidied,
      maskedText: maskedText,
      snippetRecords: expansion.records,
      preservedFollowingMarksBySentinel: preservedMarks,
      skipsPolish: expansion.containsOnlySnippets,
      snippets: deterministic.snippets,
      casualMode: useCasualMode,
      spokenFinalFullStop: spokenFinalFullStop,
      languageCode: locale.identifier,
      userProtectedWords: ukProtectedWords
    )
    let finalized = transcript.finalizedText(
      deterministic.finalText, snippets: deterministic.snippets)
    transcript.text = EmptyOutputFloor.recover(
      candidate: finalized,
      deterministicFallback: deterministic.finalText,
      rawASR: heard,
      language: locale.identifier,
      englishVetoed: englishVetoed
    )
    return transcript
  }

  private static func spokenMarksAfterSentinels(
    records: [SnippetExpansionRecord],
    unspokenMasked: String,
    spokenMasked: String
  ) -> [String: Set<Character>] {
    var result: [String: Set<Character>] = [:]
    for record in records where record.suppressFollowingSentenceEnding && !record.sentinel.isEmpty {
      let spokenMarks = sentenceEndingsAfter(record.sentinel, in: spokenMasked)
      guard !spokenMarks.isEmpty else { continue }
      let unspokenMarks = sentenceEndingsAfter(record.sentinel, in: unspokenMasked)
      let expansionEnding = trailingSentenceEnding(of: record.expansion)
      let emitted = spokenMarks.filter {
        !unspokenMarks.contains($0) && $0 != expansionEnding
      }
      if !emitted.isEmpty {
        result[record.sentinel] = Set(emitted)
      }
    }
    return result
  }

  private static func sentenceEndingsAfter(_ sentinel: String, in text: String) -> [Character] {
    guard let found = text.range(of: sentinel) else { return [] }
    let run = SnippetText.punctuationRunPrefix(of: text[found.upperBound...])
    return run.filter { SnippetText.sentenceEnding.contains($0) }
  }

  private static func trailingSentenceEnding(of text: String) -> Character? {
    var trimmed = Substring(text)
    while let last = trimmed.last, last.isWhitespace || SnippetText.closing.contains(last) {
      trimmed = trimmed.dropLast()
    }
    guard let last = trimmed.last, SnippetText.sentenceEnding.contains(last) else { return nil }
    return last
  }
}
