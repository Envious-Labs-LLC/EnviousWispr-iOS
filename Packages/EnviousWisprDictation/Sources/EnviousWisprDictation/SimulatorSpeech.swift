#if targetEnvironment(simulator)
  import Foundation

  /// The Simulator has no speech engine and a synthetic microphone. This states how much
  /// audio arrived, so the path around the engine can be exercised without pretending to
  /// recognise anything. Its "Um" is there to be tidied away. It is not compiled for a real
  /// iPhone.
  public struct SimulatorSpeech: SpeechTranscribing {
    public init() {}

    public func transcribe(_ audio: Data, locale: Locale) async throws -> String {
      guard !audio.isEmpty else { return "" }
      let seconds = SpeechAudio.duration(ofBytes: audio.count)
      return
        "Um, simulator recording, \(seconds.formatted(.number.precision(.fractionLength(1)))) seconds."
    }
  }

  /// Silence at the pace of a microphone. The app in a Simulator would otherwise record the room
  /// around the Mac.
  @MainActor public final class SimulatorMicrophone: Microphone {
    public var onEvent: ((MicrophoneEvent) -> Void)?
    private var recording: Task<Void, Never>?

    public init() {}

    public func start() {
      let block = Duration.milliseconds(100)
      let start = ContinuousClock.now
      recording = Task { [weak self] in
        var count = 0
        while !Task.isCancelled {
          try? await Task.sleep(for: block)
          guard !Task.isCancelled else { return }
          // A sleep can take longer than asked, but a recording is as long as it took.
          let new = Int((ContinuousClock.now - start) / block) - count
          count += new
          self?.onEvent?(.audio(Data(count: new * SpeechAudio.bytesPerSecond / 10), level: 0.2))
        }
      }
    }

    public func stop() {
      cancel()
      onEvent?(.stopped)
    }

    public func cancel() {
      recording?.cancel()
      recording = nil
    }

    public func keepAlive() {}
  }
#endif
