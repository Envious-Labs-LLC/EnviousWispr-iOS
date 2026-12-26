import EnviousWisprDictation
import Observation
import UIKit
import os

/// The one dictation this keyboard process runs. iOS makes a new controller each time the
/// keyboard comes up, often in the same process, so the recorder lives here.
@MainActor @Observable final class KeyboardDictation {
  static let shared = KeyboardDictation()

  private(set) var session: DictationSession?
  /// Words from a recording the person left, until they tap Insert.
  var waitingText: String? { session?.waitingText }
  /// Languages whose files are on the iPhone. The keyboard never downloads one.
  private var downloaded: Set<String> = []
  @ObservationIgnored private let choice = DictationSetup.choice

  /// Beside "Listening", for someone who speaks more than one language.
  var languageSwitch: LanguageSwitch? {
    guard let session, session.isRecording else { return nil }
    return LanguageSwitch(
      current: session.locale, languages: choice.languages,
      downloaded: downloaded)
  }

  func switchLanguage() {
    guard let next = languageSwitch?.next else { return }
    session?.switchLanguage(to: next, saving: choice)
  }

  @ObservationIgnored private var microphone: WebMicrophone?
  /// The keyboard on screen.
  @ObservationIgnored private weak var keyboard: KeyboardViewController?
  /// Where the current recording may type by itself: the field it began in, until the person
  /// leaves that keyboard.
  @ObservationIgnored private var field: UUID?

  func appeared(in keyboard: KeyboardViewController) {
    // A recording never carries over from another keyboard, however that one went away.
    if self.keyboard !== keyboard { endRecording() }
    self.keyboard = keyboard
    guard keyboard.hasFullAccess else { return }
    KeyboardSetup.markDone()
    if let microphone {
      microphone.move(to: keyboard.view)
    } else {
      prepareToRecord(in: keyboard.view)
    }
    Task { await session?.recover() }
    // The app may have downloaded one since this keyboard was last up.
    Task { downloaded = await DictationSetup.languages.downloaded() }
  }

  /// Leaving mid-sentence keeps the words. They wait behind Insert, even back in the same field.
  func left(_ keyboard: KeyboardViewController) {
    // iOS can report the old keyboard leaving after the new one has come up.
    guard self.keyboard == nil || self.keyboard === keyboard else { return }
    // A message that was on screen has been seen and means nothing in the next field. One about
    // a recording that failed after its keyboard left still has to be shown.
    if self.keyboard != nil { messageSeen() }
    endRecording()
  }

  private func endRecording() {
    keyboard = nil
    field = nil
    session?.finish(atOnce: true)
  }

  func microphoneTapped(in keyboard: KeyboardViewController) {
    if session == nil { appeared(in: keyboard) }
    guard let session, !session.isWriting else { return }
    if session.isRecording {
      session.finish()
    } else if session.unfinishedAudio != nil {
      session.retry()
    } else {
      self.keyboard = keyboard
      field = keyboard.textDocumentProxy.documentIdentifier
      session.start(locale: choice.current)
    }
  }

  /// Ends what the strip is showing: a dictation, a message about one, or words that wait.
  func dismiss() {
    guard let session else { return }
    guard session.phase == .idle else { return session.cancel() }
    // The words that wait are what the strip shows first.
    if session.waitingText != nil {
      session.forgetWaitingText()
    } else {
      session.forgetPolishProblem()
      session.forgetTimeLimit()
    }
  }

  /// Puts a message away, unless it is about words that can still be saved.
  func messageSeen() {
    guard let session else { return }
    session.forgetPolishProblem()
    session.forgetTimeLimit()
    guard case .failed = session.phase, session.unfinishedAudio == nil else { return }
    session.cancel()
  }

  func insertWaitingText(in keyboard: KeyboardViewController) {
    session?.insertWaitingText {
      keyboard.insert($0)
      // The app's card says where its words are. Words a keyboard made say nothing about those.
      if session?.offersWordsOfTheApp == true { Announcement.wordsInserted.post() }
    }
  }

  private func prepareToRecord(in view: UIView) {
    let microphone = WebMicrophone(host: view)
    let session = DictationSession(microphone: microphone, owner: .keyboard)
    session.deliver = { [weak self] in self?.typeIntoField($0) ?? false }
    session.hasRoomToRecord = { [weak self] in self?.hasRoomToRecord() ?? true }
    self.microphone = microphone
    self.session = session
    // The person may dictate with the Action button while this keyboard is up.
    Announcement.wordsWaiting.whenPosted { [weak session] in Task { await session?.recover() } }
    Task { [weak self, session] in
      for await limit in Observations({ session.timeLimit }) { self?.tell(of: limit) }
    }
  }

  /// A buzz as the last minute begins, and one more once the limit has turned the microphone off.
  /// Only the second is also spoken: the microphone would hear VoiceOver, so during the recording
  /// the buzz and the text on the strip carry the warning.
  private func tell(of limit: DictationSession.TimeLimit?) {
    guard let limit, let keyboard else { return }
    // iOS lets a keyboard vibrate only with Full Access.
    if keyboard.hasFullAccess {
      UINotificationFeedbackGenerator(view: keyboard.view).notificationOccurred(.warning)
    }
    if limit == .reached { UIAccessibility.announce(LimitWording.reached) }
  }

  /// iOS ends a keyboard that uses too much memory, even in the middle of a sentence.
  private func hasRoomToRecord() -> Bool {
    if Self.hasMemoryLeft { return true }
    keyboard?.makeRoom()
    return Self.hasMemoryLeft
  }

  /// A dictation may take 20 MB more than a keyboard at rest. iOS says 0 when it does not know,
  /// as in the Simulator.
  private static var hasMemoryLeft: Bool {
    let left = os_proc_available_memory()
    return left == 0 || left >= 20 << 20
  }

  /// False when the field the recording began in is gone.
  private func typeIntoField(_ text: String) -> Bool {
    guard let keyboard, let field, keyboard.textDocumentProxy.documentIdentifier == field else {
      return false
    }
    keyboard.insert(text)
    return true
  }
}
