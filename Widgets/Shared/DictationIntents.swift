import AppIntents

/// Starts a dictation from anywhere on the iPhone, or finishes the one going on.
struct DictateIntent: AudioRecordingIntent, LiveActivityIntent {
  static let title: LocalizedStringResource = "Dictate"
  static let description = IntentDescription(
    "Starts a dictation, or finishes the one you started. Your words go to the clipboard, and the EnviousWispr keyboard types them or offers to insert them."
  )
  static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

  @MainActor func perform() async throws -> some IntentResult {
    try await DictationCommands.toggle?({ try await continueInForeground(alwaysConfirm: false) })
    return .result()
  }
}

/// The button on the Lock Screen and in the Dynamic Island.
struct FinishDictationIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Finish dictation"
  static let isDiscoverable = false

  @MainActor func perform() async throws -> some IntentResult {
    DictationCommands.finish?()
    return .result()
  }
}

/// iOS runs these intents in the app, which fills this in as it launches. The widgets only name
/// them.
@MainActor enum DictationCommands {
  typealias OpenApp = @MainActor () async throws -> Void
  static var toggle: (@MainActor (_ openApp: OpenApp) async throws -> Void)?
  static var finish: (@MainActor () -> Void)?
  /// The two buttons of the voice note widget.
  static var recordNote: (@MainActor (_ openApp: OpenApp) async throws -> Void)?
  static var finishNote: (@MainActor () async -> Void)?
}
