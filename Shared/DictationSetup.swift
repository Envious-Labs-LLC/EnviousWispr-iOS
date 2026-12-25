import EnviousWisprCore
import EnviousWisprDictation

extension DictationSession {
  /// The app and the keyboard dictate the same way. Only the microphone differs.
  convenience init(microphone: any Microphone, owner: DictationActorKind) {
    let words = { @Sendable in CustomDictionaryStore.words(in: appGroup) }
    #if targetEnvironment(simulator)
      let speech = SimulatorSpeech()
    #else
      let speech = AppleSpeech(ownWords: words)
    #endif
    self.init(
      microphone: microphone,
      speech: CleanedSpeech(speech, ownWords: words),
      polisher: AIPolish(appGroup: appGroup),
      journal: DictationJournal(appGroup: appGroup, owner: owner))
  }
}
