import EnviousWisprCore
import Foundation

/// What an engine heard, and what is written for it.
struct Transcript: Sendable, Equatable {
  let heard: String
  var text: String
}

/// Tidies what an engine heard: the person's own words get their spelling, "um" goes, and numbers,
/// money, times and addresses are written the way people write them.
public struct SpeechCleanup: Sendable {
  private let ownWords: @Sendable () -> [CustomWordEntry]

  /// `ownWords` is asked for each dictation, so a word counts from the moment it is added.
  public init(ownWords: @escaping @Sendable () -> [CustomWordEntry] = { [] }) {
    self.ownWords = ownWords
  }

  @concurrent func clean(_ heard: String, locale: Locale) async -> Transcript {
    // The engine punctuates by itself. Turning the word "period" into a mark would also change
    // "the grace period".
    let options = TextCleanupOptions(language: locale.identifier, spokenPunctuation: false)
    let text = TextCleanup(dictionary: ownWords(), options: options).clean(heard)
    return Transcript(heard: heard, text: text)
  }
}
