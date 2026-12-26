import ActivityKit
import Foundation

/// What the Lock Screen and the Dynamic Island show while the app dictates. Never the words:
/// anyone can see a locked iPhone.
struct DictationActivity: ActivityAttributes {
  enum ContentState: Codable, Hashable {
    case starting
    /// `warning` says that the end is near.
    case listening(since: Date, warning: String?)
    /// `limit` says that the limit stopped the recording.
    case writing(limit: String?)
    /// `note` says what else the person should know.
    case ready(isCopied: Bool, note: String?, limit: String?)
    case failed(String)
  }

  /// As long as one dictation can be.
  static let longest: TimeInterval = 300
}
