import AVFAudio
import EnviousWisprCore
import EnviousWisprDictation
import Observation
import UIKit
import UniformTypeIdentifiers
import WidgetKit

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

  /// Where a dictation was started.
  enum Origin {
    case app
    /// The Action button, Control Center, Shortcuts or Siri.
    case outside
    case widget
  }

  let session: DictationSession
  private(set) var page = Page.closed
  private(set) var isCopied = false
  /// The keyboard has typed them.
  private(set) var isInserted = false
  /// Why it was not polished.
  private(set) var note: String?
  /// Words have come from there since the app began to run. The page that says how to set it up
  /// says so.
  private(set) var workedFrom: Set<Origin> = []
  /// Whether AI polish (on-device EG-1 or a cloud provider with a present Keychain key) is active.
  private(set) var isPolishActive = false

  @ObservationIgnored private let indicator = DictationIndicator()
  @ObservationIgnored private let board = VoiceNoteBoard()
  /// Of the dictation going on.
  @ObservationIgnored private var origin = Origin.app
  /// Words that nobody has been told about.
  @ObservationIgnored private var news: String?
  @ObservationIgnored private var backgroundTime: BackgroundTime?
  /// What was last told about the dictation.
  @ObservationIgnored private var shown = Moment(phase: .idle, limit: nil)
  /// Last phase written to Control Center so redundant updates do not reload controls.
  @ObservationIgnored private var lastControlPhase: DictationControlState.Phase?
  private(set) var listeningSince = Date.now
  /// Waiting for a keyboard to say that it finishes its own dictation.
  @ObservationIgnored private var isAskingKeyboard = false
  /// The download that the recording on the page waits for, by the person's wish.
  private var awaitedDownload: UUID?
  @ObservationIgnored private var polishActiveToken = 0

  private struct Moment: Equatable, Sendable {
    var phase: DictationSession.Phase
    var limit: DictationSession.TimeLimit?
  }

  private init() {
    #if targetEnvironment(simulator)
      let microphone = SimulatorMicrophone()
    #else
      let microphone = EngineMicrophone {
        OtherAudioSettingsStore(appGroup: appGroup)?.read().mode ?? .pause
      }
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
      microphone: microphone, owner: .app, live: WidgetSpeech(speech: DictationSetup.liveSpeech),
      onDevice: OnDevicePolish.choice, limits: limits)
    session.deliver = { [weak self] text, _ in
      self?.take(text)
      // They also wait for the keyboard.
      return false
    }
    session.isOnClipboard = { [weak self] in self?.isCopied == true }
    // A soft tap, so a person can talk without looking. iOS plays it only for an app on screen.
    session.startedListening = { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    session.silenceStopDelay = {
      SilenceStopSettingsStore(appGroup: appGroup)?.read().delay.seconds
    }
  }

  /// Called as the app launches, for a person or for the Action button.
  func prepare() {
    #if TESTER
      TesterReports.watch(session, as: .app) { [weak self] in
        self?.origin == .app ? "in_app" : "external_intent"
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
    DictationCommands.toggle = { [weak self] openApp, skipPolish in
      try await self?.toggle(openApp: openApp, from: .outside, skipPolish: skipPolish)
    }
    DictationCommands.finish = { [weak self] in self?.finish() }
    DictationCommands.cancel = { [weak self] in await self?.closeAndClear() }
    DictationCommands.recordNote = { [weak self] openApp in
      guard let self, !session.isRecording else { return }
      try await toggle(openApp: openApp, from: .widget)
    }
    DictationCommands.finishNote = { [weak self] in await self?.finishNote() }
    board.start(with: .app)
    // Whatever an app that iOS closed left on the Lock Screen or in Control Center.
    indicator.clear()
    if DictationControlState.read().phase != .idle {
      publishControlState(.idle)
    } else {
      lastControlPhase = .idle
    }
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
      Task { [weak self] in
        for await _ in NotificationCenter.default.notifications(named: name).map({ _ in }) {
          MicrophonePermission.note(AVAudioApplication.shared.recordPermission == .granted)
          if name == UIApplication.didBecomeActiveNotification {
            self?.refreshPolishActive()
          }
        }
      }
    }
    refreshPolishActive()
    Task { [weak self] in
      let changes = NotificationCenter.default.notifications(
        named: PolishSetup.didChangeNotification)
      for await _ in changes.map({ _ in }) { self?.refreshPolishActive() }
    }
    Task { [weak self] in
      for await _ in Observations({ OnDevicePolish.choice.isChosen }) {
        self?.refreshPolishActive()
      }
    }
    #if targetEnvironment(simulator)
      // As the Action button does, for a UI test: `-simulatorDictateAfter 8`, in seconds.
      let delay = UserDefaults.standard.integer(forKey: "simulatorDictateAfter")
      if delay > 0 {
        let raw = UserDefaults.standard.bool(forKey: "simulatorRawDictate")
        Task {
          try? await Task.sleep(for: .seconds(delay))
          try? await DictationCommands.toggle?({}, raw)
        }
      }
    #endif
  }

  private func refreshPolishActive() {
    polishActiveToken &+= 1
    let token = polishActiveToken
    if OnDevicePolish.choice.isChosen {
      isPolishActive = true
      return
    }
    guard let chosenProvider = PolishSettings(appGroup: appGroup)?.chosenModel?.provider else {
      isPolishActive = false
      return
    }
    let group = appGroup
    Task.detached(priority: .utility) {
      let presence = await PolishKeys(appGroup: group).presence(for: chosenProvider)
      await MainActor.run { [weak self] in
        guard let self, self.polishActiveToken == token else { return }
        if OnDevicePolish.choice.isChosen {
          self.isPolishActive = true
        } else if PolishSettings(appGroup: group)?.chosenModel?.provider == chosenProvider {
          self.isPolishActive = presence == .present
        }
      }
    }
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

  func toggle(
    openApp: DictationCommands.OpenApp = {}, from origin: Origin = .app,
    skipPolish: Bool = false
  ) async throws {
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
      session.retry(skipPolish: skipPolish)
    } else {
      self.origin = origin
      session.start(locale: DictationSetup.choice.current, skipPolish: skipPolish)
      await session.hasStarted()
      try await startOnScreen(openApp, skipPolish: skipPolish)
    }
  }

  /// Once more, if iOS did not let the app record from where it was: on screen it does.
  private func startOnScreen(_ openApp: DictationCommands.OpenApp, skipPolish: Bool) async throws {
    guard session.phase == .failed(.cannotRecord),
      UIApplication.shared.applicationState != .active
    else { return }
    try await openApp()
    guard session.phase == .failed(.cannotRecord) else { return }
    indicator.show(.starting)
    session.start(locale: DictationSetup.choice.current, skipPolish: skipPolish)
    await session.hasStarted()
  }

  /// Returns once the note is on the widget. iOS then draws it once more by itself, even when it
  /// draws nothing else today. After this long the words still come, but iOS may end the button's
  /// work.
  private func finishNote() async {
    finish()
    let written = Task { [board] in
      for await isBusy in Observations({ board.isBusy }) where !isBusy { return }
    }
    let giveUp = Task {
      try? await Task.sleep(for: .seconds(25))
      written.cancel()
    }
    await written.value
    giveUp.cancel()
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

  /// Cancels active dictation, resets Control Center to idle, and waits until the Live Activity
  /// is dismissed so background intents do not leave stale UI behind.
  func closeAndClear() async {
    let background = BackgroundTime()
    defer { background.end() }
    close()
    publishControlState(.idle)
    await indicator.clearNow()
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
    workedFrom.insert(origin)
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
    let controlPhase: DictationControlState.Phase =
      switch now.phase {
      case .idle, .failed: .idle
      case .starting: .starting
      case .listening: .listening
      case .transcribing, .polishing: .writing
      }
    publishControlState(controlPhase)
    switch now.phase {
    case .idle where news != nil:
      // Asked before the words are the keyboard's.
      let id = session.appWords?.id
      Task { [board] in await board.save(id) }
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
      board.show(.ready)
      indicator.clear()
      stopRunning()
    case .starting:
      page = .running
      board.show(.starting(.now))
    case .listening:
      page = .running
      if before.phase != .listening { listeningSince = .now }
      let warning = now.limit == .near ? LimitWording.near : nil
      indicator.show(.listening(since: listeningSince, warning: warning), alert: alert)
      board.follow(since: listeningSince, isEnding: warning != nil) { [weak self] in
        guard let self else { return ("", 0) }
        #if targetEnvironment(simulator)
          // The made-up voice ends with the made-up words.
          if (DictationSetup.liveSpeech as? SimulatorSpeech)?.isAllSaid(session.liveWords) == true {
            return (session.liveWords, 0)
          }
        #endif
        return (session.liveWords, level)
      }
    case .transcribing, .polishing:
      page = .running
      keepRunning()
      indicator.show(.writing(limit: limit), alert: alert)
      if !before.phase.isWriting {
        board.show(.writing(.now, words: session.liveWords))
      }
    case .failed(let problem):
      // What can still be saved is worth showing when the person comes back.
      page = isAway && session.unfinishedAudio == nil ? .closed : .failed(problem)
      let message = LimitWording.before(problem.explanation, now.limit)
      let canRetry = session.unfinishedAudio != nil
      // The widget has a button for it.
      let short =
        canRetry && problem == .transcriptionFailed
        ? LimitWording.before(
          String(localized: "That did not work. Your recording is kept."), now.limit) : message
      board.show(.failed(.now, short, canRetry: canRetry))
      end(with: .failed(message))
    }
  }

  private func publishControlState(_ phase: DictationControlState.Phase) {
    guard phase != lastControlPhase else { return }
    do {
      try DictationControlState(phase: phase, updatedAt: .now).write()
      lastControlPhase = phase
      ControlCenter.shared.reloadControls(ofKind: DictationControlState.kind)
    } catch {
      // Control Center keeps its previous state if writing fails.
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
