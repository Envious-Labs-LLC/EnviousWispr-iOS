import Foundation

/// What the voice note widget shows. The app writes it, and the widget only reads it.
struct VoiceNote: Codable, Equatable {
  /// The last one, as it stands in the history.
  struct Note: Codable, Equatable {
    let id: UUID
    var text: String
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
  }

  var note: Note?
  var stage = Stage.ready

  static let kind = "com.enviouswispr.ios.voicenote"
  /// As many moments of the voice as the larger widget has bars.
  static let bars = 24

  /// In the folder the app shares. Nil when iOS does not let this process use that.
  static let file = FileManager.default
    .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
    .appending(path: "VoiceNote/note.json")

  static func read() -> VoiceNote {
    guard let file, let data = try? Data(contentsOf: file) else { return VoiceNote() }
    return (try? JSONDecoder().decode(VoiceNote.self, from: data)) ?? VoiceNote()
  }

  // MARK: - What fits

  /// More than either widget has room for.
  static func beginning(of text: String) -> String { String(text.prefix(600)) }

  /// The newest words. The first of them stays the same for a while, because every line would
  /// break elsewhere if it changed with each new word.
  static func end(of words: String) -> String {
    let step = 400
    let left = words.count / step * step - step
    guard left > 0 else { return words }
    let rest = words.dropFirst(left)
    // From a whole word, in a language that has spaces.
    guard let space = rest.prefix(40).firstIndex(of: " ") else { return String(rest) }
    return String(rest[rest.index(after: space)...])
  }

  // MARK: - The way into the app

  /// Opens the note in the app.
  static func link(to id: UUID) -> URL? { URL(string: "enviouswispr://note/\(id.uuidString)") }

  static func id(in link: URL) -> UUID? {
    guard link.scheme == "enviouswispr", link.host() == "note" else { return nil }
    return UUID(uuidString: link.lastPathComponent)
  }
}
