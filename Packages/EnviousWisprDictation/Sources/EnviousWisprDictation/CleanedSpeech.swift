import EnviousWisprCore
import Foundation

/// Tidies what an engine heard: "um" goes, and numbers, money, times and addresses are written the
/// way people write them.
public struct CleanedSpeech: SpeechTranscribing {
  private let engine: any SpeechTranscribing

  public init(_ engine: any SpeechTranscribing) { self.engine = engine }

  public func transcribe(_ audio: Data, locale: Locale) async throws -> String {
    let heard = try await engine.transcribe(audio, locale: locale)
    // The engine punctuates by itself. Turning the word "period" into a mark would also change
    // "the grace period".
    let options = TextCleanupOptions(language: locale.identifier, spokenPunctuation: false)
    return Self.capitalized(TextCleanup(options: options).clean(heard), like: heard)
  }

  /// "Um, we left" starts with a capital, so "we left" gets it. "iPhone" keeps its own shape.
  private static func capitalized(_ text: String, like heard: String) -> String {
    guard heard.first?.isUppercase == true, let first = text.first, first.isLowercase,
      !text.prefix(while: { !$0.isWhitespace }).contains(where: \.isUppercase)
    else { return text }
    return first.uppercased() + text.dropFirst()
  }
}
