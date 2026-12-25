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
#endif
