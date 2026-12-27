import EnviousWisprCore
import Foundation

/// What an engine heard, and what is written for it.
struct Transcript: Sendable, Equatable {
  let heard: String
  var text: String
  /// The words as cleanup writes them, whatever the switch says. AI polish counts these, so the
  /// switch never changes which dictations are sent. Empty for words read back from disk.
  var tidied = ""
  /// Pre-polish sentinel-masked text for AI polish, emoji restoration, and snippet validation.
  /// Empty when read back from disk.
  var maskedText = ""
  var snippetRecords: [SnippetExpansionRecord] = []
  var skipsPolish = false
  var snippets: SnippetPresence = .none
  var language = ""
  var spokenFinalFullStop = false
  var casualMode = false
  var casual: CasualDelivery?

  var textForPolish: String { maskedText.isEmpty ? text : maskedText }

  func shouldPolish(locale: Locale) -> Bool {
    !skipsPolish
      && AIPolish.isLongEnough(
        tidied, locale: locale, excludingSentinels: snippetRecords.map(\.sentinel))
  }

  func resolvingPolish(_ result: CloudPolishResult) -> (
    text: String, snippets: SnippetPresence, casual: CasualDelivery?, didPolish: Bool,
    fallbackReason: CloudPolishFallbackReason?
  ) {
    guard result.didPolish else {
      return (text, snippets, casual, false, result.fallbackReason)
    }

    let polishedWithEmoji: String
    if !maskedText.isEmpty {
      let effectivePre = SpokenTakeBack.removingRetractedSpan(
        from: maskedText, explainedBy: result.text)
      polishedWithEmoji =
        EmojiRestorer().restore(
          polished: result.text, prePolish: effectivePre
        ).text
    } else {
      polishedWithEmoji = result.text
    }

    guard
      snippetRecords.isEmpty
        || SnippetFinalizer.acceptsPolished(
          polishedWithEmoji, deterministicText: maskedText, records: snippetRecords)
    else {
      return (text, snippets, casual, false, .outputRejected)
    }

    let finalized = Self.finalize(
      polishedWithEmoji,
      records: snippetRecords,
      language: language,
      spokenFinalFullStop: spokenFinalFullStop,
      casualMode: casualMode
    )
    return (
      finalized.text, finalized.snippets, finalized.casual, true, result.fallbackReason
    )
  }

  static func finalize(
    _ candidate: String,
    records: [SnippetExpansionRecord],
    language: String,
    spokenFinalFullStop: Bool,
    casualMode: Bool
  ) -> (text: String, snippets: SnippetPresence, casual: CasualDelivery?) {
    var leftOffMark: Character?
    let applyCasual: (String) -> String = { input in
      let outcome = CasualEnding.applying(
        input, language: language, spokenFinalFullStop: spokenFinalFullStop, isOn: casualMode)
      leftOffMark = outcome.leftOffMark
      return outcome.text
    }
    let finalized = SnippetFinalizer.finalize(
      candidate, records: records, transformBeforeUnmasking: applyCasual)
    let casual = casualMode ? CasualDelivery(leftOffMark: leftOffMark) : nil
    return (finalized.text, finalized.snippets, casual)
  }
}

/// Tidies what an engine heard: the person's own words get their spelling, "um" goes, and numbers,
/// money, times and addresses are written the way people write them. With cleanup off, only the
/// person's own words and any enabled writing options apply.
public struct SpeechCleanup: Sendable {
  private let ownWords: @Sendable () -> [CustomWordEntry]
  private let settings: @Sendable () -> CleanupSettings
  private let snippets: @Sendable () -> SnippetVocabulary
  private let now: @Sendable () -> SnippetDynamicValues

  /// Asked for each dictation, so a word, snippet, or writing option counts from the moment it is
  /// changed.
  public init(
    ownWords: @escaping @Sendable () -> [CustomWordEntry] = { [] },
    settings: @escaping @Sendable () -> CleanupSettings = { CleanupSettings() },
    snippets: @escaping @Sendable () -> SnippetVocabulary = { .empty },
    now: @escaping @Sendable () -> SnippetDynamicValues = { .current() }
  ) {
    self.ownWords = ownWords
    self.settings = settings
    self.snippets = snippets
    self.now = now
  }

  public init(
    ownWords: @escaping @Sendable () -> [CustomWordEntry] = { [] },
    isOn: @escaping @Sendable () -> Bool,
    snippets: @escaping @Sendable () -> SnippetVocabulary = { .empty },
    now: @escaping @Sendable () -> SnippetDynamicValues = { .current() }
  ) {
    self.init(
      ownWords: ownWords,
      settings: { CleanupSettings(isOn: isOn()) },
      snippets: snippets,
      now: now
    )
  }

  /// Gets ready for the words before they come, so they do not wait for it.
  @concurrent func prepare(for locale: Locale) async {
    _ = TextCleanup(options: Self.tidying(locale)).clean(Self.example)
  }

  /// Has something of all that cleanup looks for.
  private static let example = """
    Um, email john dot smith at gmail dot com on March third at four thirty pm: it costs twenty \
    five dollars and fifty cents, one hundred and ten percent, at 9 Main Street, Hartford, \
    Connecticut 06103.
    """

  /// Lets go of what cleanup keeps for the next words, over 1 MB.
  func rest() { TextCleanup.rest() }

  /// Pre-warms ITN/filler patterns; spoken punctuation defaults off.
  private static func tidying(
    _ locale: Locale,
    spokenPunctuation: Bool = false,
    spokenEmoji: Bool = false
  ) -> TextCleanupOptions {
    TextCleanupOptions(
      language: locale.identifier,
      spokenPunctuation: spokenPunctuation,
      spokenEmoji: spokenEmoji
    )
  }

  @concurrent func clean(_ heard: String, locale: Locale) async -> Transcript {
    // Apple's engine writes speech in a language it was not asked for as ", , , ,": no words.
    guard heard.contains(where: { $0.isLetter || $0.isNumber }) else {
      return Transcript(heard: heard, text: "")
    }
    let words = ownWords()
    let current = settings()
    let expansion = SnippetExpander().expand(heard, using: snippets(), values: now())
    let input = expansion.text
    let sentinels = expansion.records.map(\.sentinel)

    let activeOptions = TextCleanupOptions(
      language: locale.identifier,
      removeFillers: current.isOn,
      spokenPunctuation: current.spokenPunctuation,
      normalizeText: current.isOn,
      spokenEmoji: current.spokenEmoji
    )
    let active = TextCleanup(dictionary: words, options: activeOptions)
      .cleanReportingFinalFullStop(input, protectedSentinels: sentinels)

    let tidied: String
    if current.isOn {
      tidied = active.text
    } else {
      tidied =
        TextCleanup(
          dictionary: words,
          options: Self.tidying(
            locale, spokenPunctuation: current.spokenPunctuation, spokenEmoji: current.spokenEmoji)
        ).cleanReportingFinalFullStop(input, protectedSentinels: sentinels).text
    }

    let finalized = Transcript.finalize(
      active.text,
      records: expansion.records,
      language: locale.identifier,
      spokenFinalFullStop: active.spokenFinalFullStop,
      casualMode: current.casualMode
    )

    return Transcript(
      heard: heard,
      text: finalized.text,
      tidied: tidied,
      maskedText: active.text,
      snippetRecords: expansion.records,
      skipsPolish: expansion.containsOnlySnippets,
      snippets: finalized.snippets,
      language: locale.identifier,
      spokenFinalFullStop: active.spokenFinalFullStop,
      casualMode: current.casualMode,
      casual: finalized.casual
    )
  }
}
