import EnviousWisprCore
import EnviousWisprDictation

extension DictationSession {
  /// The app and the keyboard dictate the same way. Only the microphone differs.
  convenience init(microphone: any Microphone, owner: DictationActorKind) {
    #if targetEnvironment(simulator)
      let speech = SimulatorSpeech()
    #else
      let speech = AppleSpeech()
    #endif
    self.init(
      microphone: microphone, speech: CleanedSpeech(speech), polisher: AIPolish(appGroup: appGroup),
      journal: DictationJournal(appGroup: appGroup, owner: owner))
  }
}
