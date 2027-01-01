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
  var skipsPolish = false
  var snippets: SnippetPresence = .none

  var textForPolish: String { snippetRecords.isEmpty ? text : maskedText }

  func shouldPolish(locale: Locale) -> Bool {
    !skipsPolish
      && AIPolish.isLongEnough(
        tidied, locale: locale, excludingSentinels: snippetRecords.map(\.sentinel))
  }

  func resolvingPolish(_ result: CloudPolishResult) -> (
    text: String, snippets: SnippetPresence, didPolish: Bool,
    fallbackReason: CloudPolishFallbackReason?
  ) {
    guard !snippetRecords.isEmpty else {
      let text =
        result.didPolish
        ? Self.restoreEmoji(
          prePolish: textForPolish,
          originalPolished: result.text,
          strippedPolished: result.text
        )
        : result.text
      return (text, snippets, result.didPolish, result.fallbackReason)
    }
    let finalized = SnippetFinalizer.resolve(
      deterministicText: maskedText,
      polishedText: result.didPolish ? result.text : nil,
      records: snippetRecords
    ) { strippedMaskedPolish in
      Self.restoreEmoji(
        prePolish: maskedText,
        originalPolished: result.text,
        strippedPolished: strippedMaskedPolish
      )
    }
    if result.didPolish, finalized.rejectedPolish {
      return (finalized.finalText, finalized.snippets, false, .outputRejected)
    }
    return (
      finalized.finalText, finalized.snippets, result.didPolish, result.fallbackReason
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
  private let isOn: @Sendable () -> Bool
  private let snippets: @Sendable () -> SnippetVocabulary
  private let now: @Sendable () -> SnippetDynamicValues

  /// Asked for each dictation, so a word or snippet counts from the moment it is added, and the
  /// switch from the moment it is flipped.
  public init(
    ownWords: @escaping @Sendable () -> [CustomWordEntry] = { [] },
    isOn: @escaping @Sendable () -> Bool = { true },
    snippets: @escaping @Sendable () -> SnippetVocabulary = { .empty },
    now: @escaping @Sendable () -> SnippetDynamicValues = { .current() }
  ) {
    self.ownWords = ownWords
    self.isOn = isOn
    self.snippets = snippets
    self.now = now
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

  /// The engine punctuates by itself. Turning the word "period" into a mark would also change
  /// "the grace period".
  private static func tidying(_ locale: Locale) -> TextCleanupOptions {
    TextCleanupOptions(
      language: locale.identifier,
      spokenPunctuation: false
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
    let expansion = SnippetExpander().expand(heard, using: snippets(), values: now())
    let input = expansion.text
    let tidied = TextCleanup(
      dictionary: words, options: Self.tidying(locale)
    ).clean(input)
    let maskedText: String
    if forceCleanup || isOn() {
      maskedText = tidied
    } else {
      let asHeard = TextCleanupOptions(
        language: locale.identifier, removeFillers: false, spokenPunctuation: false,
        normalizeText: false)
      maskedText = TextCleanup(dictionary: words, options: asHeard).clean(input)
    }
    guard expansion.didFire else {
      return Transcript(heard: heard, text: maskedText, tidied: tidied)
    }
    let deterministic = SnippetFinalizer.resolve(
      deterministicText: maskedText,
      polishedText: nil,
      records: expansion.records
    )
    return Transcript(
      heard: heard,
      text: deterministic.finalText,
      tidied: tidied,
      maskedText: maskedText,
      snippetRecords: expansion.records,
      skipsPolish: expansion.containsOnlySnippets,
      snippets: deterministic.snippets
    )
  }
}
