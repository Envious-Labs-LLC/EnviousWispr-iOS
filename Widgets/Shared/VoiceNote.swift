import Foundation

/// What the voice note widget shows. The app writes it, and the widget only reads it.
struct VoiceNote: Codable, Equatable {
  /// One of the last, as it stands in the history.
  struct Note: Codable, Equatable, Identifiable {
    let id: UUID
    let text: String
    let madeAt: Date
  }

  enum Stage: Codable, Equatable {
    case ready
    case starting(Date)
    /// `isEnding` in the last minute. `voice` is how loud it was a moment ago, from 0 to 1, the
    /// newest last.
    case listening(since: Date, isEnding: Bool, words: String, voice: [Float])
    case writing(Date, words: String)
    case saved(Date)
    /// `canRetry` when the recording is still there, and the next tap writes it again.
    case failed(Date, String, canRetry: Bool)
    /// The words are on the clipboard, but the history could not keep them.
    case unsaved(Date)

    /// A note is in the making.
    var isBusy: Bool {
      switch self {
      case .starting, .listening, .writing: true
      case .ready, .saved, .failed, .unsaved: false
      }
    }
  }

  /// Newest first. What was dictated with the keyboard is not among them: replies to people do not
  /// belong on a Home Screen.
  var notes: [Note] = []
  var stage = Stage.ready
  /// When a note last came. It may be deleted since.
  var savedAt = Date.distantPast

  static let kind = "com.enviouswispr.ios.voicenote"
  /// The larger widget shows three. The others move up when one is deleted.
  static let kept = 12
  /// As many moments of the voice as the larger widget has bars.
  static let bars = 12

  /// Shared by the app and the widget. Nil when iOS does not let this process use it.
  static let folder = FileManager.default
    .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
    .appending(path: "VoiceNote")
  static let file = folder?.appending(path: "notes.json")

  static func read() -> VoiceNote {
    guard let file, let data = try? Data(contentsOf: file) else { return VoiceNote() }
    return (try? JSONDecoder().decode(VoiceNote.self, from: data)) ?? VoiceNote()
  }
}
