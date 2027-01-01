import Foundation

/// A single highlight shown on the What's New page for a release.
public struct WhatsNewEntry: Identifiable, Equatable, Sendable {
  public let id: String
  public let symbol: String
  public let title: String
  public let summary: String
  public let version: String

  public init(
    id: String,
    symbol: String,
    title: String,
    summary: String,
    version: String
  ) {
    self.id = id
    self.symbol = symbol
    self.title = title
    self.summary = summary
    self.version = version
  }
}

/// Static release highlights for the iOS app.
public enum WhatsNewContent: Sendable {
  /// Matches `MARKETING_VERSION` in `Project.swift`.
  public static let currentVersion = "0.1.0"

  public static let releasesURLString =
    "https://github.com/Envious-Labs-LLC/EnviousWispr-iOS/releases"

  public static let entries: [WhatsNewEntry] = [
    WhatsNewEntry(
      id: "keyboard-dictation",
      symbol: "mic.fill",
      title: "Dictation inside your keyboard",
      summary:
        "Tap or hold the microphone key above the keyboard to dictate in apps that support custom keyboards, with speech recognition running on your iPhone.",
      version: "0.1.0"
    ),
    WhatsNewEntry(
      id: "typing-keyboard",
      symbol: "keyboard",
      title: "A complete typing keyboard",
      summary:
        "Type, swipe, and pick suggestions with autocorrect, automatic capitals, double space period, and optional key vibration.",
      version: "0.1.0"
    ),
    WhatsNewEntry(
      id: "dictate-from-anywhere",
      symbol: "square.grid.2x2",
      title: "Dictate from anywhere",
      summary:
        "Start from the app, the Home Screen widget, Control Center, Shortcuts, or the Action button, with a Live Activity while recording.",
      version: "0.1.0"
    ),
    WhatsNewEntry(
      id: "dictionary-and-snippets",
      symbol: "character.book.closed",
      title: "Custom words and snippets",
      summary:
        "Save names and spellings, import or export your word list, learn words you fix, and expand spoken snippets.",
      version: "0.1.0"
    ),
    WhatsNewEntry(
      id: "ai-polish",
      symbol: "sparkles",
      title: "Optional AI polish",
      summary:
        "Clean up wording locally on your iPhone with EG-1, or send selected text using your own OpenAI, Gemini, or Claude key in Keychain.",
      version: "0.1.0"
    ),
    WhatsNewEntry(
      id: "appearance-and-accessibility",
      symbol: "circle.lefthalf.filled",
      title: "Light, dark, and system appearance",
      summary:
        "Follow your iPhone look or pin light or dark mode across the app and keyboard, with Dynamic Type and VoiceOver labels.",
      version: "0.1.0"
    ),
  ]

  public static func entries(for version: String) -> [WhatsNewEntry] {
    guard !version.isEmpty else { return [] }
    return entries.filter { $0.version == version }
  }
}

/// Tracks which app version's What's New notes the user has already opened.
public struct WhatsNewStore: Sendable {
  public static let lastSeenVersionKey = "whatsNew.lastSeenVersion"

  // `UserDefaults` is documented thread-safe by Apple across threads and queues.
  nonisolated(unsafe) private let defaults: UserDefaults
  private let entriesForVersion: @Sendable (String) -> [WhatsNewEntry]

  public init(
    defaults: UserDefaults = .standard,
    entriesForVersion: @escaping @Sendable (String) -> [WhatsNewEntry] = WhatsNewContent.entries(
      for:)
  ) {
    self.defaults = defaults
    self.entriesForVersion = entriesForVersion
  }

  public var lastSeenVersion: String? {
    defaults.string(forKey: Self.lastSeenVersionKey)
  }

  public static func hasUnread(
    currentVersion: String,
    lastSeenVersion: String?,
    entriesForVersion: (String) -> [WhatsNewEntry] = WhatsNewContent.entries(for:)
  ) -> Bool {
    !currentVersion.isEmpty
      && !entriesForVersion(currentVersion).isEmpty
      && lastSeenVersion != currentVersion
  }

  public func hasUnread(currentVersion: String) -> Bool {
    Self.hasUnread(
      currentVersion: currentVersion,
      lastSeenVersion: lastSeenVersion,
      entriesForVersion: entriesForVersion
    )
  }

  public func markSeen(currentVersion: String) {
    guard !currentVersion.isEmpty else { return }
    defaults.set(currentVersion, forKey: Self.lastSeenVersionKey)
  }

  public func reset() {
    defaults.removeObject(forKey: Self.lastSeenVersionKey)
  }
}
