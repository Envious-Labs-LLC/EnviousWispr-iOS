import AVFAudio
import EnviousWisprDictation
import Observation
import UIKit
import UniformTypeIdentifiers

/// Dictation without the keyboard: from the app, the Action button or Control Center. The words go
/// to the clipboard, and the keyboard offers to insert them.
@MainActor @Observable final class AppDictation {
  static let shared = AppDictation()

  let session: DictationSession
  /// What was said last.
  private(set) var words: String?
  private(set) var isCopied = false
  /// Why it was not polished.
  private(set) var note: String?

  @ObservationIgnored private let indicator = DictationIndicator()
  /// Words arrived that nobody has been told about.
  @ObservationIgnored private var hasNews = false
  @ObservationIgnored private var backgroundTime: BackgroundTime?

  private init() {
    #if targetEnvironment(simulator)
      let microphone = SimulatorMicrophone()
    #else
      let microphone = EngineMicrophone()
    #endif
    session = DictationSession(
      microphone: microphone, owner: .app, onDevice: OnDevicePolish.model)
    session.deliver = { [weak self] in
      self?.take($0)
      // They also wait for the keyboard.
      return false
    }
  }

  /// Called as the app launches, for a person or for the Action button.
  func prepare() {
    // Also notes the iPhone's language for the keyboard.
    Task { await LanguageList.app.refresh() }
    Announcement.languageChosen.whenPosted { LanguageList.app.reread() }
    DictationCommands.toggle = { [weak self] in try await self?.toggle(openApp: $0) }
    DictationCommands.finish = { [weak self] in self?.finish() }
    // Whatever an app that iOS closed left on the Lock Screen.
    indicator.clear()
    indicator.onRemoved = { [weak self] in self?.finishIfUnseen() }
    Task { [weak self] in
      let left = NotificationCenter.default.notifications(
        named: UIApplication.didEnterBackgroundNotification)
      for await _ in left.map({ _ in }) { self?.finishIfUnseen() }
    }
    Task { [weak self, session] in
      for await phase in Observations({ session.phase }) { self?.show(phase) }
    }
  }

  func toggle(openApp: DictationCommands.OpenApp = {}) async throws {
    guard !session.isRecording else { return finish() }
    guard !session.isWriting else { return }
    indicator.show(session.unfinishedAudio == nil ? .starting : .writing)
    // iOS lets an app that is not on screen record only while a Live Activity says so.
    let canStayAway =
      indicator.isShowing && AVAudioApplication.shared.recordPermission == .granted
    if !canStayAway, UIApplication.shared.applicationState != .active {
      do { try await openApp() } catch {
        indicator.clear()
        throw error
      }
    }
    if AVAudioApplication.shared.recordPermission == .undetermined {
      _ = await AVAudioApplication.requestRecordPermission()
    }
    guard !session.isRecording else { return }
    if session.unfinishedAudio != nil {
      session.retry()
    } else {
      session.start(locale: DictationSetup.choice.current)
    }
  }

  func finish(atOnce: Bool = false) {
    if session.isRecording { keepRunning() }
    session.finish(atOnce: atOnce)
  }

  func cancel() { session.cancel() }

  /// Beside "Listening", for someone who speaks more than one language.
  var languageSwitch: LanguageSwitch? {
    guard session.isRecording else { return nil }
    return LanguageSwitch(
      current: session.locale, languages: DictationSetup.choice.languages,
      downloaded: LanguageList.app.downloaded)
  }

  func switchLanguage() {
    guard let next = languageSwitch?.next else { return }
    session.switchLanguage(to: next, saving: DictationSetup.choice)
  }

  /// Never records where nothing on screen says so, or offers to stop it.
  private func finishIfUnseen() {
    guard !indicator.isShowing, UIApplication.shared.applicationState == .background
    else { return }
    finish(atOnce: true)
  }

  private func take(_ text: String) {
    words = text
    hasNews = true
    let clipboard = UIPasteboard.general
    let before = clipboard.changeCount
    // Not to the person's other devices: they did not ask for this copy themselves.
    clipboard.setItems([[UTType.utf8PlainText.identifier: text]], options: [.localOnly: true])
    isCopied = clipboard.changeCount != before
  }

  private func show(_ phase: DictationSession.Phase) {
    switch phase {
    case .idle where hasNews:
      hasNews = false
      note = session.leaveWaitingTextToTheKeyboard().map {
        String(localized: "Written without AI polish. \($0.explanation)")
      }
      Announcement.wordsWaiting.post()
      end(with: .ready(isCopied: isCopied, note: note))
    case .idle:
      indicator.clear()
      stopRunning()
    case .starting:
      words = nil
      note = nil
    case .listening:
      indicator.show(.listening(since: .now))
    case .transcribing, .polishing:
      keepRunning()
      indicator.show(.writing)
    case .failed(let problem):
      end(with: .failed(problem.explanation))
    }
  }

  private func end(with state: DictationActivity.ContentState) {
    let time = backgroundTime
    backgroundTime = nil
    Task {
      await indicator.finish(with: state)
      time?.end()
    }
  }

  /// iOS stops an app soon after its microphone is off, which is when the words are written.
  private func keepRunning() {
    // The words must not be lost to a polish that outlasts the time.
    if backgroundTime == nil {
      backgroundTime = BackgroundTime { [session] in session.stopPolishing() }
    }
  }

  private func stopRunning() {
    backgroundTime?.end()
    backgroundTime = nil
  }
}

extension DictationSession.Problem {
  /// For the app and the Lock Screen. The keyboard has shorter words of its own.
  var explanation: String {
    switch self {
    case .cannotRecord, .notEnoughMemory:
      String(localized: "iOS did not let EnviousWispr record. Try again.")
    case .microphoneRefused:
      String(localized: "Allow the microphone for EnviousWispr in Settings.")
    case .microphoneSilent: String(localized: "The microphone did not start. Try again.")
    case .nothingHeard: String(localized: "Nothing was heard.")
    case .languageNotReady: String(localized: "Open EnviousWispr to download your language.")
    case .languageNotSupported:
      String(localized: "This language is not supported. Choose another in EnviousWispr.")
    case .transcriptionFailed:
      String(localized: "That did not work. Dictate again to try the same words once more.")
    }
  }
}

/// A little more time to run once the app is off screen.
@MainActor final class BackgroundTime {
  private var id = UIBackgroundTaskIdentifier.invalid

  /// `whenOut` runs as the time runs out. What it starts has a second to finish.
  init(whenOut: (@MainActor () -> Void)? = nil) {
    id = UIApplication.shared.beginBackgroundTask { [weak self] in
      guard let self else { return }
      guard let whenOut else { return end() }
      whenOut()
      Task {
        try? await Task.sleep(for: .seconds(1))
        self.end()
      }
    }
  }

  func end() {
    guard id != .invalid else { return }
    UIApplication.shared.endBackgroundTask(id)
    id = .invalid
  }
}
