import EnviousWisprCore
import EnviousWisprDictation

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
  static let cleanup = SpeechCleanup(ownWords: ownWords)
  static let polisher = AIPolish(appGroup: appGroup)
}

extension DictationSession {
  convenience init(microphone: any Microphone, owner: DictationActorKind) {
    self.init(
      microphone: microphone, speech: DictationSetup.speech, cleanup: DictationSetup.cleanup,
      polisher: DictationSetup.polisher,
      journal: DictationJournal(appGroup: appGroup, owner: owner))
  }
}
