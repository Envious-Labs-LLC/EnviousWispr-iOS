import AppIntents

/// The widget's microphone. It only ever starts: the button can stay on screen for a moment after
/// the recording began, and a second tap is no wish to end it.
struct RecordVoiceNoteIntent: AudioRecordingIntent, LiveActivityIntent {
  static let title: LocalizedStringResource = "Record a voice note"
  static let isDiscoverable = false
  static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

  @MainActor func perform() async throws -> some IntentResult {
    try await DictationCommands.recordNote?({
      try await continueInForeground(alwaysConfirm: false)
    })
    return .result()
  }
}

/// The widget's Stop. It only ever finishes, and takes until the words are there: iOS draws the
/// widget again by itself once this is done.
///
/// Nothing is played. iOS runs this kind in the app too, where the recording is. After a
/// `LiveActivityIntent` it would wait three seconds for a Live Activity to start, with the widget
/// frozen, and an `AudioRecordingIntent` would run in the widget's own process.
struct FinishVoiceNoteIntent: AudioPlaybackIntent {
  static let title: LocalizedStringResource = "Finish the voice note"
  static let isDiscoverable = false

  @MainActor func perform() async throws -> some IntentResult {
    await DictationCommands.finishNote?()
    return .result()
  }
}
