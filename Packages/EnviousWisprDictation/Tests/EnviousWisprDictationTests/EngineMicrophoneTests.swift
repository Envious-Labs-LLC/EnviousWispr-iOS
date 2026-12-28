import AVFAudio
import Synchronization
import Testing

@testable import EnviousWisprDictation

/// The real engine and recorder, hearing a tone the test plays to them: the Mac's own microphone
/// stays off.
@MainActor final class EngineMicrophoneTests {
  let session = FakeAudioSession()
  let engine: FedEngine
  let microphone: EngineMicrophone
  var events: [MicrophoneEvent] = []

  /// How much has been heard.
  var seconds: Double {
    events.reduce(0) {
      if case .audio(let audio) = $1 {
        $0 + SpeechAudio.duration(ofBytes: audio.count)
      } else {
        $0
      }
    }
  }
  var ending: MicrophoneEvent? {
    events.last.flatMap { if case .audio = $0 { nil } else { $0 } }
  }

  init() throws {
    let engine = try FedEngine()
    self.engine = engine
    microphone = EngineMicrophone(
      EngineRecorder(session: session, patience: .seconds(20)) { engine.engine })
    microphone.onEvent = { [weak self] in self?.events.append($0) }
  }

  @Test func nothingSaidBeforeTheStopIsLost() async throws {
    microphone.start()
    let playing = engine.play()
    defer { playing.cancel() }
    try await until { self.seconds > 0.5 }
    let played = engine.seconds
    microphone.stop()
    try await until { self.ending != nil }
    #expect(ending == .stopped)
    #expect(seconds >= played - 0.01 && seconds < played + 0.5, "\(seconds) of \(played)")
    guard case .audio(let block) = try #require(events.dropFirst().first) else {
      return #expect(Bool(false))
    }
    let heard = tone(in: block)
    #expect(abs(heard.frequency - 1_000) < 30, "\(heard.frequency) Hz")
    #expect(abs(heard.amplitude - 0.5) < 0.05, "half as loud as it can be: \(heard.amplitude)")
    #expect(session.isOpen == false)
  }

  @Test func aCallEndsTheRecordingAndKeepsWhatWasSaid() async throws {
    microphone.start()
    let playing = engine.play()
    defer { playing.cancel() }
    try await until { self.seconds > 0.5 }
    session.lose()
    try await until { self.ending != nil }
    #expect(ending == .interrupted)
    #expect(seconds > 0.5)
    #expect(session.isOpen == false)
  }

  /// As when AirPods come or go. The first engine has stopped, and knows only the old sound.
  @Test func aNewMicrophoneGoesOnWithTheRecording() async throws {
    let next = try FedEngine(rate: 24_000)
    let engines = Mutex([engine, next])
    let microphone = EngineMicrophone(
      EngineRecorder(session: session, patience: .seconds(20)) {
        engines.withLock { $0.removeFirst() }.engine
      })
    microphone.onEvent = { [weak self] in self?.events.append($0) }
    microphone.start()
    let before = engine.play()
    try await until { self.seconds > 0.5 }
    before.cancel()
    await before.value
    let played = engine.seconds
    engine.engine.stop()
    NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine.engine)

    let after = next.play()
    defer { after.cancel() }
    try await until { self.seconds > played + 0.5 }
    let all = played + next.seconds
    microphone.stop()
    try await until { self.ending != nil }
    #expect(ending == .stopped)
    // A block that the first engine was still filling is lost with it.
    #expect(seconds >= all - 0.15 && seconds < all + 0.5, "\(seconds) of \(all)")
    let pieces = events.compactMap { if case .audio(let audio) = $0 { audio } else { nil } }
    let second = try #require(pieces.dropFirst().first)
    let lastButOne = try #require(pieces.dropLast().last)
    #expect(abs(tone(in: second).frequency - 1_000) < 30)
    #expect(abs(tone(in: lastButOne).frequency - 500) < 30)
  }

  @Test func withoutPermissionItSaysSo() async throws {
    session.refuse()
    microphone.start()
    try await until { self.ending != nil }
    #expect(events == [.failed("NotAllowedError")])
  }

  @Test func nothingIsHeardOfACancelledRecording() async throws {
    microphone.start()
    await session.opened()
    microphone.cancel()
    await session.closed()
    #expect(events.isEmpty)
  }

  /// Returns once the condition holds, and fails if it never does.
  private func until(_ condition: () -> Bool) async throws {
    // deadline-fallback: the signal is the condition itself, looked for here
    for _ in 0..<2_000 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
    #expect(condition())
  }
}

final class FedEngine: @unchecked Sendable {
  let engine = AVAudioEngine()
  private let format: AVAudioFormat
  private let tone: AVAudioPCMBuffer

  /// The tone swings 1,000 times a second at the usual rate, and half as often at half of it.
  init(rate: Double = 48_000) throws {
    format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
    tone = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480)!
    for frame in 0..<480 {
      tone.floatChannelData![0][frame] = 0.5 * sin(Float(frame) * 2 * .pi / 48)
    }
    try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 480)
    engine.inputNode.setManualRenderingInputPCMFormat(format) { [tone] frames in
      tone.frameLength = frames
      return UnsafePointer(tone.audioBufferList)
    }
    engine.connect(engine.inputNode, to: engine.mainMixerNode, format: format)
  }

  /// How much has been played.
  var seconds: Double { Double(frames.load(ordering: .relaxed)) / format.sampleRate }
  private let frames = Atomic(0)

  /// Plays the tone at the pace of a real microphone until cancelled.
  func play() -> Task<Void, Never> {
    Task.detached { [self] in
      let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480)!
      while !Task.isCancelled {
        if engine.isRunning, (try? engine.renderOffline(480, to: output)) == .success {
          frames.add(480, ordering: .relaxed)
        }
        try? await Task.sleep(for: .milliseconds(10))  // test-fixture-timer: the microphone's pace
      }
    }
  }
}

final class FakeAudioSession: AudioSession {
  private struct State {
    var isOpen = false
    var isRefused = false
    var lost: (@Sendable () -> Void)?
  }
  private let state = Mutex(State())
  private let changes = AsyncStream.makeStream(of: Bool.self)
  var isOpen: Bool { state.withLock { $0.isOpen } }

  func open(lost: @escaping @Sendable () -> Void) throws {
    try state.withLock {
      if $0.isRefused { throw MicrophoneRefused() }
      $0.isOpen = true
      $0.lost = lost
    }
    changes.continuation.yield(true)
  }

  func close() {
    state.withLock { $0.isOpen = false }
    changes.continuation.yield(false)
  }

  func refuse() { state.withLock { $0.isRefused = true } }
  func lose() { state.withLock { $0.lost }?() }
  func opened() async { for await isOpen in changes.stream where isOpen { return } }
  func closed() async { for await isOpen in changes.stream where !isOpen { return } }
}
