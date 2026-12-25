import Foundation

public enum SpeechFailure: Error, Equatable, Sendable {
  /// This iPhone cannot transcribe the language at all.
  case languageNotSupported
  /// The language is supported, but its files are not on the iPhone yet.
  case languageNotInstalled
  case unreadableAudio
}

public protocol SpeechTranscribing: Sendable {
  /// `audio` is in the shape described by `SpeechAudio`.
  func transcribe(_ audio: Data, locale: Locale) async throws -> String
}
