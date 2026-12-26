import EnviousWisprDictation
import Foundation

/// What the app and the keyboard say about the longest a dictation may be.
enum LimitWording {
  /// For the last minute, `Limits.warningSeconds`. It is never spoken: the microphone is on.
  static var near: String { String(localized: "Less than a minute left") }

  /// The number is the real limit, also in a build that shortens the clock to try this out.
  static var reached: String {
    String(localized: "\(DictationSession.Limits().longestSeconds / 60)-minute limit reached")
  }

  /// The limit goes in front of whatever else there is to say about a dictation it stopped.
  static func before(_ message: String, _ limit: DictationSession.TimeLimit?) -> String {
    limit == .reached ? "\(reached). \(message)" : message
  }
}
