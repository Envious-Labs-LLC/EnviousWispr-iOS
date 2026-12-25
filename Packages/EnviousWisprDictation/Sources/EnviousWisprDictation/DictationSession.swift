import Foundation
import Observation

/// One dictation at a time: microphone on, audio in, text out.
@MainActor @Observable public final class DictationSession {
  public enum Problem: Equatable, Sendable {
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
    case failed(Problem)

    public var isRecording: Bool { self == .starting || self == .listening }
  }

  public private(set) var phase: Phase = .idle
  public private(set) var level: Float = 0
  /// `nil` until the recorder has reported.
  public private(set) var canRecord: Bool?

  @ObservationIgnored public var onText: ((String) -> Void)?
  /// Audio kept after a transcription failed, so the same words can be tried again.
  @ObservationIgnored public private(set) var unfinishedAudio: Data?

  @ObservationIgnored private let microphone: any Microphone
  @ObservationIgnored private let speech: any SpeechTranscribing
  @ObservationIgnored private let limits: Limits
  @ObservationIgnored private let pause: Pause
  @ObservationIgnored private var locale = Locale.current
  @ObservationIgnored private var audio = Data()
  @ObservationIgnored private var run = 0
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
    microphone: any Microphone, speech: any SpeechTranscribing, limits: Limits = Limits(),
    pause: @escaping Pause = { try await Task.sleep(for: $0) }
  ) {
    self.microphone = microphone
    self.speech = speech
    self.limits = limits
    self.pause = pause
    microphone.onEvent = { [weak self] in self?.receive($0) }
  }

  public var isRecording: Bool { phase.isRecording }

  public func start(locale: Locale) {
    guard !isRecording, phase != .transcribing else { return }
    guard canRecord != false else {
      phase = .failed(.cannotRecord)
      return
    }
    run += 1
    self.locale = locale
    audio = Data()
    unfinishedAudio = nil
    level = 0
    phase = .starting
    microphone.start()
    startTimers()
  }

  /// Ends the recording and turns what was said into text.
  public func finish() {
    switch phase {
    case .starting:
      // Nothing was recorded, and the microphone may still be opening: let it go.
      cancel()
    case .listening:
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
    awaitingStop = false
    microphone.cancel()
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
      audio.append(piece)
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
        fail(.nothingHeard)
      case .success(let text):
        phase = .idle
        onText?(text)
      case .failure(let error):
        let failure = error as? SpeechFailure
        // Trying again cannot help here, so the next tap starts afresh.
        guard failure != .languageNotSupported else { return fail(.languageNotSupported) }
        unfinishedAudio = recording
        fail(failure == .languageNotInstalled ? .languageNotReady : .transcriptionFailed)
      }
    }
  }

  private func fail(_ problem: Problem) {
    stopTimers()
    level = 0
    audio = Data()
    phase = .failed(problem)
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
