import AVFAudio

/// The one audio shape used between recording, storage and transcription:
/// 16 kHz, mono, signed 16-bit samples with no header, so any prefix is readable.
public enum SpeechAudio {
  public static let sampleRate = 16_000.0
  public static let bytesPerSecond = 32_000

  public static func duration(ofBytes count: Int) -> Double {
    Double(count) / Double(bytesPerSecond)
  }

  static func format(sampleRate: Double) -> AVAudioFormat? {
    AVAudioFormat(
      commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true)
  }

  static func buffer(from pcm: Data, format: AVAudioFormat) -> AVAudioPCMBuffer? {
    let frames = pcm.count / MemoryLayout<Int16>.size
    guard frames > 0,
      let buffer = AVAudioPCMBuffer(
        pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
      let samples = buffer.int16ChannelData
    else { return nil }
    buffer.frameLength = AVAudioFrameCount(frames)
    pcm.withUnsafeBytes { bytes in
      UnsafeMutableRawPointer(samples[0]).copyMemory(
        from: bytes.baseAddress!, byteCount: frames * MemoryLayout<Int16>.size)
    }
    return buffer
  }

  static func data(from buffer: AVAudioPCMBuffer) -> Data {
    guard buffer.frameLength > 0, let samples = buffer.int16ChannelData else { return Data() }
    return Data(bytes: samples[0], count: Int(buffer.frameLength) * MemoryLayout<Int16>.size)
  }
}

/// Converts audio piece by piece, carrying the filter state across pieces, so a long
/// recording never has to be held or converted in one go.
final class PCMConverter {
  private let converter: AVAudioConverter
  private let input: AVAudioFormat
  private let output: AVAudioFormat

  init?(from input: AVAudioFormat, to output: AVAudioFormat) {
    guard let converter = AVAudioConverter(from: input, to: output) else { return nil }
    self.converter = converter
    self.input = input
    self.output = output
  }

  /// Pass `nil` once at the end to collect what the filter still holds.
  func convert(_ buffer: AVAudioPCMBuffer?) throws -> AVAudioPCMBuffer? {
    let ratio = output.sampleRate / input.sampleRate
    let frames = AVAudioFrameCount(Double(buffer?.frameLength ?? 0) * ratio) + 1_024
    guard let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: frames) else {
      throw SpeechFailure.unreadableAudio
    }
    let feed = Feed(buffer: buffer)
    var failure: NSError?
    let status = converter.convert(to: result, error: &failure) { _, inputStatus in
      feed.next(inputStatus)
    }
    if status == .error { throw failure ?? SpeechFailure.unreadableAudio }
    return result.frameLength > 0 ? result : nil
  }

  /// The converter calls back synchronously, inside `convert`, on the calling thread.
  private final class Feed: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?
    private let ending: Bool

    init(buffer: AVAudioPCMBuffer?) {
      self.buffer = buffer
      ending = buffer == nil
    }

    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
      guard let next = buffer else {
        status.pointee = ending ? .endOfStream : .noDataNow
        return nil
      }
      buffer = nil
      status.pointee = .haveData
      return next
    }
  }
}
