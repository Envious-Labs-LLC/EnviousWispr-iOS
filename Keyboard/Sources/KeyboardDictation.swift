import EnviousWisprDictation
import Observation
import UIKit

/// The one dictation this keyboard process runs. iOS makes a new controller each time the
/// keyboard comes up, often in the same process, so the recorder and any waiting words live here.
@MainActor @Observable final class KeyboardDictation {
  static let shared = KeyboardDictation()

  private(set) var session: DictationSession?
  /// Words from a recording the person left, until they tap Insert.
  private(set) var waitingText: String?

  @ObservationIgnored private var microphone: WebMicrophone?
  /// Where the current recording may type by itself: the keyboard and the field it began in.
  @ObservationIgnored private weak var keyboard: KeyboardViewController?
  @ObservationIgnored private var field: UUID?

  func appeared(in keyboard: KeyboardViewController) {
    guard keyboard.hasFullAccess else { return }
    if let microphone {
      microphone.move(to: keyboard.view)
    } else {
      prepareToRecord(in: keyboard.view)
    }
  }

  /// Leaving mid-sentence keeps the words. They wait behind Insert, even back in the same field.
  func left(_ keyboard: KeyboardViewController) {
    // iOS can report the old keyboard leaving after the new one has started recording.
    guard self.keyboard == nil || self.keyboard === keyboard else { return }
    self.keyboard = nil
    field = nil
    guard let session else { return }
    if case .failed = session.phase, session.unfinishedAudio == nil {
      // The message has been seen and means nothing in the next field.
      session.cancel()
    } else {
      session.finish()
    }
  }

  func microphoneTapped(in keyboard: KeyboardViewController) {
    if session == nil { appeared(in: keyboard) }
    guard let session, session.phase != .transcribing else { return }
    if session.isRecording {
      session.finish()
    } else if session.unfinishedAudio != nil {
      session.retry()
    } else {
      self.keyboard = keyboard
      field = keyboard.textDocumentProxy.documentIdentifier
      session.start(locale: .current)
    }
  }

  /// Ends what the strip is showing: a dictation, a message about one, or words that wait.
  func dismiss() {
    if let session, session.phase != .idle { session.cancel() } else { waitingText = nil }
  }

  /// Typing on puts a message away, unless it is about words that can still be saved.
  func typed() {
    guard let session, case .failed = session.phase, session.unfinishedAudio == nil else { return }
    session.cancel()
  }

  func takeWaitingText() -> String? {
    defer { waitingText = nil }
    return waitingText
  }

  private func prepareToRecord(in view: UIView) {
    let microphone = WebMicrophone(host: view)
    #if targetEnvironment(simulator)
      let speech = SimulatorSpeech()
    #else
      let speech = AppleSpeech()
    #endif
    let session = DictationSession(microphone: microphone, speech: speech)
    session.onText = { [weak self] in self?.deliver($0) }
    self.microphone = microphone
    self.session = session
  }

  private func deliver(_ text: String) {
    if let keyboard, keyboard.textDocumentProxy.documentIdentifier == field {
      keyboard.insert(text)
    } else {
      waitingText = (waitingText ?? "") + InsertionSpacing.text(text, after: waitingText)
    }
  }
}
