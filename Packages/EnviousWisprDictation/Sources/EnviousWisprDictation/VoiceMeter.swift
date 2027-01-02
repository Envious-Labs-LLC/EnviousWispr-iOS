import Foundation

/// How loud the voice is, from 0 to 1, for what moves on screen while someone dictates.
///
/// Every 32 ms of recorded audio is measured against two things the meter remembers. The room
/// is the quietest moment of the last 1.5 seconds, so that steady noise reads as rest. The
/// voice is the loudest moment of late, so that a near and a far microphone move alike.
///
/// Levels here are in decibels below full scale.
struct VoiceMeter {
  struct FrameReading: Equatable, Sendable {
    let level: Float
    let loudnessDB: Float
    let roomDB: Float
    let isHeard: Bool
  }

  /// Samples in a reading: 32 ms of `SpeechAudio`.
  private static let frame = 512
  static let frameDuration: TimeInterval = Double(frame) / SpeechAudio.sampleRate
  static let roomWindow = 47
  /// The room before it has been heard, and when nothing is left to hear it by.
  private static let unheardRoom: Float = -50
  /// No room is taken to be quieter than this, so tiny sounds in a silent one stay still.
  private static let quietestRoom: Float = -66
  /// The voice before it has been heard.
  private static let unheardVoice: Float = -20
  /// How much the remembered voice fades in a reading: about 3 dB a second.
  private static let fade: Float = 0.1
  /// How far above the room a sound has to rise to move anything.
  private static let margin: Float = 8
  /// Left above the loudest voice heard, so that it does not sit at 1.
  private static let headroom: Float = 3
  /// The least and the most that lies between rest and 1.
  private static let spans: ClosedRange<Float> = 18...48

  /// The last 1.5 seconds, one place a reading. Infinity marks a reading that said nothing.
  private var rooms = [Float](repeating: VoiceMeter.unheardRoom, count: VoiceMeter.roomWindow)
  private var next = 0
  private var voice = VoiceMeter.unheardVoice
  private var level: Float = 0

  /// The reading being filled.
  private var count = 0
  private var sum: Float = 0
  private var squares: Float = 0
  private var soundInFirstHalf = false
  private var soundInSecondHalf = false
  private var trailingOddByte: UInt8?

  /// The loudest reading this audio completes, or the last value when it completes none.
  /// The audio is in the shape `SpeechAudio` describes.
  mutating func hear(_ audio: Data) -> Float {
    hearFrames(audio).loudest
  }

  /// Completes every 32 ms frame present in `audio`, returning both the loudest normalized level
  /// (or the previous `level` when no frame completed) and the completed per-frame metrics.
  mutating func hearFrames(_ audio: Data) -> (loudest: Float, frames: [FrameReading]) {
    guard !audio.isEmpty else { return (level, []) }
    var loudest: Float?
    var frames: [FrameReading] = []
    var startOffset = 0
    if let odd = trailingOddByte {
      trailingOddByte = nil
      let value = Int16(bitPattern: UInt16(odd) | (UInt16(audio[audio.startIndex]) << 8))
      consumeSample(value, frames: &frames, loudest: &loudest)
      startOffset = 1
    }
    let remaining = audio.count - startOffset
    let evenEnd = startOffset + (remaining & ~1)
    if evenEnd > startOffset {
      audio.withUnsafeBytes { bytes in
        for offset in stride(from: startOffset, to: evenEnd, by: 2) {
          let value = Int16(
            littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self))
          consumeSample(value, frames: &frames, loudest: &loudest)
        }
      }
    }
    if remaining & 1 == 1 {
      trailingOddByte = audio.last
    }
    level = loudest ?? level
    return (level, frames)
  }

  private mutating func consumeSample(
    _ value: Int16, frames: inout [FrameReading], loudest: inout Float?
  ) {
    let sample = Float(value) / 32_768
    sum += sample
    squares += sample * sample
    if value != 0 {
      if count < Self.frame / 2 { soundInFirstHalf = true } else { soundInSecondHalf = true }
    }
    count += 1
    if count == Self.frame {
      let reading = read()
      frames.append(reading)
      loudest = max(loudest ?? 0, reading.level)
    }
  }

  private mutating func read() -> FrameReading {
    // Power about the mean, so that a microphone resting off centre is not taken for sound.
    let mean = sum / Float(Self.frame)
    let loudness = 10 * log10(max(squares / Float(Self.frame) - mean * mean, 1e-16))
    // A microphone that is just opening sends zeros, which say nothing about the room.
    let heard = soundInFirstHalf && soundInSecondHalf
    (count, sum, squares, soundInFirstHalf, soundInSecondHalf) = (0, 0, 0, false, false)

    rooms[next] = heard ? loudness : .infinity
    next = (next + 1) % rooms.count
    let quietest = rooms.min() ?? .infinity
    let room = max(quietest.isFinite ? quietest : Self.unheardRoom, Self.quietestRoom)
    voice = max(voice - Self.fade, heard ? loudness : -.infinity)

    let rest = room + Self.margin
    let span = min(
      max(voice - rest + Self.headroom, Self.spans.lowerBound), Self.spans.upperBound)
    let normalized = min(max((loudness - rest) / span, 0), 1)
    return FrameReading(
      level: normalized,
      loudnessDB: loudness,
      roomDB: room,
      isHeard: heard
    )
  }
}
