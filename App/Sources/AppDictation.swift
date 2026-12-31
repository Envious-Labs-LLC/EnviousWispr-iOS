import AVFAudio
import EnviousWisprDictation
import Observation
import UIKit
import UniformTypeIdentifiers

/// Dictation without the keyboard: from the app, the Action button or Control Center. The words go
/// to the clipboard, and the keyboard types them or offers to insert them.
@MainActor @Observable final class AppDictation {
  static let shared = AppDictation()

  /// What lies over the app, whatever page is open.
  enum Page: Equatable {
    case closed
    case running
    /// They stay until the person puts them away.
    case words(String)
    case failed(DictationSession.Problem)
  }

  let session: DictationSession
  private(set) var page = Page.closed
  private(set) var isCopied = false
  /// The keyboard has typed them.
  private(set) var isInserted = false
  /// Why it was not polished.
  private(set) var note: String?
  /// Words have come from a dictation started by the Action button, Control Center, Shortcuts or
  /// Siri since the app began to run. The page that says how to set them up says so.
  private(set) var hasWorkedFromOutside = false

  @ObservationIgnored private let indicator = DictationIndicator()
  /// The dictation going on was started that way.
  @ObservationIgnored private var isFromOutside = false
  /// Words that nobody has been told about.
  @ObservationIgnored private var news: String?
  @ObservationIgnored private var backgroundTime: BackgroundTime?
  /// What was last told about the dictation.
  @ObservationIgnored private var shown = Moment(phase: .idle, limit: nil)
  private(set) var listeningSince = Date.now
  /// Waiting for a keyboard to say that it finishes its own dictation.
  @ObservationIgnored private var isAskingKeyboard = false
  /// The download that the recording on the page waits for, by the person's wish.
  private var awaitedDownload: UUID?

  private struct Moment: Equatable, Sendable {
    var phase: DictationSession.Phase
    var limit: DictationSession.TimeLimit?
  }

  private init() {
    #if targetEnvironment(simulator)
      let microphone = SimulatorMicrophone()
    #else
      let microphone = EngineMicrophone()
    #endif
    var limits = DictationSession.Limits()
    #if targetEnvironment(simulator)
      // A UI test cannot wait five minutes: `-simulatorLongest 8` shortens the clock, not the
      // words about it.
      let longest = UserDefaults.standard.integer(forKey: "simulatorLongest")
      if longest > 0 { limits.longestSeconds = longest }
      let warning = UserDefaults.standard.integer(forKey: "simulatorWarning")
      if warning > 0 { limits.warningSeconds = warning }
    #endif
    session = DictationSession(
      microphone: microphone, owner: .app, onDevice: OnDevicePolish.choice, limits: limits)
    session.deliver = { [weak self] text, _ in
      self?.take(text)
      // They also wait for the keyboard.
      return false
    }
    session.isOnClipboard = { [weak self] in self?.isCopied == true }
    // A soft tap, so a person can talk without looking. iOS plays it only for an app on screen.
    session.startedListening = { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
  }

  /// Called as the app launches, for a person or for the Action button.
  func prepare() {
    #if TESTER
      TesterReports.watch(session, as: .app) { [weak self] in
        self?.isFromOutside == true ? "external_intent" : "in_app"
      }
      Task {
        let shown = NotificationCenter.default.notifications(
          named: UIApplication.didBecomeActiveNotification)
        for await _ in shown.map({ _ in }) { TesterReports.offer() }
      }
    #endif
    // Also notes the iPhone's language for the keyboard.
    Task { await LanguageList.app.refresh() }
    Announcement.languageChosen.whenPosted { LanguageList.app.reread() }
    Announcement.wordsInserted.whenPosted { [weak self] in
      guard let self else { return }
      isInserted = true
      // With a note the card says nothing of pasting, and the note is worth keeping.
      if note == nil { indicator.wordsAreIn() }
    }
    Announcement.appAsked.whenPosted { [weak self] in Task { await self?.obeyKeyboard() } }
    DictationCommands.toggle = { [weak self] in
      try await self?.toggle(openApp: $0, isFromOutside: true)
    }
    DictationCommands.finish = { [weak self] in self?.finish() }
    // Whatever an app that iOS closed left on the Lock Screen.
    indicator.clear()
    indicator.onRemoved = { [weak self] in self?.finishIfUnseen() }
    Task { [weak self] in
      let left = NotificationCenter.default.notifications(
        named: UIApplication.didEnterBackgroundNotification)
      for await _ in left.map({ _ in }) { self?.finishIfUnseen() }
    }
    // Phase and limit together, so one place decides what the Live Activity says.
    Task { [weak self, session] in
      let moments = Observations { Moment(phase: session.phase, limit: session.timeLimit) }
      for await moment in moments { self?.show(moment) }
    }
    // iOS asks for the microphone over the app, which is active again after the answer.
    for name in [
      UIApplication.didBecomeActiveNotification, UIApplication.willResignActiveNotification,
    ] {
      Task {
        for await _ in NotificationCenter.default.notifications(named: name).map({ _ in }) {
          MicrophonePermission.note(AVAudioApplication.shared.recordPermission == .granted)
        }
      }
    }
    #if targetEnvironment(simulator)
      // As the Action button does, for a UI test: `-simulatorDictateAfter 8`, in seconds.
      let delay = UserDefaults.standard.integer(forKey: "simulatorDictateAfter")
      if delay > 0 {
        Task {
          try? await Task.sleep(for: .seconds(delay))
          try? await DictationCommands.toggle?({})
        }
      }
    #endif
  }

  /// How loud the voice is, from 0 to 1. The Simulator hears none, so it shows a made-up one.
  var level: Float {
    #if targetEnvironment(simulator)
      let time = Date.now.timeIntervalSince(listeningSince)
      return Float(max(0, sin(time * 0.9)) * (0.55 + 0.4 * sin(time * 7) * sin(time * 2.3)))
    #else
      session.level
    #endif
  }

  /// Where the last words are waiting. No news once the keyboard has typed them.
  var place: String? {
    if isInserted { return nil }
    return isCopied
      ? String(localized: "Copied")
      : String(localized: "Ready to insert from the keyboard.")
  }

  /// `isFromOutside` when the press came from outside the app's own buttons.
  func toggle(openApp: DictationCommands.OpenApp = {}, isFromOutside: Bool = false) async throws {
    guard !session.isRecording else { return finish() }
    guard !session.isWriting, !isAskingKeyboard else { return }
    // One dictation at a time: while a keyboard records, this finishes that one.
    isAskingKeyboard = true
    let isFinishingThere = await session.finishDictationOfTheKeyboard(
      DictationSetup.requests(to: .keyboard)
    ) { Announcement.keyboardAsked.post() }
    isAskingKeyboard = false
    // Also not when another press began one meanwhile.
    guard !isFinishingThere, !session.isRecording, !session.isWriting else { return }
    indicator.show(session.unfinishedAudio == nil ? .starting : .writing(limit: nil))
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
      // The same recording again, so it keeps where it came from.
      session.retry()
    } else {
      self.isFromOutside = isFromOutside
      session.start(locale: DictationSetup.choice.current)
      await session.hasStarted()
    }
  }

  /// The keyboard's microphone key and cross, for the dictation going on here.
  private func obeyKeyboard() async {
    switch await session.takeRequest(from: DictationSetup.requests(to: .app)) {
    case .finish: finish()
    case .cancel: close()
    case nil: break
    }
  }

  func finish(atOnce: Bool = false) {
    if session.isRecording { keepRunning() }
    session.finish(atOnce: atOnce)
  }

  /// Whether the words follow by themselves once the language is here.
  var isAwaitingLanguage: Bool { awaitedDownload != nil }

  /// Downloads the language of the recording that has no words yet, and then writes them.
  func downloadLanguageAndFinish() async {
    let id = UUID()
    awaitedDownload = id
    await LanguageList.app.download(session.locale)
    // The recording was put away or tried again meanwhile, or this download was.
    guard awaitedDownload == id else { return }
    awaitedDownload = nil
    if isLanguageHere { session.retry() }
  }

  /// What came of a dictation has been seen. Never ends one that has begun meanwhile.
  func putResultAway() {
    guard !session.isRecording, !session.isWriting else { return }
    switch page {
    case .words, .failed(.nothingHeard): close()
    case .closed, .running, .failed: break
    }
  }

  /// Puts the page away. Whatever still runs is thrown away, and a recording that failed stays in
  /// the history.
  func close() {
    page = .closed
    awaitedDownload = nil
    // Words that came in this very moment are thrown away too, and do not open the page again.
    news = nil
    if session.phase == .idle { session.forgetTimeLimit() } else { session.cancel() }
  }

  /// Beside "Listening", for someone who speaks more than one language.
  var languageSwitch: LanguageSwitch? {
    guard session.isRecording else { return nil }
    return LanguageSwitch(
      current: session.locale, languages: DictationSetup.choice.languages,
      downloaded: LanguageList.app.usable)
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
    news = text
    if isFromOutside { hasWorkedFromOutside = true }
    isInserted = false
    let clipboard = UIPasteboard.general
    let before = clipboard.changeCount
    // Not to the person's other devices: they did not ask for this copy themselves.
    clipboard.setItems([[UTType.utf8PlainText.identifier: text]], options: [.localOnly: true])
    isCopied = clipboard.changeCount != before
  }

  private func show(_ now: Moment) {
    let before = shown
    shown = now
    if now.phase != before.phase { awaitedDownload = nil }
    // Nobody touches the screen while they speak, and a locked iPhone hides how to finish.
    UIApplication.shared.isIdleTimerDisabled = now.phase.isRecording
    // The last minute has begun, or the limit has turned the microphone off.
    let isNews = now.limit != nil && now.limit != before.limit
    // The limit message being put away changes nothing here.
    if now.phase == before.phase, now.limit != before.limit, !isNews { return }
    // The phone buzzes by itself for the app on screen. Off screen the Live Activity has to.
    var alert: String?
    if isNews {
      if UIApplication.shared.applicationState == .active {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
      } else {
        alert = now.limit == .reached ? LimitWording.reached : LimitWording.near
      }
    }
    let limit = now.limit == .reached ? LimitWording.reached : nil
    let isAway = UIApplication.shared.applicationState == .background
    switch now.phase {
    case .idle where news != nil:
      note = session.leaveWaitingTextToTheKeyboard().map {
        String(localized: "Written without AI polish. \($0.explanation)")
      }
      // Nobody waits in front of the app for what was said elsewhere. It is in the history.
      page = isAway ? .closed : .words(news ?? "")
      news = nil
      Announcement.wordsWaiting.post()
      end(with: .ready(isCopied: isCopied, note: note, limit: limit))
    case .idle:
      page = .closed
      indicator.clear()
      stopRunning()
    case .starting:
      page = .running
    case .listening:
      page = .running
      if before.phase != .listening { listeningSince = .now }
      let warning = now.limit == .near ? LimitWording.near : nil
      indicator.show(.listening(since: listeningSince, warning: warning), alert: alert)
    case .transcribing, .polishing:
      page = .running
      keepRunning()
      indicator.show(.writing(limit: limit), alert: alert)
    case .failed(let problem):
      // What can still be saved is worth showing when the person comes back.
      page = isAway && session.unfinishedAudio == nil ? .closed : .failed(problem)
      end(with: .failed(LimitWording.before(problem.explanation, now.limit)))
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
    // A polish that outlasts the time is given up, so that it is not taken up again later.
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

  /// `whenOut` runs as the time runs out. It must be quick: iOS wants the time given back before
  /// it returns, or it may close the app.
  init(whenOut: (@MainActor () -> Void)? = nil) {
    id = UIApplication.shared.beginBackgroundTask { [weak self] in
      whenOut?()
      self?.end()
    }
  }

  func end() {
    guard id != .invalid else { return }
    UIApplication.shared.endBackgroundTask(id)
    id = .invalid
  }
}
