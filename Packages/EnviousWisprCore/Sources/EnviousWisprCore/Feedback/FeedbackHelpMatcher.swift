import Foundation

/// Optional follow-up destination shown alongside a local self-help suggestion.
public enum FeedbackHelpAction: Equatable, Hashable, Sendable {
  case openSetupCheck
  case openBluetoothGuide
  case openSettings

  public var buttonTitle: String {
    switch self {
    case .openSetupCheck:
      "Check setup"
    case .openBluetoothGuide:
      "Using Bluetooth earbuds"
    case .openSettings:
      "Open iOS Settings"
    }
  }
}

/// One offline self-help suggestion matched locally from the user's feedback draft.
public struct FeedbackHelpSuggestion: Identifiable, Equatable, Sendable {
  public let id: String
  public let title: String
  public let shortAnswer: String
  public let action: FeedbackHelpAction?

  public init(
    id: String,
    title: String,
    shortAnswer: String,
    action: FeedbackHelpAction? = nil
  ) {
    self.id = id
    self.title = title
    self.shortAnswer = shortAnswer
    self.action = action
  }
}

/// Deterministic, 100% offline matcher that surfaces relevant iOS self-help tips
/// for bug and general feedback drafts without network calls or AI inference.
public enum FeedbackHelpMatcher: Sendable {
  public static let minimumMessageLength = 12
  public static let maxSuggestions = 2

  public static func match(
    message: String,
    category: FeedbackCategory
  ) -> [FeedbackHelpSuggestion] {
    guard category == .bug || category == .general else { return [] }

    let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count >= minimumMessageLength else { return [] }
    guard FeedbackValidation.detectBlockedAPIKeyPrefix(in: trimmed) == nil else { return [] }

    let tokens = tokenize(trimmed)
    guard !tokens.isEmpty else { return [] }

    var scored: [(priority: Int, score: Int, suggestion: FeedbackHelpSuggestion)] = []
    for (priority, topic) in topics.enumerated() {
      var distinctScore = 0
      var matchedPrimary = false
      for signal in topic.signals {
        if signal.matches(tokens) {
          distinctScore += 1
          if signal.isPrimary {
            matchedPrimary = true
          }
        }
      }
      guard distinctScore > 0, matchedPrimary || distinctScore >= 2 else { continue }
      scored.append((priority: priority, score: distinctScore, suggestion: topic.suggestion))
    }

    scored.sort { lhs, rhs in
      if lhs.score != rhs.score {
        return lhs.score > rhs.score
      }
      if lhs.priority != rhs.priority {
        return lhs.priority < rhs.priority
      }
      return lhs.suggestion.id < rhs.suggestion.id
    }

    return Array(scored.prefix(maxSuggestions).map(\.suggestion))
  }

  // MARK: - Tokenization & Matching

  private static func tokenize(_ text: String) -> [String] {
    let lowered = text.lowercased()
    var tokens: [String] = []
    var current = ""

    for ch in lowered {
      if ch.isLetter || ch.isNumber {
        current.append(ch)
      } else if !current.isEmpty {
        tokens.append(current)
        current.removeAll(keepingCapacity: true)
      }
    }
    if !current.isEmpty {
      tokens.append(current)
    }
    return tokens
  }

  private enum TokenPattern: Sendable {
    case exact(Set<String>)
    case prefix(String)
    case phrase([String])

    func matches(_ tokens: [String]) -> Bool {
      switch self {
      case .exact(let words):
        return tokens.contains { words.contains($0) }
      case .prefix(let prefix):
        return tokens.contains { $0.hasPrefix(prefix) }
      case .phrase(let phraseTokens):
        guard !phraseTokens.isEmpty, tokens.count >= phraseTokens.count else { return false }
        let limit = tokens.count - phraseTokens.count
        for index in 0...limit {
          if tokens[index..<(index + phraseTokens.count)].elementsEqual(phraseTokens) {
            return true
          }
        }
        return false
      }
    }
  }

  private struct Signal: Sendable {
    let isPrimary: Bool
    let patterns: [TokenPattern]

    init(primary: Bool = true, _ patterns: TokenPattern...) {
      self.isPrimary = primary
      self.patterns = patterns
    }

    func matches(_ tokens: [String]) -> Bool {
      patterns.contains { $0.matches(tokens) }
    }
  }

  private struct Topic: Sendable {
    let suggestion: FeedbackHelpSuggestion
    let signals: [Signal]
  }

  private static let topics: [Topic] = [
    Topic(
      suggestion: FeedbackHelpSuggestion(
        id: "keyboard-missing",
        title: "Keyboard not showing up",
        shortAnswer:
          "Open iOS Settings, go to Keyboards, turn on EnviousWispr and Allow Full Access, then pick it with the globe key.",
        action: .openSettings
      ),
      signals: [
        Signal(.prefix("keyboard")),
        Signal(.phrase(["full", "access"])),
        Signal(.exact(["globe"])),
        Signal(primary: false, .exact(["allow", "allowed", "allowing", "allows"])),
        Signal(
          primary: false,
          .exact([
            "missing", "appear", "appears", "appearing", "appeared", "show", "shows", "showing",
            "shown",
          ])
        ),
        Signal(
          primary: false,
          .exact(["switch", "switching", "switched", "enable", "enabled", "enabling"])),
      ]
    ),
    Topic(
      suggestion: FeedbackHelpSuggestion(
        id: "mic-inactive",
        title: "Microphone key does nothing",
        shortAnswer:
          "Open Check setup to verify Microphone permission, Full Access, and speech language, or dictate from Home.",
        action: .openSetupCheck
      ),
      signals: [
        Signal(.exact(["mic", "mics"]), .prefix("microphon")),
        Signal(.prefix("record")),
        Signal(.exact(["silent", "silence", "silently", "mute", "muted"])),
        Signal(primary: false, .exact(["nothing", "unresponsive"])),
        Signal(primary: false, .exact(["permission", "permissions", "denied"])),
      ]
    ),
    Topic(
      suggestion: FeedbackHelpSuggestion(
        id: "bluetooth-routing",
        title: "Using Bluetooth earbuds",
        shortAnswer:
          "Pause a beat after tapping Dictate so Bluetooth wakes up. Keyboard mic follows iOS's active input and needs Full Access.",
        action: .openBluetoothGuide
      ),
      signals: [
        Signal(.prefix("bluetooth")),
        Signal(.exact(["airpods", "airpod"])),
        Signal(.exact(["earbuds", "earbud", "buds"])),
        Signal(
          .exact(["headset", "headsets", "headphones", "headphone", "earphones", "earphone"])),
        Signal(primary: false, .exact(["delay", "delayed", "cutoff", "routing", "route"])),
      ]
    ),
    Topic(
      suggestion: FeedbackHelpSuggestion(
        id: "language-download",
        title: "Speech language download stalled",
        shortAnswer:
          "On-device speech downloads can pause offline or off Wi-Fi. Open Check setup to inspect progress or retry.",
        action: .openSetupCheck
      ),
      signals: [
        Signal(.exact(["language", "languages", "locale", "locales"])),
        Signal(.prefix("download")),
        Signal(.exact(["offline"])),
        Signal(
          .exact([
            "spanish", "german", "french", "italian", "portuguese", "japanese", "korean",
            "chinese", "mandarin", "cantonese", "hindi", "arabic", "dutch", "russian",
            "turkish", "vietnamese", "swedish", "norwegian", "danish", "ukrainian",
            "finnish", "czech", "greek", "hebrew", "thai", "indonesian", "malay",
          ])
        ),
        Signal(
          primary: false, .exact(["stall", "stalls", "stalled", "stalling", "stuck", "waiting"])),
      ]
    ),
    Topic(
      suggestion: FeedbackHelpSuggestion(
        id: "polish-and-keys",
        title: "AI polish or Keychain setup",
        shortAnswer:
          "Open Check setup to see if EG-1 is still downloading, Keychain needs an unlock, or a provider key is missing.",
        action: .openSetupCheck
      ),
      signals: [
        Signal(.exact(["eg1"]), .phrase(["eg", "1"])),
        Signal(.prefix("polish")),
        Signal(.exact(["keychain"])),
        Signal(.phrase(["api", "key"]), .phrase(["api", "keys"])),
        Signal(
          .exact([
            "ollama", "openai", "gemini", "claude", "anthropic", "openrouter", "groq", "mistral",
          ])
        ),
        Signal(primary: false, .exact(["cleanup", "provider", "providers", "model", "models"])),
      ]
    ),
  ]
}
