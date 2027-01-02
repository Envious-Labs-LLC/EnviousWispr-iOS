import EnviousWisprCore
import Foundation
import Observation

/// One dictation at a time: microphone on, audio in, text out. With a journal, what was said
/// outlives this process.
@MainActor @Observable public final class DictationSession {
  public enum Problem: String, Sendable {
    /// This process cannot use the microphone (for example in Lockdown Mode).
    case cannotRecord
    case notEnoughMemory
    case microphoneRefused
    case microphoneSilent
    case nothingHeard
    case languageNotReady
    case languageNotSupported
    case transcriptionFailed

    init(_ error: any Error) {
      self =
        switch error as? SpeechFailure {
        case .languageNotSupported: .languageNotSupported
        case .languageNotInstalled: .languageNotReady
        default: .transcriptionFailed
        }
    }
  }

  public enum Phase: Equatable, Sendable {
    case idle
    /// Asked for the microphone; nothing recorded yet. Never shown as listening.
    case starting
    case listening
    case transcribing
    /// The words are known, and saved. The company the person chose is improving them.
    case polishing
    case failed(Problem)

    public var isRecording: Bool { self == .starting || self == .listening }
    public var isWriting: Bool { self == .transcribing || self == .polishing }
  }

  /// How a recording stands against the longest one may be.
  public enum TimeLimit: Sendable {
    /// Still listening, with no more than `Limits.warningSeconds` to go.
    case near
    /// The limit stopped the recording, and the microphone is off.
    case reached
  }

  public private(set) var phase: Phase = .idle {
    didSet {
      if phase != .listening { level = 0 }
      guard phase == .idle, mustLookAgain else { return }
      mustLookAgain = false
      Task { await recover() }
    }
  }
  /// How loud the voice is now, for what moves on screen: from 0 to 1, and 0 while nobody
  /// speaks and in every phase but listening.
  public private(set) var level: Float = 0
  /// What the person seems to have said until now, for show only: the text is written afterwards,
  /// from the whole recording. Empty where nothing listens for it.
  public private(set) var liveWords = ""
  /// `nil` until the recorder has reported.
  public private(set) var canRecord: Bool?
  /// `nil` while there is nothing to say about the time a dictation has.
  public private(set) var timeLimit: TimeLimit?

  /// Why the words just typed were not polished.
  public private(set) var polishProblem: PolishProblem?

  /// Oldest first, by when their dictation began.
  private var waiting: [WaitingText] = []
  /// Records whose words have gone into a field or were turned down. A look at the folder that was
  /// already on its way must not bring them back.
  @ObservationIgnored private var used: Set<UUID> = []

  /// Puts the text (and snippet edge presence) where the person is writing.
  /// False when that place is gone: the words wait.
  @ObservationIgnored public var deliver: ((String, SnippetPresence) -> Bool)?
  /// Asked about words `deliver` did not take: whether they are on the clipboard, and so somewhere
  /// else as well.
  @ObservationIgnored public var isOnClipboard: (() -> Bool)?
  /// The first audio has arrived, so the microphone is truly on. Once for a recording, and never
  /// when it did not start.
  @ObservationIgnored public var startedListening: (() -> Void)?
  /// Asked before the microphone opens. False when iOS would soon end this process for its memory.
  @ObservationIgnored public var hasRoomToRecord: () -> Bool = { true }
  /// Asked when iOS refuses the microphone. True when the person has allowed it, so that it is only
  /// refused in this process.
  @ObservationIgnored public var isMicrophoneAllowed: () -> Bool = { false }
  /// Asked at `start` for how many seconds of post-speech silence end the recording automatically.
  @ObservationIgnored public var silenceStopDelay: @Sendable () -> TimeInterval?
  /// Audio kept after a transcription failed, so the same words can be tried again.
  @ObservationIgnored public private(set) var unfinishedAudio: Data?

  @ObservationIgnored private let microphone: any Microphone
  @ObservationIgnored private let speech: any SpeechTranscribing
  @ObservationIgnored private let live: (any LiveTranscribing)?
  @ObservationIgnored private let cleanup: SpeechCleanup
  @ObservationIgnored private let polisher: (any TextPolishing)?
  @ObservationIgnored private let onDevice: (any OnDevicePolishing)?
  @ObservationIgnored private let journal: DictationJournal?
  @ObservationIgnored public let limits: Limits
  @ObservationIgnored private let pause: Pause
  /// The language of the dictation going on, or of the last one. It belongs to the recording.
  public private(set) var locale = Locale(identifier: "en-US")
  @ObservationIgnored private var audio = Data()
  /// When the person asked for the dictation going on.
  @ObservationIgnored private var startedAt = Date.distantPast
  /// The limit ended the recording whose last audio is still arriving.
  @ObservationIgnored private var endedByLimit = false
  /// The audio came from an earlier keyboard or app, so nobody is waiting for its words here.
  @ObservationIgnored private var isLeftover = false
  /// Something an earlier keyboard or app left waits until this dictation is over.
  @ObservationIgnored private var mustLookAgain = false
  @ObservationIgnored private var run = 0
  @ObservationIgnored private var polishing: Task<CloudPolishResult, Never>?
  /// What was to polish when this dictation began. Nothing else may get its words.
  private var polishChoice = PolishChoice.off
  /// Keeps a raw take unpolished across retries until cancelled or a fresh dictation starts.
  public private(set) var pendingSkipPolish = false
  /// The words of this dictation may no longer wait for any polish.
  @ObservationIgnored private var gaveUpPolish = false
  /// Signs of life given since the last audio.
  @ObservationIgnored private var signsSinceAudio = 0
  @ObservationIgnored private var totalAudioBytes = 0
  @ObservationIgnored private var sawNonSilentSample = false
  @ObservationIgnored private var trailingOddByte: UInt8?
  @ObservationIgnored private var meter = VoiceMeter()
  @ObservationIgnored private var silenceTracker = SilenceStopTracker()
  /// Listens for `liveWords`. It ends a little after the recording, once Apple's engine is free.
  @ObservationIgnored private var listening: Task<Void, Never>?
  @ObservationIgnored private var toLive: AsyncStream<Data>.Continuation?
  /// What a finished recording still waits for. Audio that arrives until then is kept.
  private var ending: Ending?
  @ObservationIgnored private var timers: [Task<Void, Never>] = []

  #if TESTER
    /// Told what each dictation became. Nothing waits for it, but for the words that must be kept
    /// before a model loads here.
    @ObservationIgnored public var report: (@Sendable (DictationReport) async -> Void)?
    /// The report of the dictation going on. None for a recording of an earlier keyboard or app.
    @ObservationIgnored private var attempt: DictationReport?
  #endif

  public typealias Pause = @Sendable (Duration) async throws -> Void

  private enum Ending { case lastWord, microphone }

  public struct Limits: Sendable {
    public var start: Duration = .seconds(8)
    public var sign: Duration = .seconds(1)
    /// A microphone sends audio several times a second, also when nobody speaks. After this many
    /// signs without any, it is off.
    public var signsWithoutAudio = 5
    /// How long the microphone stays on after the person ends the recording.
    public var lastWord: Duration = .milliseconds(300)
    public var stop: Duration = .seconds(2)
    /// How long the writing waits for the live words to give Apple's engine back.
    public var liveRest: Duration = .milliseconds(900)
    /// Writing may take as long as the recording lasted, which is slower than any iPhone we know
    /// of, and this much longer while the engine starts. Then it hangs.
    public var writingSeconds = 30
    /// The company's own 8 seconds, and a little more.
    public var polish: Duration = .seconds(10)
    public var longestSeconds = 300
    /// How long before the longest the person learns that the end is near.
    public var warningSeconds = 60
    /// How long words that are also on the clipboard wait for a keyboard.
    public var clipboardWordsWaitSeconds = 600
    /// Minimum audio bytes of dead/zero PCM before empty ASR reports `.microphoneSilent`.
    public var minZeroAudioBytes = SpeechAudio.bytesPerSecond / 2
    /// Maximum absolute 16-bit PCM sample value still treated as dead/silent hardware output.
    public var deadSampleThreshold = 2
    public init() {}
  }

  public init(
    microphone: any Microphone, speech: any SpeechTranscribing,
    live: (any LiveTranscribing)? = nil, cleanup: SpeechCleanup = SpeechCleanup(),
    polisher: (any TextPolishing)? = nil,
    onDevice: (any OnDevicePolishing)? = nil, journal: DictationJournal? = nil,
    limits: Limits = Limits(),
    pause: @escaping Pause = { try await Task.sleep(for: $0) },
    silenceStopDelay: @escaping @Sendable () -> TimeInterval? = { nil }
  ) {
    self.microphone = microphone
    self.speech = speech
    self.live = live
    self.cleanup = cleanup
    self.polisher = polisher
    self.onDevice = onDevice
    self.journal = journal
    self.limits = limits
    self.pause = pause
    self.silenceStopDelay = silenceStopDelay
    microphone.onEvent = { [weak self] in self?.receive($0) }
  }

  /// Whether a dictation fits in the memory iOS leaves this process, which is 0 when iOS does not
  /// know, as in the Simulator. A dictation takes about 5 MB there. A keyboard at rest may have
  /// little more, and one that iOS closes while it records loses no words, so only a certain end is
  /// a reason to refuse.
  public static func fits(inBytesLeft left: Int) -> Bool { left == 0 || left >= 5 << 20 }

  public var isRecording: Bool { phase.isRecording }
  /// Also in the moment after the person finished, while it still hears the last word.
  public var isMicrophoneOn: Bool { isRecording || ending != nil }
  public var isWriting: Bool { phase.isWriting }
  private var isBusy: Bool { isRecording || isWriting }

  public func start(locale: Locale, skipPolish: Bool = false) {
    guard !isBusy else { return }
    pendingSkipPolish = skipPolish
    timeLimit = nil
    endedByLimit = false
    #if TESTER
      attempt = DictationReport(startedAt: Date(), language: locale.identifier)
    #endif
    guard canRecord != false else {
      phase = .failed(.cannotRecord)
      #if TESTER
        conclude(.failed) { $0.problem = Problem.cannotRecord.rawValue }
      #endif
      return
    }
    guard hasRoomToRecord() else {
      phase = .failed(.notEnoughMemory)
      #if TESTER
        conclude(.failed) { $0.problem = Problem.notEnoughMemory.rawValue }
      #endif
      return
    }
    run += 1
    journal?.discard()
    self.locale = locale
    startedAt = Date()
    audio = Data()
    totalAudioBytes = 0
    sawNonSilentSample = false
    trailingOddByte = nil
    isLeftover = false
    polishChoice = skipPolish ? .off : PolishChoice(onDevice, polisher)
    #if TESTER
      attempt?.eg1AtStart = skipPolish ? nil : onDevice?.lastLook
    #endif
    gaveUpPolish = false
    unfinishedAudio = nil
    polishProblem = nil
    signsSinceAudio = 0
    liveWords = ""
    silenceTracker.reset(delay: silenceStopDelay())
    phase = .starting
    microphone.start()
    startTimers()
  }

  /// Returns once the microphone is on, or did not start. iOS lets an app that is not on screen go
  /// on only while it records, so whoever started it from outside must not say before that it is
  /// done.
  public func hasStarted() async {
    for await phase in Observations({ self.phase }) where phase != .starting { return }
  }

  /// Hears the recording going on as `locale`, from its beginning: the engine gets all of it.
  public func use(_ locale: Locale) {
    guard isRecording else { return }
    self.locale = locale
    silenceTracker.resetSilence()
    #if TESTER
      attempt?.language = locale.identifier
    #endif
    journal?.changeLanguage(locale.identifier)
    if toLive != nil { listenLive() }
  }

  /// Nil while AI polish is off or not recording; `true` when active for this recording, `false`
  /// when skipped for this take.
  @MainActor public var polishToggle: Bool? {
    guard isRecording else { return nil }
    if case .off = polishChoice { return nil }
    return !pendingSkipPolish
  }

  /// Changes whether AI polish runs for the recording currently in progress. Ignored when AI
  /// polish was off at start or once transcription begins.
  @MainActor public func setSkipPolishForCurrentTake(_ skip: Bool) {
    guard isRecording, pendingSkipPolish != skip else { return }
    if case .off = polishChoice { return }
    pendingSkipPolish = skip
    #if TESTER
      if case .onDevice = polishChoice {
        attempt?.eg1AtStart = skip ? nil : onDevice?.lastLook
      }
    #endif
  }

  /// Ends the recording and turns what was said into text. People tap while they still say their
  /// last word, so the microphone stays on a moment longer. `atOnce` is for a recording nobody
  /// can see any more.
  public func finish(atOnce: Bool = false) {
    if isRecording {
      stopTimers()
      stopLive()
      // Even before the first audio arrives, the microphone may hold a short word.
      phase = .transcribing
      ending = .lastWord
      if !atOnce { waitForLastWord() }
    }
    if atOnce, ending == .lastWord { stopMicrophone() }
  }

  private func stopMicrophone() {
    stopTimers()
    ending = .microphone
    // First, because a microphone may answer before `stop` returns. The writing has begun then, and
    // has ended this deadline and set its own.
    startStopDeadline()
    microphone.stop()
  }

  /// Throws the recording away. One that failed stays in the history, to be tried again there.
  public func cancel() {
    #if TESTER
      conclude(.cancelled)
    #endif
    run += 1
    stopTimers()
    stopLive()
    liveWords = ""
    polishing?.cancel()
    polishProblem = nil
    ending = nil
    timeLimit = nil
    endedByLimit = false
    pendingSkipPolish = false
    microphone.cancel()
    if unfinishedAudio == nil { journal?.discard() } else { journal?.setAside() }
    audio = Data()
    totalAudioBytes = 0
    sawNonSilentSample = false
    trailingOddByte = nil
    unfinishedAudio = nil
    cleanup.rest()
    phase = .idle
  }

  public func retry(skipPolish: Bool = false) {
    guard case .failed = phase, let kept = unfinishedAudio else { return }
    run += 1
    gaveUpPolish = false
    if skipPolish {
      pendingSkipPolish = true
      polishChoice = .off
    }
    audio = kept
    unfinishedAudio = nil
    #if TESTER
      if !isLeftover {
        attempt = DictationReport(startedAt: startedAt, language: locale.identifier)
        if !pendingSkipPolish { attempt?.eg1AtStart = onDevice?.lastLook }
      }
    #endif
    transcribe()
  }

  public func forgetPolishProblem() { polishProblem = nil }

  /// For an app that iOS is about to suspend: polish ends, or does not begin, and the words stay
  /// as the cleanup left them.
  public func stopPolishing() {
    gaveUpPolish = true
    polishing?.cancel()
  }

  /// For a keyboard that left the screen: the model on this iPhone stops at once, or does not
  /// load, and the words stay as the cleanup left them. A company's polish goes on.
  public func stopPolishingOnThisPhone() {
    guard case .onDevice = polishChoice else { return }
    stopPolishing()
  }

  /// Puts the limit message away. Not while recording or writing, when it is still news.
  public func forgetTimeLimit() {
    if !isBusy { timeLimit = nil }
  }

  /// The newest words no field has taken. Any older ones are offered once these are gone.
  public var waitingText: String? { waiting.last?.words.text }

  /// Whether those are the app's, which its card and Live Activity speak of.
  public var offersWordsOfTheApp: Bool { waiting.last?.claim?.owner.kind == .app }

  /// The words the app made of a dictation, waiting for a keyboard.
  public struct AppWords: Equatable, Sendable {
    public let id: UUID
    public let startedAt: Date
  }

  /// The newest of them.
  public var appWords: AppWords? {
    guard let text = waiting.last(where: { $0.claim?.owner.kind == .app }),
      let id = text.claim?.recordID, let startedAt = text.startedAt
    else { return nil }
    return AppWords(id: id, startedAt: startedAt)
  }

  /// Types the app's words, once. Only their record is settled: any other words still wait. False
  /// when they are no longer waiting.
  @discardableResult
  public func insertAppWords(_ words: AppWords, _ type: (String, SnippetPresence) -> Void) -> Bool {
    guard !isBusy, let index = waiting.firstIndex(where: { $0.claim?.recordID == words.id })
    else { return false }
    // Marked before they are typed, so that nothing offers them again meanwhile.
    used.insert(words.id)
    let text = waiting.remove(at: index)
    type(text.words.text, text.words.snippets)
    journal?.typedByThemselves(text)
    makeWay(for: words.startedAt, nowhereElseToo: false)
    return true
  }

  /// A dictation the app is working on now, which this process is not.
  public func dictationOfTheApp() async -> LiveDictation? {
    await journal?.liveDictation(of: .app)
  }

  /// The saved dictation this process is making now. Nil before its first audio, and when
  /// another began while this was being read.
  public func currentDictation() async -> UUID? {
    let current = run
    let id = await journal?.currentID()
    return current == run ? id : nil
  }

  /// What the other side asked of the dictation going on here, once.
  public func takeRequest(from requests: OutsideRequests) async -> OutsideRequests.Action? {
    guard isRecording || isWriting, let id = await currentDictation(), isRecording || isWriting
    else { return nil }
    return requests.take(for: id)
  }

  /// For the app, before it records: a keyboard that is recording is asked to finish instead,
  /// so that only one microphone is ever on. A keyboard that records is on screen and takes the
  /// request at once. False when no keyboard records or none answers: then the app records, and
  /// what a closed keyboard left is brought back as before.
  public func finishDictationOfTheKeyboard(
    _ requests: OutsideRequests, tell: () -> Void
  ) async -> Bool {
    guard let journal, let live = await journal.liveDictation(of: .keyboard), live.isRecording
    else { return false }
    requests.send(.finish, to: live.id)
    tell()
    // For about a second.
    for _ in 0..<20 {
      do { try await pause(.milliseconds(50)) } catch { break }
      guard requests.isWaiting(for: live.id), await journal.isStillRecording(live.id) else {
        return true
      }
    }
    return false
  }

  /// They stop being offered only after `type` has put them in a field.
  public func insertWaitingText(_ type: (String, SnippetPresence) -> Void) {
    guard let newest = waiting.last else { return }
    if let id = newest.claim?.recordID { used.insert(id) }
    type(newest.words.text, newest.words.snippets)
    if let typed = takeNewest() { journal?.settle(typed) }
    polishProblem = newest.polishProblem
  }

  /// Turns down the words `waitingText` has.
  public func forgetWaitingText() {
    if let turnedDown = takeNewest() { journal?.turnDown(turnedDown) }
  }

  /// The words `waitingText` has, off the list and not to be brought back by this process.
  private func takeNewest() -> WaitingText? {
    guard let newest = waiting.popLast() else { return nil }
    if let id = newest.claim?.recordID { used.insert(id) }
    return newest
  }

  /// What the journal has just put away on disk for newer words leaves the list too. One it could
  /// not move comes back at the next look.
  private func makeWay(for newer: Date, nowhereElseToo: Bool) {
    waiting.removeAll {
      $0.isSaved && ($0.startedAt ?? newer) < newer && (nowhereElseToo || $0.isOnClipboard)
    }
  }

  /// For the app, which has put the words on the clipboard: only their saved copy stays, and the
  /// keyboard offers it. Says why the newest were not polished.
  public func leaveWaitingTextToTheKeyboard() -> PolishProblem? {
    defer { waiting = [] }
    return waiting.last?.polishProblem
  }

  /// Brings back what an earlier keyboard or app was closed on: words nobody took, and a recording
  /// that never became text.
  public func recover() async {
    guard let journal, await lookForLeftovers(in: journal) else { return }
    // A recording may still be in the hands of whoever made it, so look once more.
    do { try await pause(.seconds(journal.staleAfter)) } catch { return }
    _ = await lookForLeftovers(in: journal)
  }

  /// True when there may be more to find later.
  private func lookForLeftovers(in journal: DictationJournal) async -> Bool {
    guard !isBusy else {
      mustLookAgain = true
      return false
    }
    if case .failed = phase, unfinishedAudio != nil {
      let current = run
      if await journal.letGoOfWrittenRecording(), current == run {
        unfinishedAudio = nil
        pendingSkipPolish = false
        phase = .idle
      }
    }
    var found: DictationJournal.Leftovers
    var before: [WaitingText]
    repeat {
      before = waiting
      let unsaved = before.filter { !$0.isSaved }
      found = await journal.leftovers(
        besides: used.union(unsaved.compactMap(\.claim?.recordID)),
        clipboardWordsWait: TimeInterval(limits.clipboardWordsWaitSeconds))
      found.texts += unsaved
    } while before != waiting
    // Two looks can overlap, and the words of the earlier one may have been used since.
    found.texts.removeAll { text in text.claim.map { used.contains($0.recordID) } ?? false }
    // The saved copies do not say why they were not polished.
    for index in found.texts.indices where found.texts[index].isSaved {
      let id = found.texts[index].claim?.recordID
      found.texts[index].polishProblem = before.first { $0.claim?.recordID == id }?.polishProblem
    }
    // A recording taken up can be older than words that waited before it, and so can words this
    // process alone has.
    waiting = found.texts.sorted {
      ($0.startedAt ?? .distantPast) < ($1.startedAt ?? .distantPast)
    }
    if let id = found.recording {
      if phase == .idle { await takeUp(id, from: journal) } else { mustLookAgain = true }
    }
    return found.mayFindMoreLater
  }

  private func takeUp(_ id: UUID, from journal: DictationJournal) async {
    run += 1
    let current = run
    timeLimit = nil
    totalAudioBytes = 0
    sawNonSilentSample = false
    trailingOddByte = nil
    phase = .transcribing
    #if TESTER
      attempt = nil
    #endif
    let recording = await journal.takeUp(id)
    guard current == run else { return }
    guard let recording else {
      phase = .idle
      return
    }
    // There may be others.
    mustLookAgain = true
    locale = Locale(identifier: recording.language)
    isLeftover = true
    pendingSkipPolish = false
    // Nobody knows what was chosen when it was made, so its words stay on this iPhone. Nor are
    // they polished here: a model may be what closed the app before.
    polishChoice = .off
    gaveUpPolish = false
    if let failure = recording.failure {
      unfinishedAudio = recording.audio
      fail(Problem(rawValue: failure) ?? .transcriptionFailed)
    } else {
      audio = recording.audio
      transcribe()
    }
  }

  private func receive(_ event: MicrophoneEvent) {
    switch event {
    case .available(let able):
      canRecord = able
      if !able, isRecording {
        microphone.cancel()
        fail(.cannotRecord)
      }
    case .audio(let piece):
      guard isRecording || ending != nil else { return }
      let isFirst = phase == .starting
      if isFirst {
        phase = .listening
        meter = VoiceMeter()
        // While the person speaks, so that even the shortest dictation finds it ready.
        Task { [cleanup, locale] in await cleanup.prepare(for: locale) }
      }
      signsSinceAudio = 0
      if audio.isEmpty, !piece.isEmpty {
        journal?.begin(language: locale.identifier, startedAt: startedAt)
      }
      audio.append(piece)
      scanAudio(piece)
      journal?.add(piece)
      if isFirst { listenLive() } else { toLive?.yield(piece) }
      if phase == .listening {
        let reading = meter.hearFrames(piece)
        level = reading.loudest
        watchTheTime()
        if phase == .listening, silenceTracker.ingest(reading.frames) {
          finish(atOnce: false)
        }
      }
      // Last, so that the first audio is kept before anyone is told.
      if isFirst { startedListening?() }
    case .stopped, .interrupted:
      guard isRecording || ending != nil else { return }
      transcribe()
    case .failed(let reason):
      guard isRecording || ending != nil else { return }
      // Whatever was already said is still worth turning into text.
      if audio.isEmpty {
        let isTheirs = reason == "NotAllowedError" && !isMicrophoneAllowed()
        fail(isTheirs ? .microphoneRefused : .cannotRecord)
      } else {
        transcribe()
      }
    }
  }

  /// Hears the recording from its beginning, also when another language was chosen meanwhile.
  private func listenLive() {
    stopLive()
    guard let live else { return }
    let before = listening
    let (pieces, toLive) = AsyncStream.makeStream(of: Data.self)
    toLive.yield(audio)
    self.toLive = toLive
    let current = run
    listening = Task { [weak self, locale] in
      await before?.value
      await live.listen(to: pieces, locale: locale) { [weak self] words in
        await self?.show(words, of: current, in: locale)
      }
    }
  }

  private func show(_ words: String, of dictation: Int, in language: Locale) {
    guard dictation == run, language == locale, isRecording else { return }
    liveWords = words
  }

  private func stopLive() {
    toLive?.finish()
    toLive = nil
    listening?.cancel()
  }

  /// Apple's engine may not serve two at once. The live words can be missed and the text cannot,
  /// so it waits only this long and is then written anyway. False when the time ran out.
  private func liveHasEnded() async -> Bool {
    guard let listening else { return true }
    let (end, ended) = AsyncStream.makeStream(of: Bool.self)
    let giveUp = Task { [pause, limits] in
      try? await pause(limits.liveRest)
      ended.yield(false)
    }
    Task {
      await listening.value
      ended.yield(true)
    }
    var ends = end.makeAsyncIterator()
    let hasEnded = await ends.next()
    giveUp.cancel()
    return hasEnded == true
  }

  /// The limit counts the audio itself, so the warning and the stop share one clock.
  private func watchTheTime() {
    let second = SpeechAudio.bytesPerSecond
    if audio.count >= limits.longestSeconds * second {
      endedByLimit = true
      finish()
    } else if timeLimit == nil,
      audio.count >= (limits.longestSeconds - limits.warningSeconds) * second
    {
      timeLimit = .near
    }
  }

  private func transcribe() {
    stopTimers()
    stopLive()
    ending = nil
    // The microphone is off from here on.
    if endedByLimit { timeLimit = .reached } else if timeLimit == .near { timeLimit = nil }
    endedByLimit = false
    journal?.finishAudio()
    guard !audio.isEmpty else {
      fail(.nothingHeard)
      return
    }
    phase = .transcribing
    let current = run
    let recording = audio
    let locale = locale
    audio = Data()
    #if TESTER
      let began = ContinuousClock.now
      let id = attempt?.id
      note(id) {
        $0.secondsRecorded = SpeechAudio.duration(ofBytes: recording.count)
      }
    #endif
    let writing = Task {
      let result: Result<(heard: String, cleaned: Transcript), any Error>
      let isEngineFree = await liveHasEnded()
      do {
        let heard: String
        do {
          heard = try await speech.transcribe(recording, locale: locale)
        } catch  where !isEngineFree && !Task.isCancelled {
          // Perhaps for want of an engine: once more when the live words have given theirs back.
          await listening?.value
          heard = try await speech.transcribe(recording, locale: locale)
        }
        result = .success((heard: heard, cleaned: await cleanup.clean(heard, locale: locale)))
      } catch {
        result = .failure(error)
      }
      // Unless the person cancelled and already speaks again.
      if !isRecording { cleanup.rest() }
      guard current == run else { return }
      stopTimers()
      #if TESTER
        note(id) {
          $0.secondsToWrite = began.duration(to: .now) / .seconds(1)
          $0.speechEngine = speech.lastEngine
        }
      #endif
      switch result {
      case .success(let output) where output.cleaned.text.isEmpty:
        if isLeftover {
          cancel()
        } else if isSilentMicrophoneTake(rawTranscript: output.heard) {
          fail(.microphoneSilent)
        } else {
          fail(.nothingHeard)
        }
      case .success(let output):
        let (words, problem) = await polished(output.cleaned)
        guard current == run else { return }
        if !isLeftover, deliver?(words.text, words.snippets) == true {
          journal?.delivered(words)
          makeWay(for: startedAt, nowhereElseToo: false)
          polishProblem = problem
          pendingSkipPolish = false
          phase = .idle
          #if TESTER
            conclude(.typed, with: words)
          #endif
        } else {
          // Asked only about words just offered: an older recording's are on no clipboard.
          let onClipboard = !isLeftover && isOnClipboard?() == true
          await wait(with: words, problem, onClipboard: onClipboard)
        }
      case .failure(let error):
        let problem = Problem(error)
        // Trying again cannot help here, so the next tap starts afresh.
        if problem != .languageNotSupported { unfinishedAudio = recording }
        fail(problem)
      }
    }
    // Counted in seconds that this process runs: iOS may stop it while it writes, and it goes on
    // once it is back.
    let most = limits.writingSeconds + Int(SpeechAudio.duration(ofBytes: recording.count))
    timers = [
      Task { [weak self, pause] in
        for _ in 0..<most {
          do { try await pause(.seconds(1)) } catch { return }
        }
        guard !Task.isCancelled, let self, run == current else { return }
        writing.cancel()
        // Words that still come belong to nobody: the recording is there to be tried again.
        run += 1
        unfinishedAudio = recording
        fail(.transcriptionFailed)
      }
    ]
  }

  /// The text as it was whenever polish is off or goes wrong.
  private func polished(_ words: Transcript) async -> (Transcript, PolishProblem?) {
    #if TESTER
      let id = attempt?.id
      note(id) {
        $0.heard = words.heard
        $0.before = words.text
      }
      func skipped(_ reason: DictationReport.Skip?) { note(id) { $0.noteNotGiven(reason) } }
    #endif
    let text = words.textForPolish
    let work: @Sendable () async -> CloudPolishResult
    let source: PolishProblem.Source
    let activeChoice: PolishChoice = pendingSkipPolish ? .off : polishChoice
    switch activeChoice {
    case .onDevice(let onDevice):
      work = { [locale, pause, limits] in
        await onDevice.polish(text, locale: locale) { try await pause(limits.polish) }
      }
      source = .thisIPhone
    // Still what the person wants now.
    case .cloud(let polisher, let model) where model == polisher.chosenModel:
      work = { [locale, pause, limits] in
        await polisher.polish(text, with: model, locale: locale) { try await pause(limits.polish) }
      }
      source = .company(model.provider)
    case .cloud, .off:
      #if TESTER
        if case .cloud = activeChoice { skipped(.choiceChanged) } else { skipped(nil) }
      #endif
      return (words, nil)
    }
    guard !gaveUpPolish, words.shouldPolish(locale: locale) else {
      #if TESTER
        skipped(gaveUpPolish ? .gaveUp : words.skipsPolish ? .onlySnippets : .tooShort)
      #endif
      return (words, nil)
    }
    // A keyboard closed from here on leaves these words, not a recording to begin again with.
    journal?.saveDraft(words)
    phase = .polishing
    if case .onDevice = activeChoice {
      // On disk before a model is loaded here: iOS may close a keyboard that polishes, without a
      // word, and these must be there when it next opens.
      let current = run
      #if TESTER
        // Written beside the draft, so that the words wait for the slower of the two.
        async let isReported: Void = checkpoint(id)
      #endif
      let isKept = await journal?.flushedDraft() ?? true
      #if TESTER
        await isReported
      #endif
      // Not saved, or cancelled or stopped while it saved: then no model is loaded.
      guard isKept, current == run, !gaveUpPolish else {
        #if TESTER
          skipped(isKept ? .gaveUp : .draftNotSaved)
        #endif
        return (words, nil)
      }
    }
    #if TESTER
      note(id) { $0.didRun = nil }
    #endif
    let polishing = Task { await work() }
    self.polishing = polishing
    #if TESTER
      let began = ContinuousClock.now
      let isHere = source == .thisIPhone
    #endif
    let answer = await polishing.value
    let resolved = words.resolvingPolish(answer)
    let englishVetoed = EmptyOutputFloor.isExplicitUnmappedLanguage(locale.identifier)
    let finalText = EmptyOutputFloor.recover(
      candidate: resolved.text,
      deterministicFallback: words.text,
      rawASR: words.heard,
      language: locale.identifier,
      englishVetoed: englishVetoed
    )
    let fellBackToFloor = finalText != resolved.text
    let finalSnippets = fellBackToFloor ? words.snippets : resolved.snippets
    let finalDidPolish = fellBackToFloor ? false : resolved.didPolish
    let finalFallbackReason: CloudPolishFallbackReason? =
      fellBackToFloor ? (resolved.fallbackReason ?? .outputRejected) : resolved.fallbackReason
    #if TESTER
      note(id) {
        $0.secondsToPolish = began.duration(to: .now) / .seconds(1)
        if isHere { $0.eg1AtPolish = onDevice?.lastLook }
        $0.note(
          answer, from: isHere ? .eg1 : .ownKey, accepted: finalDidPolish,
          reason: finalFallbackReason?.rawValue)
      }
    #endif
    let result = CloudPolishResult(
      text: finalText, didPolish: finalDidPolish,
      fallbackReason: finalFallbackReason)
    return (
      Transcript(
        heard: words.heard, text: finalText, snippets: finalSnippets),
      PolishProblem(source: source, result: result)
    )
  }

  private func wait(
    with words: Transcript, _ problem: PolishProblem?, onClipboard: Bool
  ) async {
    let current = run
    let kept =
      if let journal {
        await journal.keep(words, onClipboard: onClipboard)
      } else {
        WaitingText(words: words, isOnClipboard: onClipboard)
      }
    guard current == run else {
      if let kept { journal?.discard(kept) }
      return
    }
    if var kept {
      kept.polishProblem = problem
      let began = kept.startedAt ?? startedAt
      kept.startedAt = began
      makeWay(for: began, nowhereElseToo: !onClipboard)
      let place = waiting.firstIndex { ($0.startedAt ?? began) > began } ?? waiting.endIndex
      waiting.insert(kept, at: place)
    }
    pendingSkipPolish = false
    phase = .idle
    #if TESTER
      conclude(.waiting, with: words) { $0.isOnClipboard = onClipboard }
    #endif
  }

  private func scanAudio(_ piece: Data) {
    guard !piece.isEmpty else { return }
    totalAudioBytes += piece.count
    guard !sawNonSilentSample else { return }
    let threshold = limits.deadSampleThreshold
    var startOffset = 0
    if let odd = trailingOddByte {
      trailingOddByte = nil
      let sample = Int16(bitPattern: UInt16(odd) | (UInt16(piece[piece.startIndex]) << 8))
      if abs(Int(sample)) > threshold {
        sawNonSilentSample = true
        return
      }
      startOffset = 1
    }
    let remaining = piece.count - startOffset
    let evenEnd = startOffset + (remaining & ~1)
    if evenEnd > startOffset {
      piece.withUnsafeBytes { bytes in
        for offset in stride(from: startOffset, to: evenEnd, by: 2) {
          let sample = Int16(
            bitPattern: UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8))
          if abs(Int(sample)) > threshold {
            sawNonSilentSample = true
            return
          }
        }
      }
    }
    if !sawNonSilentSample, remaining & 1 == 1 {
      trailingOddByte = piece.last
    }
  }

  private func isSilentMicrophoneTake(rawTranscript: String) -> Bool {
    rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && totalAudioBytes >= limits.minZeroAudioBytes
      && !sawNonSilentSample
  }

  private func fail(_ problem: Problem) {
    stopTimers()
    stopLive()
    ending = nil
    if timeLimit == .near { timeLimit = nil }
    endedByLimit = false
    audio = Data()
    cleanup.rest()
    phase = .failed(problem)
    #if TESTER
      conclude(.failed) { $0.problem = problem.rawValue }
    #endif
    if unfinishedAudio == nil { journal?.discard() } else { journal?.fail(problem.rawValue) }
  }

  private func startTimers() {
    stopTimers()
    let current = run
    timers = [
      Task { [weak self, pause, limits] in
        try? await pause(limits.start)
        guard !Task.isCancelled, let self, run == current, phase == .starting else { return }
        microphone.cancel()
        fail(.microphoneSilent)
      },
      Task { [weak self, pause, limits] in
        while !Task.isCancelled {
          guard let self, run == current, isRecording else { return }
          if phase == .listening {
            signsSinceAudio += 1
            // Sound that has stopped arriving is not a voice.
            if signsSinceAudio > 1 { level = 0 }
            // Never go on showing that it listens. What was said until now becomes text.
            if signsSinceAudio > limits.signsWithoutAudio { return finish(atOnce: true) }
          }
          microphone.keepAlive()
          do { try await pause(limits.sign) } catch { return }
        }
      },
    ]
  }

  private func waitForLastWord() {
    let current = run
    timers = [
      Task { [weak self, pause, limits] in
        try? await pause(limits.lastWord)
        guard !Task.isCancelled, let self, run == current, ending == .lastWord else { return }
        stopMicrophone()
      }
    ]
  }

  /// A recorder that hangs must not keep the microphone on or lose what was said.
  private func startStopDeadline() {
    let current = run
    timers = [
      Task { [weak self, pause, limits] in
        try? await pause(limits.stop)
        guard !Task.isCancelled, let self, run == current, ending != nil else { return }
        microphone.cancel()
        transcribe()
      }
    ]
  }

  private func stopTimers() {
    for timer in timers { timer.cancel() }
    timers = []
  }

  #if TESTER
    /// Only while that dictation is the one going on: another may have begun meanwhile.
    private func note(_ id: UUID?, _ change: (inout DictationReport) -> Void) {
      guard var noted = attempt, noted.id == id else { return }
      change(&noted)
      attempt = noted
    }

    private func checkpoint(_ id: UUID?) async {
      guard var early = attempt, early.id == id else { return }
      early.ending = .polishing
      early.endedAt = Date()
      // Nobody knows yet, and if this is the last that is heard, nobody ever will.
      early.didRun = nil
      await report?(early)
    }

    /// One ending for each dictation. Without a dictation going on, nothing is told.
    private func conclude(
      _ ending: DictationReport.Ending, with words: Transcript? = nil,
      _ change: (inout DictationReport) -> Void = { _ in }
    ) {
      guard var ended = attempt else { return }
      attempt = nil
      ended.ending = ending
      ended.endedAt = Date()
      ended.after = words?.text
      if words == nil {
        ended.heard = nil
        ended.before = nil
      }
      change(&ended)
      guard let report else { return }
      Task { [ended] in await report(ended) }
    }
  #endif
}
