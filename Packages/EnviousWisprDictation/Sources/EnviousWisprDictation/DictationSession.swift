import EnviousWisprCore
import Foundation
import Observation

/// One dictation at a time: microphone on, audio in, text out. With a journal, what was said
/// outlives this process.
@MainActor @Observable public final class DictationSession {
  public enum Problem: String, Sendable {
    /// This process cannot use the microphone (for example in Lockdown Mode).
    case cannotRecord
    case microphoneRefused
    case microphoneSilent
    case nothingHeard
    case languageNotReady
    case languageNotSupported
    case transcriptionFailed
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
  }

  public private(set) var phase: Phase = .idle {
    didSet {
      guard phase == .idle, mustLookAgain else { return }
      mustLookAgain = false
      Task { await recover() }
    }
  }
  public private(set) var level: Float = 0
  /// `nil` until the recorder has reported.
  public private(set) var canRecord: Bool?

  /// Why the words just typed were not polished.
  public private(set) var polishProblem: PolishProblem?

  /// Oldest first.
  private var waiting: [WaitingText] = []

  /// Puts the text where the person is writing. False when that place is gone: the words wait.
  @ObservationIgnored public var deliver: ((String) -> Bool)?
  /// Audio kept after a transcription failed, so the same words can be tried again.
  @ObservationIgnored public private(set) var unfinishedAudio: Data?

  @ObservationIgnored private let microphone: any Microphone
  @ObservationIgnored private let speech: any SpeechTranscribing
  @ObservationIgnored private let polisher: (any TextPolishing)?
  @ObservationIgnored private let journal: DictationJournal?
  @ObservationIgnored private let limits: Limits
  @ObservationIgnored private let pause: Pause
  @ObservationIgnored private var locale = Locale.current
  @ObservationIgnored private var audio = Data()
  /// The audio came from an earlier keyboard or app, so nobody is waiting for its words here.
  @ObservationIgnored private var isLeftover = false
  /// Something an earlier keyboard or app left waits until this dictation is over.
  @ObservationIgnored private var mustLookAgain = false
  @ObservationIgnored private var run = 0
  @ObservationIgnored private var polishing: Task<CloudPolishResult, Never>?
  /// What the person had chosen when this dictation began. Nothing else may get its words.
  @ObservationIgnored private var polishModel: CloudPolishModel?
  /// The microphone was told to stop and has not confirmed it yet.
  @ObservationIgnored private var awaitingStop = false
  @ObservationIgnored private var timers: [Task<Void, Never>] = []

  public typealias Pause = @Sendable (Duration) async throws -> Void

  public struct Limits: Sendable {
    public var start: Duration = .seconds(8)
    public var sign: Duration = .seconds(1)
    public var stop: Duration = .seconds(2)
    public var longestSeconds = 300
    public init() {}
  }

  public init(
    microphone: any Microphone, speech: any SpeechTranscribing,
    polisher: (any TextPolishing)? = nil, journal: DictationJournal? = nil,
    limits: Limits = Limits(),
    pause: @escaping Pause = { try await Task.sleep(for: $0) }
  ) {
    self.microphone = microphone
    self.speech = speech
    self.polisher = polisher
    self.journal = journal
    self.limits = limits
    self.pause = pause
    microphone.onEvent = { [weak self] in self?.receive($0) }
  }

  public var isRecording: Bool { phase.isRecording }
  public var isWriting: Bool { phase == .transcribing || phase == .polishing }
  private var isBusy: Bool { isRecording || isWriting }

  public func start(locale: Locale) {
    guard !isBusy else { return }
    guard canRecord != false else {
      phase = .failed(.cannotRecord)
      return
    }
    run += 1
    journal?.discard()
    self.locale = locale
    audio = Data()
    isLeftover = false
    polishModel = polisher?.chosenModel
    unfinishedAudio = nil
    polishProblem = nil
    level = 0
    phase = .starting
    microphone.start()
    startTimers()
  }

  /// Ends the recording and turns what was said into text.
  public func finish() {
    switch phase {
    case .starting, .listening:
      // Even before the first audio arrives, the microphone may hold a short word.
      stopTimers()
      phase = .transcribing
      awaitingStop = true
      microphone.stop()
      startStopDeadline()
    default:
      break
    }
  }

  /// Throws the recording away, and any kept after a failure.
  public func cancel() {
    run += 1
    stopTimers()
    polishing?.cancel()
    polishProblem = nil
    awaitingStop = false
    microphone.cancel()
    journal?.discard()
    audio = Data()
    unfinishedAudio = nil
    level = 0
    phase = .idle
  }

  public func retry() {
    guard case .failed = phase, let kept = unfinishedAudio else { return }
    run += 1
    audio = kept
    unfinishedAudio = nil
    transcribe()
  }

  public func forgetPolishProblem() { polishProblem = nil }

  /// Words no field has taken.
  public var waitingText: String? {
    waiting.reduce(nil) { ($0 ?? "") + InsertionSpacing.text($1.text, after: $0) }
  }

  /// The saved copy goes only after `type` has put the words in a field.
  public func insertWaitingText(_ type: (String) -> Void) {
    guard let waitingText else { return }
    type(waitingText)
    let problem = waiting.compactMap(\.polishProblem).last
    forgetWaitingText()
    polishProblem = problem
  }

  public func forgetWaitingText() {
    journal?.remove(waiting.compactMap(\.claim))
    waiting = []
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
    var found: DictationJournal.Leftovers
    var before: [WaitingText]
    repeat {
      before = waiting
      let unsaved = before.filter { !$0.isSaved }
      found = await journal.leftovers(besides: Set(unsaved.compactMap(\.claim?.recordID)))
      found.texts += unsaved
    } while before != waiting
    // The saved copies do not say why they were not polished.
    for index in found.texts.indices where found.texts[index].isSaved {
      let id = found.texts[index].claim?.recordID
      found.texts[index].polishProblem = before.first { $0.claim?.recordID == id }?.polishProblem
    }
    waiting = found.texts
    if let id = found.recording {
      if phase == .idle { await takeUp(id, from: journal) } else { mustLookAgain = true }
    }
    return found.mayFindMoreLater
  }

  private func takeUp(_ id: UUID, from journal: DictationJournal) async {
    run += 1
    let current = run
    phase = .transcribing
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
    // Nobody knows what was chosen when it was made, so its words stay on this iPhone.
    polishModel = nil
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
    case .audio(let piece, let level):
      guard isRecording || awaitingStop else { return }
      if phase == .starting { phase = .listening }
      if audio.isEmpty, !piece.isEmpty { journal?.begin(language: locale.identifier) }
      audio.append(piece)
      journal?.add(piece)
      self.level = level
      if phase == .listening, audio.count >= limits.longestSeconds * SpeechAudio.bytesPerSecond {
        finish()
      }
    case .stopped, .interrupted:
      guard isRecording || awaitingStop else { return }
      transcribe()
    case .failed(let reason):
      guard isRecording || awaitingStop else { return }
      // Whatever was already said is still worth turning into text.
      if audio.isEmpty {
        fail(reason == "NotAllowedError" ? .microphoneRefused : .cannotRecord)
      } else {
        transcribe()
      }
    }
  }

  private func transcribe() {
    stopTimers()
    awaitingStop = false
    level = 0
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
    Task {
      let result: Result<String, any Error>
      do {
        result = .success(try await speech.transcribe(recording, locale: locale))
      } catch {
        result = .failure(error)
      }
      guard current == run else { return }
      switch result {
      case .success(let text) where text.isEmpty:
        if isLeftover { cancel() } else { fail(.nothingHeard) }
      case .success(let text):
        let (words, problem) = await polished(text)
        guard current == run else { return }
        if !isLeftover, deliver?(words) == true {
          journal?.discard()
          polishProblem = problem
          phase = .idle
        } else {
          await wait(with: words, problem)
        }
      case .failure(let error):
        let failure = error as? SpeechFailure
        // Trying again cannot help here, so the next tap starts afresh.
        guard failure != .languageNotSupported else { return fail(.languageNotSupported) }
        unfinishedAudio = recording
        fail(failure == .languageNotInstalled ? .languageNotReady : .transcriptionFailed)
      }
    }
  }

  /// The text as it was whenever polish is off or goes wrong.
  private func polished(_ text: String) async -> (String, PolishProblem?) {
    guard let polisher, let model = polishModel, model == polisher.chosenModel,
      AIPolish.isLongEnough(text, locale: locale)
    else { return (text, nil) }
    // A keyboard closed from here on leaves these words, not a recording to begin again with.
    journal?.saveDraft(text)
    phase = .polishing
    let polishing = Task { [locale] in
      await polisher.polish(text, with: model, locale: locale)
    }
    self.polishing = polishing
    let result = await polishing.value
    return (result.text, PolishProblem(provider: model.provider, result: result))
  }

  private func wait(with text: String, _ problem: PolishProblem?) async {
    let current = run
    let kept = if let journal { await journal.keep(text) } else { WaitingText(text: text) }
    guard current == run else {
      journal?.remove([kept?.claim].compactMap(\.self))
      return
    }
    if var kept {
      kept.polishProblem = problem
      waiting.append(kept)
    }
    phase = .idle
  }

  private func fail(_ problem: Problem) {
    stopTimers()
    level = 0
    audio = Data()
    phase = .failed(problem)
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
          microphone.keepAlive()
          do { try await pause(limits.sign) } catch { return }
        }
      },
    ]
  }

  /// A recorder that hangs must not keep the microphone on or lose what was said.
  private func startStopDeadline() {
    let current = run
    timers = [
      Task { [weak self, pause, limits] in
        try? await pause(limits.stop)
        guard !Task.isCancelled, let self, run == current, awaitingStop else { return }
        microphone.cancel()
        transcribe()
      }
    ]
  }

  private func stopTimers() {
    for timer in timers { timer.cancel() }
    timers = []
  }
}
