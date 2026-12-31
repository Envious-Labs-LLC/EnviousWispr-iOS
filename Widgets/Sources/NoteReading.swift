import AppIntents
import UIKit

/// Where the person has got to in one size of the widget. Only the widget writes it, so that its
/// buttons work without the app.
struct NoteReading: Codable, Equatable {
  /// The open note. Nil shows the list.
  var note: UUID?
  var page = 0
  /// The first line on show of what is being said. Nil follows the newest words.
  var firstLine: Int?
  /// When any of these was last chosen.
  var chosenAt = Date.distantPast
  var copied: Copied?

  struct Copied: Codable, Equatable {
    let note: UUID
    let at: Date
    /// iOS can refuse, and then the clipboard has what it had.
    let worked: Bool

    /// How long its button says so.
    var end: Date { at + 2 }
  }

  static func read(isWide: Bool) -> NoteReading {
    guard let file = file(isWide: isWide), let data = try? Data(contentsOf: file) else {
      return NoteReading()
    }
    return (try? JSONDecoder().decode(NoteReading.self, from: data)) ?? NoteReading()
  }

  fileprivate func write(isWide: Bool) throws {
    guard let file = Self.file(isWide: isWide) else { return }
    try JSONEncoder().encode(self).write(to: file, options: .atomic)
  }

  private static func file(isWide: Bool) -> URL? {
    VoiceNote.folder?.appending(path: isWide ? "reading-wide.json" : "reading-small.json")
  }
}

// MARK: - The buttons
// iOS runs these in the widget's own process, and draws the widget again after each.

/// Opens a note at a page. Without a note, the list.
struct ReadNoteIntent: AppIntent {
  static let title: LocalizedStringResource = "Read a voice note"
  static let isDiscoverable = false

  @Parameter(title: "Note") var note: String?
  @Parameter(title: "Page") var page: Int
  @Parameter(title: "Wide") var isWide: Bool

  init() {}

  init(_ note: UUID?, page: Int = 0, isWide: Bool) {
    self.note = note?.uuidString
    self.page = page
    self.isWide = isWide
  }

  func perform() async throws -> some IntentResult {
    var reading = NoteReading.read(isWide: isWide)
    reading.note = note.flatMap(UUID.init(uuidString:))
    reading.page = page
    reading.chosenAt = .now
    try reading.write(isWide: isWide)
    return .result()
  }
}

/// Holds an earlier line of what is being said. Without a line, the newest words again.
struct LookBackIntent: AppIntent {
  static let title: LocalizedStringResource = "Look back at your words"
  static let isDiscoverable = false

  @Parameter(title: "Line") var line: Int?
  @Parameter(title: "Wide") var isWide: Bool

  init() {}

  init(to line: Int?, isWide: Bool) {
    self.line = line
    self.isWide = isWide
  }

  func perform() async throws -> some IntentResult {
    try NoteReading(firstLine: line, chosenAt: .now).write(isWide: isWide)
    return .result()
  }
}

struct CopyNoteIntent: AppIntent {
  static let title: LocalizedStringResource = "Copy a voice note"
  static let isDiscoverable = false
  /// Not on a locked iPhone, where iOS can show the widget too.
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Note") var note: String
  @Parameter(title: "Wide") var isWide: Bool

  init() {}

  init(_ note: UUID, isWide: Bool) {
    self.note = note.uuidString
    self.isWide = isWide
  }

  @MainActor func perform() async throws -> some IntentResult {
    guard let found = VoiceNote.read().notes.first(where: { $0.id.uuidString == note }) else {
      return .result()
    }
    let clipboard = UIPasteboard.general
    let before = clipboard.changeCount
    clipboard.string = found.text
    var reading = NoteReading.read(isWide: isWide)
    reading.copied = .init(note: found.id, at: .now, worked: clipboard.changeCount != before)
    try reading.write(isWide: isWide)
    return .result()
  }
}

/// Does nothing. Without a button under it, a tap on the widget opens the app.
struct StayIntent: AppIntent {
  static let title: LocalizedStringResource = "Stay on the Home Screen"
  static let isDiscoverable = false

  func perform() async throws -> some IntentResult { .result() }
}
