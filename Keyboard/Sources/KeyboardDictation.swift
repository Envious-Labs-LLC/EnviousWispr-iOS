import EnviousWisprCore
import EnviousWisprDictation
import EnviousWisprKeyboardKit
import Observation
import UIKit
import os

/// What the strip says while the app is working on a dictation.
enum OutsideNote: Equatable {
  /// `dueHere`: its words will type themselves into the field on screen.
  case dictating(dueHere: Bool)
  case writing
}

/// The one dictation this keyboard process runs. iOS makes a new controller each time the
/// keyboard comes up, often in the same process, so the recorder lives here.
@MainActor @Observable final class KeyboardDictation {
  static let shared = KeyboardDictation()

  private(set) var session: DictationSession?
  /// Words from a recording the person left, until they tap Insert. Held back while Undo is
  /// offered, which is about what was typed just now.
  var waitingText: String? { undoChip == .hidden ? session?.waitingText : nil }
  /// Languages whose files are on the iPhone, nil until Apple has answered. The keyboard never
  /// downloads one.
  private var downloaded: Set<String>?
  @ObservationIgnored private let choice = DictationSetup.choice

  /// Beside "Listening", for someone who speaks more than one language.
  var languageSwitch: LanguageSwitch? {
    guard let session, session.isRecording else { return nil }
    return LanguageSwitch(
      current: session.locale, languages: choice.languages,
      downloaded: choice.usable(downloaded ?? [], answered: downloaded != nil))
  }

  func switchLanguage() {
    guard let next = languageSwitch?.next else { return }
    session?.switchLanguage(to: next, saving: choice)
  }

  /// What the strip says about a dictation the app is working on.
  private(set) var note: OutsideNote?

  /// The app's dictation that the microphone key is for. This keyboard's own comes first. The key
  /// follows it as soon as its record is read; `note` waits for iOS to answer about the field.
  var outside: LiveDictation? {
    guard let session, !session.isRecording, !session.isWriting else { return nil }
    return live
  }

  @ObservationIgnored private let eg1 = KeyboardEG1.make()
  @ObservationIgnored private var microphone: WebMicrophone?
  /// The keyboard on screen.
  @ObservationIgnored private weak var keyboard: KeyboardViewController?
  /// Where the current recording may type by itself: the field it began in, until the person
  /// leaves that keyboard.
  @ObservationIgnored private var field: UUID?

  // Words of a dictation started outside the keyboard type themselves only into a field that this
  // keyboard has watched, untouched, since before the dictation began, and that iOS answers about
  // in the same way as it began and as the words come.
  @ObservationIgnored private var watch = FieldWatch()
  /// The keyboard the watch is about. Control Center takes it from `keyboard`, not from here.
  @ObservationIgnored private weak var watched: KeyboardViewController?
  @ObservationIgnored private var appIsActive = true
  /// What our microphone key shows, for the pages of the app that point at it.
  @ObservationIgnored private var isMicrophoneBusy = false
  private var live: LiveDictation?
  @ObservationIgnored private var polling: Task<Void, Never>?
  /// Set while iOS is being asked which box the cursor is in.
  @ObservationIgnored private var answerWait: AnswerWait?
  @ObservationIgnored private var isAsking = false
  /// How many times iOS has reported the field, to tell an answer from none.
  @ObservationIgnored private var reports = 0

  /// The last dictation typed, while one tap can still take it back.
  @ObservationIgnored private var offer: TakeBack? {
    didSet { if !isTakingBack { undoChip = offer == nil ? .hidden : .offered } }
  }
  /// The period Casual mode left off the previous keyboard dictation in the same field. Held in
  /// memory only so the next microphone dictation can restore it; cleared on typing or cursor move.
  @ObservationIgnored private var pendingFullStop: PendingFullStop?
  /// What the strip's first slot shows of it.
  private(set) var undoChip = UndoChip.hidden
  @ObservationIgnored private var isTakingBack = false
  /// Set from a tap on Undo until its removal can begin.
  @ObservationIgnored private var undoWaits = false
  /// Removing longer than this shows on the button.
  private static let showsWork = Duration.milliseconds(300)
  /// Words iOS has been asked about, so that the cursor is not moved for them twice.
  @ObservationIgnored private var askedFor: UUID?
  /// The same for the start of a dictation, by when it began.
  @ObservationIgnored private var askedAtStart: Date?
  /// The strip keeps what it says until the answer at the start is in.
  @ObservationIgnored private var isAskingAtStart = false

  func appeared(in keyboard: KeyboardViewController) {
    // A recording never carries over from another keyboard, however that one went away.
    if self.keyboard !== keyboard { endRecording() }
    // Nor does Undo or a pending Casual period.
    if watched !== keyboard {
      forgetOffer()
      forgetPendingFullStop()
    }
    self.keyboard = keyboard
    guard keyboard.hasFullAccess else { return }
    KeyboardSetup.markDone()
    if let microphone {
      microphone.move(to: keyboard.view)
    } else {
      prepareToRecord(in: keyboard.view)
    }
    watched = keyboard
    appIsActive = true
    isMicrophoneBusy = false
    noteScreen()
    watch.appeared(keyboard.fieldReading, at: Date())
    Task { await look() }
    // The app may have downloaded one since this keyboard was last up.
    Task { downloaded = await DictationSetup.languages.downloaded() }
    KeyboardMemory.noteOpening()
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

  // MARK: - A dictation started outside the keyboard

  /// The keyboard left the screen. An old one still hears the app being typed in.
  func disappeared(_ keyboard: KeyboardViewController) {
    guard watched === keyboard else { return }
    forgetOffer()
    forgetPendingFullStop()
    watch.disappeared()
    watched = nil
    noteScreen()
    polling?.cancel()
    polling = nil
    updateNote()
  }

  /// A finger on a key or on a button of ours. What covers the app covers the keyboard too, so
  /// nothing does, whatever iOS last said: a "resigned" with no "became active" after it must not
  /// leave Undo dead.
  func used(_ keyboard: KeyboardViewController) {
    guard watched === keyboard else { return }
    appIsActive = true
  }

  /// A key, the trackpad, a button of ours, or words we typed.
  func touched(_ keyboard: KeyboardViewController) {
    // While Undo deletes, its tap already counted: the deletions are part of it.
    guard watched === keyboard, !isTakingBack else { return }
    watch.touched(keyboard.fieldReading, at: Date())
    updateNote()
  }

  /// iOS reported the field's text, selection or traits.
  func fieldReported(in keyboard: KeyboardViewController) {
    guard watched === keyboard else { return }
    reports += 1
    let isOwnEcho = keyboard.isReportOfOwnTyping
    if !isTakingBack {
      watch.changed(keyboard.fieldReading, isOwnEcho: isOwnEcho, at: Date())
    }
    // The cursor moved, the text changed or another box is open.
    if !isAsking, !isOwnEcho, let offer, !offer.fits(keyboard.reportedReading) { forgetOffer() }
    if !isAsking, !isOwnEcho, let pending = pendingFullStop,
      !pending.fits(keyboard.reportedReading)
    {
      forgetPendingFullStop()
    }
    answerWait?.heard(at: .now)
    updateNote()
  }

  /// Control Center, a call or the like covers the app being typed in, and so the field. That ends
  /// a recording, but not one that is still starting: then it can be iOS asking for the microphone.
  func appResigned(_ keyboard: KeyboardViewController) {
    if watched === keyboard { appIsActive = false }
    if session?.phase != .starting { left(keyboard) }
  }

  func appBecameActive(_ keyboard: KeyboardViewController) {
    guard watched === keyboard else { return }
    appIsActive = true
    noteScreen()
    // Words may have come, or the app may have started, while it was covered.
    Task {
      await typeWordsOfTheApp()
      await watchTheApp()
    }
  }

  /// Another app, Home or the lock: nothing says the same box comes back.
  func appLeft(_ keyboard: KeyboardViewController) {
    left(keyboard)
    guard watched === keyboard else { return }
    forgetOffer()
    forgetPendingFullStop()
    appIsActive = false
    // Still up, but over nothing that can be seen.
    KeyboardState.note(.gone)
    watch.leftForeground()
    updateNote()
  }

  /// The microphone key of the keyboard on screen changed.
  func microphoneShows(isBusy: Bool, in keyboard: KeyboardViewController) {
    guard watched === keyboard, isBusy != isMicrophoneBusy else { return }
    isMicrophoneBusy = isBusy
    noteScreen()
  }

  private func noteScreen() {
    KeyboardState.note(watched == nil ? .gone : isMicrophoneBusy ? .busy : .up)
  }

  /// The keyboard came up, or the app left words: brings in what is waiting.
  private func look() async {
    await watchTheApp()
    await session?.recover()
  }

  /// What the app is doing, for the strip. It takes nothing over: a recording that failed in the
  /// app is still the app's to try again.
  private func watchTheApp() async {
    guard let session else { return }
    let found = await session.dictationOfTheApp()
    if live != found { live = found }
    if live?.isRecording == true { forgetOffer() }
    await askAtStart()
    updateNote()
    if live != nil { keepLooking() }
  }

  /// An app that iOS closed says nothing more, and its record then stops counting as live.
  private func keepLooking() {
    guard polling == nil, watched != nil else { return }
    polling = Task { [weak self] in
      while let self, live != nil {
        do { try await Task.sleep(for: .seconds(3)) } catch { return }
        await watchTheApp()
      }
      self?.polling = nil
    }
  }

  private func updateNote() {
    guard watched == nil || !isAskingAtStart else { return }
    let new: OutsideNote? =
      watched == nil
      ? nil
      : live.map {
        $0.isRecording ? .dictating(dueHere: watch.mayAsk(startedAt: $0.startedAt)) : .writing
      }
    if note != new { note = new }
  }

  /// As a dictation begins outside the keyboard, iOS is asked once which box is open, and the words
  /// are later held against that answer. Not while Control Center or a call covers the box.
  private func askAtStart() async {
    guard !isAsking, appIsActive, let live, live.isRecording, live.startedAt != askedAtStart,
      let keyboard = watched, keyboard.hasFullAccess, watch.askAtStart(of: live.startedAt)
    else { return }
    isAsking = true
    isAskingAtStart = true
    defer {
      isAsking = false
      isAskingAtStart = false
    }
    askedAtStart = live.startedAt
    keyboard.moveCursor(by: 1)
    await waitForAnswer()
    switch watch.answeredAtStart(of: live.startedAt) {
    case .stepBackAndAsk:
      // Moving back is the second question.
      let asked = watch.askAtStart(of: live.startedAt)
      keyboard.moveCursor(by: -1)
      guard asked else { break }
      await waitForAnswer()
      _ = watch.answeredAtStart(of: live.startedAt)
    case .stepBack:
      keyboard.moveCursor(by: -1)
    case .done:
      break
    }
    // Control Center came up meanwhile: if iOS gave no answer, ask again once it has gone.
    if !appIsActive { askedAtStart = nil }
  }

  /// Types the words the app made into the field, when iOS answers about it as it did when the
  /// dictation began. Otherwise they wait behind Insert.
  private func typeWordsOfTheApp() async {
    guard !isAsking, appIsActive, let session, let keyboard = watched, keyboard.hasFullAccess,
      let words = session.appWords, words.id != askedFor,
      watch.ask(startedAt: words.startedAt)
    else { return }
    isAsking = true
    defer { isAsking = false }
    askedFor = words.id
    keyboard.moveCursor(by: 1)
    await waitForAnswer()
    var verdict = watch.answered(at: Date())
    if verdict == .stepBackThenType {
      // Asking moved the cursor onto the next line. Move it back, and see that it is the same box.
      let asked = watch.ask(startedAt: words.startedAt)
      keyboard.moveCursor(by: -1)
      guard asked else { return }
      await waitForAnswer()
      verdict = watch.answered(at: Date())
    }
    // Control Center came up meanwhile: ask again once it has gone.
    if !appIsActive { askedFor = nil }
    updateNote()
    // Nothing waits from here to the words being in the field.
    guard verdict == .type, appIsActive, !undoWaits, watched === keyboard,
      keyboard.currentDocumentIdentifier != nil
    else { return }
    // Asked before the words are typed, which settles their record.
    let locale = locale(ofRecord: words.id)
    session.insertAppWords(words) { text, snippets in
      forgetPendingFullStop()
      keyboard.withReportedField { keyboard.insert(text, dictatedIn: locale, snippets: snippets) }
      Announcement.wordsInserted.post()
    }
  }

  // MARK: - Undo

  /// Words of a dictation were just typed. Undo is offered when they can be told apart from what
  /// stood there.
  func offerUndo(of typed: HostInsertion, in keyboard: KeyboardViewController) {
    let job = TakeBack(
      words: typed.words, separator: typed.separator, before: typed.before, after: typed.after,
      field: keyboard.currentDocumentIdentifier)
    offer = job.flatMap { $0.isShown(in: keyboard.typedReading) ? $0 : nil }
  }

  func forgetOffer() {
    offer = nil
  }

  func forgetPendingFullStop() {
    pendingFullStop = nil
  }

  /// One tap on Undo. The keys stop taking touches until it is over. A tap that cannot be honoured
  /// says so and takes the button away: it never just does nothing.
  func takeBack(in keyboard: KeyboardViewController) {
    used(keyboard)
    // Already at work: the outcome is said when it ends.
    guard !undoWaits, !isTakingBack else { return }
    // A keyboard that is not watched has no say in the offer: it may be another keyboard's.
    guard watched === keyboard else { return }
    guard offer != nil else { return refuseUndo() }
    forgetPendingFullStop()
    touched(keyboard)
    undoWaits = true
    keyboard.hold(true)
    Task {
      // iOS may still be answering an earlier question about the field, and Undo asks its own.
      while isAsking { try? await Task.sleep(for: .milliseconds(10)) }
      undoWaits = false
      // Another keyboard may have taken over: its offer and its field are not this tap's.
      guard watched === keyboard else { return keyboard.hold(false) }
      // Meanwhile a recording may have begun, or something may have covered the app.
      guard appIsActive, let job = offer else {
        keyboard.hold(false)
        return refuseUndo()
      }
      isAsking = true
      isTakingBack = true
      offer = nil
      // Said once the keys work again.
      if let outcome = await remove(job, from: keyboard) { UIAccessibility.announce(outcome) }
      // A dictation that began while it deleted was not asked about yet. Words that came meanwhile
      // wait behind Insert: nothing was asked as their dictation began.
      await watchTheApp()
    }
  }

  private func refuseUndo() {
    offer = nil
    UIAccessibility.announce(Self.nothingRemoved)
  }

  private static var nothingRemoved: String {
    String(localized: "Could not undo. Nothing was removed.")
  }

  /// Each piece is read from iOS and checked before it is deleted. Any doubt ends it, and
  /// nothing is ever typed back. Returns what VoiceOver is to hear, nil once the keyboard is gone.
  private func remove(
    _ job: TakeBack, from keyboard: KeyboardViewController
  ) async -> String? {
    let slow = Task { [weak self] in
      do { try await Task.sleep(for: Self.showsWork) } catch { return }
      self?.undoChip = .working
    }
    defer {
      slow.cancel()
      isAsking = false
      isTakingBack = false
      undoChip = .hidden
      keyboard.hold(false)
    }
    var job = job
    var hasRemoved = false
    while !job.isDone {
      guard let count = await piece(of: &job, in: keyboard), watched === keyboard, appIsActive,
        keyboard.takeBack(count)
      else { break }
      hasRemoved = true
    }
    guard watched === keyboard else { return nil }
    let outcome: String
    if job.isDone {
      // One more answer, so that capitals and suggestions follow the field as it is now.
      let asked = keyboard.typedReading
      let answer = await answer(in: keyboard, movingBy: 1)
      if TakeBack.moved(from: asked, to: answer) {
        _ = await self.answer(in: keyboard, movingBy: -1)
      }
      outcome = String(localized: "Dictation removed")
    } else if hasRemoved {
      outcome = String(localized: "Only the end was removed. The beginning is still there.")
    } else {
      keyboard.holdSpaceAgain()
      outcome = Self.nothingRemoved
    }
    watch.tookBack(keyboard.fieldReading, isDone: job.isDone, at: Date())
    updateNote()
    return outcome
  }

  /// How many characters iOS shows to be the end of what is left of the words, or nil.
  private func piece(of job: inout TakeBack, in keyboard: KeyboardViewController) async -> Int? {
    let asked = keyboard.typedReading
    let answer = await answer(in: keyboard, movingBy: 1)
    if let answer, let count = job.take(answer) { return count }
    // Asking moved the cursor into other text, such as the next line. Move it back and look there.
    guard TakeBack.moved(from: asked, to: answer) else { return nil }
    let back = await self.answer(in: keyboard, movingBy: -1)
    return back.flatMap { job.take($0) }
  }

  /// iOS's own answer about the text around the cursor: the cursor is moved, and only what iOS
  /// reports after that counts. Nil when it reports nothing.
  private func answer(
    in keyboard: KeyboardViewController, movingBy offset: Int
  ) async -> TakeBack.Reading? {
    keyboard.forgetOwnTyping()
    let heard = reports
    keyboard.moveCursor(by: offset)
    await waitForAnswer()
    guard reports != heard, watched === keyboard else { return nil }
    return keyboard.reportedReading
  }

  private func waitForAnswer() async {
    answerWait = AnswerWait(asked: .now)
    // In short steps: each report from iOS moves the end of the wait, mostly closer.
    while let wait = answerWait, ContinuousClock.now < wait.ends {
      do { try await Task.sleep(for: .milliseconds(10)) } catch { break }
    }
    answerWait = nil
  }

  private func endRecording() {
    keyboard = nil
    field = nil
    session?.stopPolishingOnThisPhone()
    eg1?.left()
    session?.finish(atOnce: true)
  }

  func microphoneTapped(in keyboard: KeyboardViewController) {
    if session == nil { appeared(in: keyboard) }
    used(keyboard)
    forgetOffer()
    if let outside {
      // Not `touched`: its words still type themselves if they were due. While they are being
      // written there is nothing for the key to do, and it never starts a second recording.
      if outside.isRecording { ask(.finish, of: outside) }
      return
    }
    touched(keyboard)
    guard let session, !session.isWriting else { return }
    if session.isRecording {
      session.finish()
    } else if session.unfinishedAudio != nil {
      session.retry()
    } else {
      self.keyboard = keyboard
      field = keyboard.currentDocumentIdentifier
      session.start(locale: choice.current)
    }
  }

  /// Ends what the strip is showing: a dictation, a message about one, or words that wait.
  func dismiss() {
    guard let session else { return }
    // The cross stands beside what the strip says, so it is for that.
    if note != nil, let outside { return ask(.cancel, of: outside) }
    guard session.phase == .idle else { return session.cancel() }
    // The words that wait are what the strip shows first.
    if waitingText != nil {
      session.forgetWaitingText()
    } else {
      session.forgetPolishProblem()
      session.forgetTimeLimit()
    }
  }

  /// The screen changes when the app's record does. Until then the message and the key stay, as
  /// the app's microphone may still be on.
  private func ask(_ action: OutsideRequests.Action, of dictation: LiveDictation) {
    DictationSetup.requests(to: .app).send(action, to: dictation.id)
    Announcement.appAsked.post()
  }

  /// The Action button or Control Center was pressed while this keyboard records.
  private func finishWhenAsked() async {
    guard let session, session.isRecording,
      await session.takeRequest(from: DictationSetup.requests(to: .keyboard)) == .finish
    else { return }
    session.finish()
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
    used(keyboard)
    session?.insertWaitingText { text, snippets in
      forgetPendingFullStop()
      // Words that waited can be in any language, so their capitals stay.
      keyboard.insert(text, dictatedIn: nil, snippets: snippets)
      // The app's card says where its words are. Words a keyboard made say nothing about those.
      if session?.offersWordsOfTheApp == true { Announcement.wordsInserted.post() }
    }
  }

  private func prepareToRecord(in view: UIView) {
    let microphone = WebMicrophone(host: view)
    let session = DictationSession(microphone: microphone, owner: .keyboard, onDevice: eg1)
    session.deliver = { [weak self] text, snippets, casual in
      self?.typeIntoField(text, snippets: snippets, casual: casual) ?? false
    }
    session.startedListening = { [weak self] in self?.tapAsItListens() }
    session.hasRoomToRecord = { [weak self] in self?.hasRoomToRecord() ?? true }
    session.isMicrophoneAllowed = { MicrophonePermission.isAllowed }
    self.microphone = microphone
    self.session = session
    // The person may dictate with the Action button while this keyboard is up.
    Announcement.wordsWaiting.whenPosted { [weak self] in Task { await self?.look() } }
    Announcement.dictationChanged.whenPosted { [weak self] in Task { await self?.watchTheApp() } }
    Announcement.keyboardAsked.whenPosted { [weak self] in
      Task { await self?.finishWhenAsked() }
    }
    Task { [weak self, session] in
      for await words in Observations({ session.appWords }) where words != nil {
        await self?.typeWordsOfTheApp()
      }
    }
    Task { [weak self, session] in
      for await limit in Observations({ session.timeLimit }) { self?.tell(of: limit) }
    }
    // The tightest point for memory is somewhere in a dictation.
    Task { [session] in
      var watch: KeyboardMemory.Watch?
      for await isBusy in Observations({ session.isRecording || session.isWriting }) {
        watch = isBusy ? watch ?? KeyboardMemory.Watch() : nil
      }
    }
  }

  /// iOS is short of memory: the model and cached cleanup data go at once.
  func memoryWarning() {
    TextCleanup.rest()
    eg1?.memoryWarning()
  }

  /// A soft tap, so a person can talk without looking. The web view records in a process of its
  /// own, and whether iOS mutes this tap meanwhile is unproven on a real iPhone.
  private func tapAsItListens() {
    // The keyboard on screen now: later ones reuse this recorder. iOS lets a keyboard vibrate
    // only with Full Access.
    guard let keyboard, keyboard.hasFullAccess else { return }
    UIImpactFeedbackGenerator(style: .soft, view: keyboard.view).impactOccurred()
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
    if DictationSession.fits(inBytesLeft: os_proc_available_memory()) { return true }
    keyboard?.makeRoom()
    return DictationSession.fits(inBytesLeft: os_proc_available_memory())
  }

  /// False when the field the recording began in is gone, or Undo is at work in it.
  private func typeIntoField(
    _ text: String, snippets: SnippetPresence, casual: CasualDelivery?
  ) -> Bool {
    guard !isTakingBack, let keyboard, let field, keyboard.currentDocumentIdentifier == field else {
      return false
    }
    let joinMark = pendingFullStop?.joinMark(
      for: text, in: keyboard.typedReading, snippets: snippets, casualModeOn: casual != nil)
    forgetPendingFullStop()
    let typed = keyboard.insert(
      text, dictatedIn: session?.locale, snippets: snippets, joinMark: joinMark)
    if let mark = casual?.leftOffMark, let typed {
      pendingFullStop = PendingFullStop(
        mark: mark, field: field, before: typed.before, words: typed.words, after: typed.after,
        separator: typed.separator)
    }
    return true
  }

  /// The language a saved dictation was made in.
  private func locale(ofRecord id: UUID) -> Locale? {
    let folder = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroup)
    guard let folder else { return nil }
    let store = DictationStore(rootURL: folder.appending(path: "Dictations"))
    return (try? store.record(id: id)).map { Locale(identifier: $0.language) }
  }
}
