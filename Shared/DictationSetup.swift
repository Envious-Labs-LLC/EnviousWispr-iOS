import EnviousWisprCore
import EnviousWisprDictation
import Foundation

/// What the app, the keyboard and the history write with. Only the microphone differs.
enum DictationSetup {
  private static let ownWords = { @Sendable in CustomDictionaryStore.words(in: appGroup) }

  static var speech: any SpeechTranscribing {
    #if targetEnvironment(simulator)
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
  static let cleanup = SpeechCleanup(
    ownWords: ownWords, isOn: { CleanupSettingsStore(appGroup: appGroup)?.read().isOn ?? true })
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

  convenience init(
    microphone: any Microphone, owner: DictationActorKind, limits: Limits = Limits()
  ) {
    self.init(
      microphone: microphone, speech: DictationSetup.speech, cleanup: DictationSetup.cleanup,
      polisher: DictationSetup.polisher,
      journal: DictationJournal(appGroup: appGroup, owner: owner), limits: limits)
  }
}
