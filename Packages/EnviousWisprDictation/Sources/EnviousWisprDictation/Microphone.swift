import Foundation

public enum MicrophoneEvent: Equatable, Sendable {
  /// Reported once the recorder has loaded: whether this process can record at all.
  /// Lockdown Mode is the known case where it cannot.
  case available(Bool)
  /// Audio in the shape described by `SpeechAudio`. The first one means the microphone is live.
  case audio(Data, level: Float)
  /// The microphone is off and everything recorded has been delivered.
  case stopped
  /// The system took the microphone away. It is off; what was recorded has been delivered.
  case interrupted
  case failed(String)
}

@MainActor public protocol Microphone: AnyObject {
  var onEvent: ((MicrophoneEvent) -> Void)? { get set }
  func start()
  /// Turns the microphone off after its last audio, then reports `.stopped`.
  func stop()
  /// Turns the microphone off now. Reports nothing further for this recording.
  func cancel()
  /// Proves the owner is still running. The microphone turns itself off without it.
  func keepAlive()
}
