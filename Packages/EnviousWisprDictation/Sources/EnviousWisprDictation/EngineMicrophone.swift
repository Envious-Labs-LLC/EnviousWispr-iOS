import AVFAudio
import EnviousWisprCore

/// Records in the app, where iOS allows a whole audio engine, also while another app is on screen.
@MainActor public final class EngineMicrophone: Microphone {
  public var onEvent: ((MicrophoneEvent) -> Void)?

  private let recorder: EngineRecorder
  private var take = 0

  #if os(iOS)
    public convenience init(
      otherAudioMode: @escaping @Sendable () -> OtherAudioMode = { .pause },
      preferredInput: @escaping @Sendable () -> AudioInputPreference = {
        MicrophonePreferenceStore(appGroup: MicrophonePreferenceStore.defaultAppGroup)
          .readOrAutomatic()
      }
    ) {
      self.init(
        EngineRecorder(
          session: SystemAudioSession(mode: otherAudioMode, preferredInput: preferredInput)))
    }
  #endif

  init(_ recorder: EngineRecorder) { self.recorder = recorder }

  public func start() {
    take += 1
    let current = take
    let (events, sink) = AsyncStream.makeStream(of: MicrophoneEvent.self)
    Task { [weak self] in
      for await event in events {
        guard let self, take == current else { return }
        onEvent?(event)
      }
    }
    recorder.start(sink)
  }

  public func stop() { recorder.stop() }

  public func cancel() {
    take += 1
    recorder.cancel()
  }

  /// An app that iOS stopped records nothing, so there is no page to keep awake.
  public func keepAlive() {}
}

/// The engine and its audio session, off the main thread because both can take a while.
actor EngineRecorder {
  typealias Sink = AsyncStream<MicrophoneEvent>.Continuation

  private let queue = DispatchSerialQueue(label: "com.enviouswispr.recorder", qos: .userInitiated)
  nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

  private let makeEngine: @Sendable () -> AVAudioEngine
  private let session: any AudioSession
  /// How long a stop waits for the last block when the engine has gone quiet.
  private let patience: DispatchTimeInterval
  private var engine: AVAudioEngine?
  private var ear: Ear?
  private var sink: Sink?
  private var changes: (any NSObjectProtocol)?
  private var isStopping = false
  /// Which recording a late message from the engine belongs to.
  private var take = 0

  init(
    session: any AudioSession, patience: DispatchTimeInterval = .milliseconds(500),
    makeEngine: @escaping @Sendable () -> AVAudioEngine = { AVAudioEngine() }
  ) {
    self.session = session
    self.patience = patience
    self.makeEngine = makeEngine
  }

  nonisolated func start(_ sink: Sink) { inOrder { $0.begin(sink) } }
  nonisolated func stop() { inOrder { $0.finishSoon() } }
  nonisolated func cancel() { inOrder { $0.close(with: nil) } }

  private func begin(_ sink: Sink) {
    close(with: nil)
    take += 1
    self.sink = sink
    do {
      try session.open { [weak self, take] in
        self?.inOrder { if $0.take == take { $0.close(with: .interrupted) } }
      }
      try listen(with: makeEngine())
    } catch {
      // The name the web page's microphone gives it.
      close(with: .failed(error is MicrophoneRefused ? "NotAllowedError" : "\(error)"))
    }
  }

  private func listen(with engine: AVAudioEngine) throws {
    let format = engine.inputNode.outputFormat(forBus: 0)
    guard let ear = Ear(format) else { throw SpeechFailure.unreadableAudio }
    self.engine = engine
    self.ear = ear
    let block = AVAudioFrameCount(format.sampleRate / 10)
    engine.inputNode.installTap(onBus: 0, bufferSize: block, format: format) {
      [weak self, take] buffer, _ in
      let audio = ear.hear(buffer)
      self?.inOrder { if $0.take == take { $0.heard(audio) } }
    }
    changes = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
    ) { [weak self, take] _ in
      self?.inOrder { if $0.take == take { $0.microphoneChanged() } }
    }
    engine.prepare()
    try engine.start()
  }

  private func heard(_ audio: Data) {
    if !audio.isEmpty { sink?.yield(.audio(audio)) }
    if isStopping { close(with: .stopped) }
  }

  /// The engine hands audio over in blocks, so a stop waits for the block being filled: it holds
  /// the end of the last word.
  private func finishSoon() {
    guard sink != nil, !isStopping else { return }
    guard engine?.isRunning == true else { return close(with: .stopped) }
    isStopping = true
    queue.asyncAfter(deadline: .now() + patience) { [weak self, take] in
      self?.assumeIsolated { if $0.take == take { $0.close(with: .stopped) } }
    }
  }

  /// Headphones came or went, and the engine has stopped. It can still expect the sound of the old
  /// microphone, and iOS closes an app that listens for the wrong one, so a new engine takes over.
  private func microphoneChanged() {
    guard let engine, !engine.isRunning, !isStopping else { return }
    letGo(of: engine)
    engine.stop()
    handOverRest()
    session.reapplyPreferredInput()
    do { try listen(with: makeEngine()) } catch { close(with: .interrupted) }
  }

  /// Turns the microphone off. Without an event nobody hears any more of this recording.
  private func close(with event: MicrophoneEvent?) {
    guard let sink else { return }
    take += 1
    isStopping = false
    if let engine {
      letGo(of: engine)
      engine.stop()
    }
    engine = nil
    if let event {
      handOverRest()
      sink.yield(event)
    }
    sink.finish()
    self.sink = nil
    ear = nil
    session.close()
  }

  private func letGo(of engine: AVAudioEngine) {
    engine.inputNode.removeTap(onBus: 0)
    if let changes { NotificationCenter.default.removeObserver(changes) }
    changes = nil
  }

  private func handOverRest() {
    guard let rest = ear?.rest(), !rest.isEmpty else { return }
    sink?.yield(.audio(rest))
  }

  private nonisolated func inOrder(_ work: @escaping @Sendable (isolated EngineRecorder) -> Void) {
    queue.async { self.assumeIsolated(work) }
  }
}

/// Turns what the engine hears into `SpeechAudio`, on the engine's own thread.
final class Ear: @unchecked Sendable {
  private let lock = NSLock()
  /// Only used while holding the lock.
  private let converter: PCMConverter

  init?(_ format: AVAudioFormat) {
    guard format.sampleRate > 0, format.channelCount > 0,
      let output = SpeechAudio.format(sampleRate: SpeechAudio.sampleRate),
      let converter = PCMConverter(from: format, to: output)
    else { return nil }
    self.converter = converter
  }

  func hear(_ buffer: AVAudioPCMBuffer) -> Data { convert(buffer) }

  /// What the converter still holds, once at the end.
  func rest() -> Data { convert(nil) }

  private func convert(_ buffer: AVAudioPCMBuffer?) -> Data {
    lock.withLock { (try? converter.convert(buffer)).map(SpeechAudio.data(from:)) ?? Data() }
  }
}
