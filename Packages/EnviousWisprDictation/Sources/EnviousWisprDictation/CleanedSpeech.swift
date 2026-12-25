import EnviousWisprCore
import Foundation

/// Tidies what an engine heard: the person's own words get their spelling, "um" goes, and numbers,
/// money, times and addresses are written the way people write them.
public struct CleanedSpeech: SpeechTranscribing {
  private let engine: any SpeechTranscribing
  private let ownWords: @Sendable () -> [CustomWordEntry]

  /// `ownWords` is asked for each dictation, so a word counts from the moment it is added.
  public init(
    _ engine: any SpeechTranscribing,
    ownWords: @escaping @Sendable () -> [CustomWordEntry] = { [] }
  ) {
    self.engine = engine
    self.ownWords = ownWords
  }

  public func transcribe(_ audio: Data, locale: Locale) async throws -> String {
    let heard = try await engine.transcribe(audio, locale: locale)
    // The engine punctuates by itself. Turning the word "period" into a mark would also change
    // "the grace period".
    let options = TextCleanupOptions(language: locale.identifier, spokenPunctuation: false)
    return TextCleanup(dictionary: ownWords(), options: options).clean(heard)
  }
}
