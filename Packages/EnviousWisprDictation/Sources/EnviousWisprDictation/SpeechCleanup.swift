import EnviousWisprCore
import Foundation

/// What an engine heard, and what is written for it.
struct Transcript: Sendable, Equatable {
  let heard: String
  var text: String
  /// The words as cleanup writes them, whatever the switch says. AI polish counts these, so the
  /// switch never changes which dictations are sent. Empty for words read back from disk.
  var tidied = ""
}

/// Tidies what an engine heard: the person's own words get their spelling, "um" goes, and numbers,
/// money, times and addresses are written the way people write them. With cleanup off, only the
/// person's own words get their spelling.
public struct SpeechCleanup: Sendable {
  private let ownWords: @Sendable () -> [CustomWordEntry]
  private let isOn: @Sendable () -> Bool

  /// Both are asked for each dictation, so a word counts from the moment it is added, and the
  /// switch from the moment it is flipped.
  public init(
    ownWords: @escaping @Sendable () -> [CustomWordEntry] = { [] },
    isOn: @escaping @Sendable () -> Bool = { true }
  ) {
    self.ownWords = ownWords
    self.isOn = isOn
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
    TextCleanupOptions(language: locale.identifier, spokenPunctuation: false)
  }

  @concurrent func clean(_ heard: String, locale: Locale) async -> Transcript {
    // Apple's engine writes speech in a language it was not asked for as ", , , ,": no words.
    guard heard.contains(where: { $0.isLetter || $0.isNumber }) else {
      return Transcript(heard: heard, text: "")
    }
    let words = ownWords()
    let tidied = TextCleanup(dictionary: words, options: Self.tidying(locale)).clean(heard)
    guard !isOn() else { return Transcript(heard: heard, text: tidied, tidied: tidied) }
    let asHeard = TextCleanupOptions(
      language: locale.identifier, removeFillers: false, spokenPunctuation: false,
      normalizeText: false)
    let text = TextCleanup(dictionary: words, options: asHeard).clean(heard)
    return Transcript(heard: heard, text: text, tidied: tidied)
  }
}
