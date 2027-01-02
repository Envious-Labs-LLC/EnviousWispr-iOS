import AppIntents

/// Starts a dictation from anywhere on the iPhone, or finishes the one going on.
struct DictateIntent: AudioRecordingIntent, LiveActivityIntent {
  static let title: LocalizedStringResource = "Dictate"
  static let description = IntentDescription(
    "Starts a dictation, or finishes the one you started. Your words go to the clipboard, and the EnviousWispr keyboard types them or offers to insert them."
  )
  static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

  @Parameter(title: "Finish only", default: false)
  var finishOnly: Bool

  init() {}

  init(finishOnly: Bool) {
    self.finishOnly = finishOnly
  }

  @MainActor func perform() async throws -> some IntentResult {
    if finishOnly {
      DictationCommands.finish?()
      return .result()
    }
    try await DictationCommands.toggle?(
      { try await continueInForeground(alwaysConfirm: false) }, false)
    return .result()
  }
}

/// Starts a dictation without AI polish, or finishes the one going on.
struct DictateWithoutPolishIntent: AudioRecordingIntent, LiveActivityIntent {
  static let title: LocalizedStringResource = "Dictate without AI polish"
  static let description = IntentDescription(
    "Starts a dictation without AI polish, or finishes the one you started. Your words go to the clipboard, and the EnviousWispr keyboard types them or offers to insert them."
  )
  static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

  @MainActor func perform() async throws -> some IntentResult {
    try await DictationCommands.toggle?(
      { try await continueInForeground(alwaysConfirm: false) }, true)
    return .result()
  }
}

/// The button on the Lock Screen and in the Dynamic Island.
struct FinishDictationIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Finish dictation"
  static let isDiscoverable = false
  static let supportedModes: IntentModes = [.background]

  @MainActor func perform() async throws -> some IntentResult {
    DictationCommands.finish?()
    return .result()
  }
}

/// Cancels the active dictation from the Lock Screen or Dynamic Island without saving words.
struct CancelDictationIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Cancel dictation"
  static let isDiscoverable = false
  static let supportedModes: IntentModes = [.background]

  @MainActor func perform() async throws -> some IntentResult {
    await DictationCommands.cancel?()
    return .result()
  }
}

/// Copies the most recent finished dictation to the local clipboard without opening the app.
struct CopyLastDictationIntent: AppIntent {
  static let title: LocalizedStringResource = "Copy last dictation"
  static let description = IntentDescription(
    "Copies your most recent finished dictation to this iPhone's clipboard."
  )
  static let supportedModes: IntentModes = [.background]

  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    if try await DictationCommands.copyLastDictation?() == true {
      return .result(dialog: "Copied your last dictation.")
    }
    return .result(dialog: "No dictation to copy yet.")
  }
}

/// iOS runs these intents in the app, which fills this in as it launches. The widgets only name
/// them.
@MainActor enum DictationCommands {
  typealias OpenApp = @MainActor () async throws -> Void
  static var toggle: (@MainActor (_ openApp: OpenApp, _ skipPolish: Bool) async throws -> Void)?
  static var finish: (@MainActor () -> Void)?
  static var cancel: (@MainActor () async -> Void)?
  /// The two buttons of the voice note widget.
  static var recordNote: (@MainActor (_ openApp: OpenApp) async throws -> Void)?
  static var finishNote: (@MainActor () async -> Void)?
  static var copyLastDictation: (@MainActor () async throws -> Bool)?
}
