import EnviousWisprCore
import EnviousWisprDictation
import Foundation

/// What the app, the keyboard and the history write with. Only the microphone differs.
enum DictationSetup {
  private static let ownWords = { @Sendable in CustomDictionaryStore.words(in: appGroup) }
  private static let packWords = { @Sendable in
    VocabularyPackSettingsStore(appGroup: appGroup)?.enabledPackWords() ?? []
  }

  static var speech: any SpeechTranscribing {
    #if targetEnvironment(simulator) && DEBUG
      SimulatorSpeech(appGroup: appGroup)
    #elseif targetEnvironment(simulator)
      SimulatorSpeech()
    #else
      AppleSpeech(ownWords: ownWords)
    #endif
  }
  /// Words while the person still speaks, for the voice note widget.
  static var liveSpeech: any LiveTranscribing {
    #if targetEnvironment(simulator) && DEBUG
      SimulatorSpeech(appGroup: appGroup)
    #elseif targetEnvironment(simulator)
      SimulatorSpeech()
    #else
      AppleSpeech(ownWords: ownWords)
    #endif
  }
  static var languages: any SpeechLanguageSource {
    #if targetEnvironment(simulator)
      SimulatorLanguages(appGroup: appGroup)
    #else
      AppleLanguages()
    #endif
  }
  static var choice: SpeechChoice { SpeechChoice(appGroup: appGroup) }
  static func requests(to recipient: OutsideRequests.Recipient) -> OutsideRequests {
    OutsideRequests(defaults: UserDefaults(suiteName: appGroup) ?? .standard, to: recipient)
  }
  static let cleanup = SpeechCleanup(
    ownWords: ownWords,
    packWords: packWords,
    cleanupSettings: { CleanupSettingsStore(appGroup: appGroup)?.read() ?? CleanupSettings() },
    snippets: { SnippetStore.vocabulary(in: appGroup) })
  static let polisher = AIPolish(appGroup: appGroup)
}

extension DictationSession {
  /// The button beside "Listening": for this recording, and from now on. The app, which may be
  /// on screen, hears of it.
  func switchLanguage(to next: Locale, saving choice: SpeechChoice) {
    choice.use(next)
    use(next)
    Announcement.languageChosen.post()
  }

  /// The model on this iPhone, where this process may run it.
  convenience init(
    microphone: any Microphone, owner: DictationActorKind,
    live: (any LiveTranscribing)? = nil, onDevice: (any OnDevicePolishing)? = nil,
    limits: Limits = Limits()
  ) {
    self.init(
      microphone: microphone, speech: DictationSetup.speech, live: live,
      cleanup: DictationSetup.cleanup,
      polisher: DictationSetup.polisher, onDevice: onDevice,
      journal: DictationJournal(
        appGroup: appGroup, owner: owner,
        // The keyboard says what the app is doing, and looks again when told.
        onChange: owner == .app ? { @Sendable in Announcement.dictationChanged.post() } : nil),
      limits: limits)
  }
}
