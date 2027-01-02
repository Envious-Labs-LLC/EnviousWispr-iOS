import Foundation

/// A top-level app tab opened by Settings search.
public enum SettingsSearchTab: Equatable, Hashable, Sendable {
  case home
  case dictionary
  case aiPolish
}

/// Resolved navigation action for a Settings search entry.
public enum SettingsSearchRoute: Equatable, Hashable, Sendable {
  case scrollInline(String)
  case switchTab(SettingsSearchTab)
  case push(SettingsSearchDestination)

  public var accessorySymbol: String {
    switch self {
    case .scrollInline: "arrow.down.circle"
    case .switchTab: "arrow.up.right"
    case .push: "chevron.right"
    }
  }
}

/// A screen or tab that Settings search can open.
public enum SettingsSearchDestination: Equatable, Hashable, Sendable {
  case anywhere
  case language
  case typing
  case appearance
  case microphone
  case otherAudio
  case silenceStop
  case selfLearning
  case setupCheck
  case bluetoothGuide
  case whatsNew
  case transcribeFile
  case vocabularyPacks
  case help
  case acknowledgements
  case tabHome
  case tabDictionary
  case tabAIPolish

  /// Resolved navigation action shared by the row accessory and tap handler.
  public var route: SettingsSearchRoute {
    switch self {
    case .appearance: .scrollInline("appearance")
    case .otherAudio: .scrollInline("otherAudio")
    case .silenceStop: .scrollInline("silenceStop")
    case .tabHome: .switchTab(.home)
    case .tabDictionary: .switchTab(.dictionary)
    case .tabAIPolish: .switchTab(.aiPolish)
    case .anywhere, .language, .typing, .microphone, .selfLearning, .setupCheck, .bluetoothGuide,
      .whatsNew, .transcribeFile, .vocabularyPacks, .help, .acknowledgements:
      .push(self)
    }
  }

  /// Scroll target ID for inline cards on the root Settings screen; `nil` for pushed screens or
  /// tabs.
  public var inlineScrollID: String? {
    guard case .scrollInline(let scrollID) = route else { return nil }
    return scrollID
  }
}

/// One searchable entry for a real Settings screen, control group, or app tab.
public struct SettingsSearchEntry: Identifiable, Equatable, Sendable {
  public let id: String
  public let title: String
  public let subtitle: String
  public let symbol: String
  public let destination: SettingsSearchDestination
  public let keywords: [String]

  public init(
    id: String,
    title: String,
    subtitle: String,
    symbol: String,
    destination: SettingsSearchDestination,
    keywords: [String]
  ) {
    self.id = id
    self.title = title
    self.subtitle = subtitle
    self.symbol = symbol
    self.destination = destination
    self.keywords = keywords
  }
}

/// Catalog and ranking search for Settings and top-level app destinations.
public enum SettingsSearchCatalog: Sendable {
  public static let all: [SettingsSearchEntry] = entries(hasActionButton: true)
  private static let withoutActionButton: [SettingsSearchEntry] = entries(hasActionButton: false)

  private static func entries(hasActionButton: Bool) -> [SettingsSearchEntry] {
    [
      SettingsSearchEntry(
        id: "anywhere",
        title: "Dictate from anywhere",
        subtitle: hasActionButton
          ? "Use the Action button, Control Center, or a widget"
          : "Use Control Center or a widget",
        symbol: "mic.fill",
        destination: .anywhere,
        keywords: (hasActionButton ? ["action button"] : []) + [
          "control center", "widget", "shortcut", "siri", "outside app", "lock screen",
          "standby", "voice note",
        ]
      ),
      SettingsSearchEntry(
        id: "language",
        title: "Speech language",
        subtitle: "Choose, add, download, or remove dictation languages",
        symbol: "character.bubble",
        destination: .language,
        keywords: [
          "language", "languages", "locale", "multilingual", "download", "replace",
          "speech", "english", "spanish", "french", "german", "uk", "british", "en-gb",
          "retry", "offline",
        ]
      ),
      SettingsSearchEntry(
        id: "typing",
        title: "Typing",
        subtitle: "Autocorrect, swipe, and haptics",
        symbol: "keyboard",
        destination: .typing,
        keywords: [
          "keyboard", "autocorrect", "automatic capitals", "capitals", "double space period",
          "double space", "period", "swipe typing", "glide", "smart punctuation", "smart quotes",
          "smart dashes", "key vibration", "vibration", "haptics", "practice",
          "try the keyboard", "insert last", "emoji panel",
        ]
      ),
      SettingsSearchEntry(
        id: "appearance",
        title: "Appearance",
        subtitle: "Switch between System, Light, and Dark for app and keyboard",
        symbol: "circle.lefthalf.filled",
        destination: .appearance,
        keywords: [
          "theme", "dark", "dark mode", "light", "light mode", "system", "night", "look",
          "colors", "colours",
        ]
      ),
      SettingsSearchEntry(
        id: "other-audio",
        title: "Other audio while dictating",
        subtitle: "Pause, turn down, or keep playing podcasts and music",
        symbol: "speaker.wave.2",
        destination: .otherAudio,
        keywords: [
          "other audio", "audio", "pause", "turn down", "duck", "keep playing", "mix",
          "podcast", "podcasts", "music", "spotify", "media", "background audio", "volume",
        ]
      ),
      SettingsSearchEntry(
        id: "silence-stop",
        title: "Auto-stop on silence",
        subtitle: "Finish dictation after a pause",
        symbol: "timer",
        destination: .silenceStop,
        keywords: [
          "silence", "auto stop", "stop dictation", "hands free", "pause", "delay",
          "2 seconds", "3 seconds", "5 seconds",
        ]
      ),
      SettingsSearchEntry(
        id: "self-learning",
        title: "Words it learns",
        subtitle: "Turn on Learn words I fix or reset learned blocks",
        symbol: "character.book.closed",
        destination: .selfLearning,
        keywords: [
          "learned", "learn words i fix", "learn words", "self learning", "undo",
          "reset learned blocks", "blocks", "corrections", "names", "full access",
        ]
      ),
      SettingsSearchEntry(
        id: "setup-check",
        title: "Check setup",
        subtitle: "Microphone, keyboard, speech language, and AI polish readiness",
        symbol: "checkmark.shield",
        destination: .setupCheck,
        keywords: [
          "check setup", "setup", "diagnostics", "health", "permissions", "status",
          "troubleshoot", "readiness", "microphone", "keyboard",
        ]
      ),
      SettingsSearchEntry(
        id: "bluetooth-guide",
        title: "Using Bluetooth earbuds",
        subtitle: "Tips for AirPods and wireless mics while dictating",
        symbol: "headphones",
        destination: .bluetoothGuide,
        keywords: [
          "bluetooth", "airpods", "earbuds", "headphones", "headset", "mic", "wireless",
        ]
      ),
      SettingsSearchEntry(
        id: "microphone",
        title: "Microphone",
        subtitle: hasActionButton
          ? "Choose the mic for the app, Action button, Control Center, or widgets"
          : "Choose the mic for the app, Control Center, or widgets",
        symbol: "mic",
        destination: .microphone,
        keywords: (hasActionButton ? ["action button"] : []) + [
          "microphone", "mic", "input", "audio input", "airpods", "bluetooth",
          "headset", "earbuds", "usb", "built in", "automatic", "wired",
        ]
      ),
      SettingsSearchEntry(
        id: "whats-new",
        title: "What's new",
        subtitle: "Release highlights and recent updates",
        symbol: "gift",
        destination: .whatsNew,
        keywords: [
          "what's new", "whats new", "release notes", "changelog", "updates", "version",
        ]
      ),
      SettingsSearchEntry(
        id: "transcribe-file",
        title: "Transcribe a file",
        subtitle: "Turn an audio or video file into text and subtitles",
        symbol: "waveform.and.magnifyingglass",
        destination: .transcribeFile,
        keywords: [
          "transcribe", "transcribe a file", "audio file", "video", "mp3", "m4a", "mp4",
          "wav", "subtitles", "srt", "webvtt", "vtt",
        ]
      ),
      SettingsSearchEntry(
        id: "vocabulary-packs",
        title: "Vocabulary packs",
        subtitle: "Boost words for tech, medical, legal, brands, and names",
        symbol: "books.vertical",
        destination: .vocabularyPacks,
        keywords: [
          "vocabulary packs", "packs", "medical", "legal", "tech", "brands", "names",
          "domain", "word lists",
        ]
      ),
      SettingsSearchEntry(
        id: "help",
        title: "Help and privacy",
        subtitle: "Troubleshooting, setup info, privacy, email support, and version",
        symbol: "questionmark.circle",
        destination: .help,
        keywords: [
          "help", "privacy", "privacy policy", "troubleshoot", "microphone",
          "keyboard missing", "full access", "audio", "email", "email us", "support",
          "setup info", "copy setup info", "diagnostics", "feedback", "contact",
          "write to us", "source code", "github", "version", "keyboard memory",
          "the keyboard does not show up", "the microphone key does nothing",
        ]
      ),
      SettingsSearchEntry(
        id: "acknowledgements",
        title: "Acknowledgements",
        subtitle: "Third-party software and model licenses",
        symbol: "doc.text",
        destination: .acknowledgements,
        keywords: [
          "licenses", "licences", "third party", "notices", "gpl", "open source", "credits",
          "eg-1 license",
        ]
      ),
      SettingsSearchEntry(
        id: "tab-home",
        title: "Home",
        subtitle: "Browse, search, copy, repolish, or delete past dictations",
        symbol: "house",
        destination: .tabHome,
        keywords: [
          "history", "dictations", "past dictations", "transcripts", "search history",
          "search your history", "copy", "repolish", "polish again", "write again",
          "try another", "clean up only", "delete all", "retention", "keep unsent recordings",
          "listen", "playback", "dictate without ai polish", "try again",
        ]
      ),
      SettingsSearchEntry(
        id: "tab-dictionary",
        title: "Dictionary",
        subtitle: "Custom words, Heard as spellings, import and export, and snippets",
        symbol: "character.book.closed",
        destination: .tabDictionary,
        keywords: [
          "dictionary", "custom words", "vocabulary", "names", "heard as", "aliases",
          "heard as suggestions", "strictness", "match", "import", "import file",
          "contacts", "import from contacts", "quick add", "shortcut", "export",
          "export words", "export plain text", "paste words", "bulk delete", "snippets",
          "spoken shortcut", "backslash", "trigger", "keyword", "day", "month", "year",
          "placeholders",
        ]
      ),
      SettingsSearchEntry(
        id: "tab-ai-polish",
        title: "AI polish",
        subtitle:
          "EG-1 on-device model, memory policy, cellular downloads, API keys, and cleanup",
        symbol: "sparkles",
        destination: .tabAIPolish,
        keywords: [
          "ai", "polish", "eg-1", "eg1", "on-device", "local model", "remove eg-1",
          "keep model in memory", "unload", "unload right away", "keep loaded in app",
          "download on cellular", "cellular", "cloud", "with your own key", "api key",
          "save key", "remove key", "byok", "openai", "chatgpt", "gpt", "gemini",
          "google", "claude", "anthropic", "clean up my words", "cleanup", "filler",
          "um", "uh", "numbers", "casual mode", "spoken emoji", "say punctuation",
          "without ai polish",
        ]
      ),
    ]
  }

  /// Case-insensitive whitespace-tokenized AND search over title, subtitle, and keywords.
  /// Exact and prefix title matches rank ahead of subtitle and keyword matches.
  public static func search(_ query: String, hasActionButton: Bool = true) -> [SettingsSearchEntry]
  {
    let trimmed = normalized(query)
    guard !trimmed.isEmpty else { return [] }
    let tokens =
      trimmed
      .split(whereSeparator: \.isWhitespace)
      .map(String.init)
      .filter { $0.contains { $0.isLetter || $0.isNumber } }
    guard !tokens.isEmpty else { return [] }

    let normalizedQuery = tokens.joined(separator: " ")
    let catalog = hasActionButton ? all : withoutActionButton
    var ranked: [(tier: Int, index: Int, entry: SettingsSearchEntry)] = []
    for (index, entry) in catalog.enumerated() {
      guard let tier = matchTier(for: entry, query: normalizedQuery, tokens: tokens) else {
        continue
      }
      ranked.append((tier, index, entry))
    }

    ranked.sort { lhs, rhs in
      if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
      return lhs.index < rhs.index
    }
    return ranked.map(\.entry)
  }

  private static func matchTier(
    for entry: SettingsSearchEntry,
    query: String,
    tokens: [String]
  ) -> Int? {
    let title = normalized(entry.title)
    let subtitle = normalized(entry.subtitle)
    let keywords = entry.keywords.map(normalized)

    for token in tokens {
      let matches =
        title.contains(token)
        || subtitle.contains(token)
        || keywords.contains { $0.contains(token) }
      if !matches { return nil }
    }

    if title == query { return 0 }
    if title.hasPrefix(query) { return 1 }
    if title.contains(query) { return 2 }

    let titleWords = words(in: title)
    if tokens.allSatisfy({ token in titleWords.contains { $0.hasPrefix(token) } }) { return 3 }
    if tokens.allSatisfy({ title.contains($0) }) { return 4 }

    if keywords.contains(query) { return 5 }
    if keywords.contains(where: { $0.hasPrefix(query) }) { return 6 }

    let keywordWords = keywords.flatMap(words(in:))
    if tokens.allSatisfy({ token in keywordWords.contains { $0.hasPrefix(token) } }) { return 7 }

    if subtitle.contains(query) { return 8 }
    return 9
  }

  private static func normalized(_ text: String) -> String {
    text
      .lowercased()
      .replacingOccurrences(of: "\u{2019}", with: "'")
      .replacingOccurrences(of: "-", with: " ")
      .replacingOccurrences(of: "\u{2010}", with: " ")
      .replacingOccurrences(of: "\u{2011}", with: " ")
      .split(whereSeparator: \.isWhitespace)
      .joined(separator: " ")
  }

  private static func words(in text: String) -> [String] {
    text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
  }
}
