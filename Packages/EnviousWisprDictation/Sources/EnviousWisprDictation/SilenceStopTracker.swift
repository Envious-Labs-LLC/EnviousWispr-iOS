import Foundation

/// Tracks speech onset and post-speech silence using exact 32 ms `VoiceMeter` frames.
///
/// Silence timing arms only after sustained speech (>= 256 ms / 8 consecutive 32 ms frames) passes
/// both the normalized `VoiceMeter` activity threshold and a dip-resistant noise-floor gate,
/// preventing startup transients, desk taps, steady background noise, and brief quiet lulls inside
/// noisy rooms from falsely terminating a recording with `.nothingHeard`.
struct SilenceStopTracker: Sendable {
  static let onsetLevelThreshold: Float = 0.08
  static let rawFloorDB: Float = -45
  static let onsetLiftDB: Float = 8
  static let sustainLiftDB: Float = 6
  static let warmupLoudSpeechFloorDB: Float = -28
  static let fallbackRoomDB: Float = -50
  static let floorWindowSize = VoiceMeter.roomWindow
  static let onsetRequiredFrames = 8

  private(set) var delay: TimeInterval?
  private(set) var isArmed = false
  private(set) var consecutiveOnsetFrames = 0
  private var silentFrames = 0
  private var floorWindow: [Float] = []
  private var triggered = false

  var silentDuration: TimeInterval {
    TimeInterval(silentFrames) * VoiceMeter.frameDuration
  }

  /// Dip-resistant room floor in dBFS (median of recent non-speech frames), or `nil` before any
  /// non-speech frame has been observed.
  var stableFloorDB: Float? {
    guard !floorWindow.isEmpty else { return nil }
    let sorted = floorWindow.sorted()
    return sorted[sorted.count / 2]
  }

  mutating func reset(delay: TimeInterval?) {
    if let delay, delay > 0 {
      self.delay = delay
    } else {
      self.delay = nil
    }
    isArmed = false
    consecutiveOnsetFrames = 0
    silentFrames = 0
    floorWindow = []
    triggered = false
  }

  mutating func resetSilence() {
    silentFrames = 0
    consecutiveOnsetFrames = 0
  }

  /// Advances the tracker by completed 32 ms frames. Returns `true` once when post-speech
  /// silence reaches `delay`.
  mutating func ingest(_ frames: [VoiceMeter.FrameReading]) -> Bool {
    guard let delay, delay > 0, !triggered else { return false }

    for frame in frames {
      if !isArmed {
        let isOnset: Bool
        if let floorDB = stableFloorDB {
          let thresholdDB = max(Self.rawFloorDB, floorDB + Self.onsetLiftDB)
          isOnset =
            frame.isHeard
            && frame.loudnessDB >= thresholdDB
            && frame.level >= Self.onsetLevelThreshold
        } else {
          // No room frame observed yet (speech began immediately at t = 0): require loud speech
          // above steady-room levels so quiet/moderate room noise seeds `floorWindow` instead.
          isOnset =
            frame.isHeard
            && frame.loudnessDB >= Self.warmupLoudSpeechFloorDB
            && frame.level >= Self.onsetLevelThreshold
        }

        if isOnset {
          consecutiveOnsetFrames += 1
          if consecutiveOnsetFrames >= Self.onsetRequiredFrames {
            isArmed = true
            silentFrames = 0
          }
        } else {
          consecutiveOnsetFrames = 0
          recordFloorFrame(frame)
        }
      } else {
        let floorDB = stableFloorDB ?? Self.fallbackRoomDB
        let sustainThresholdDB = max(Self.rawFloorDB, floorDB + Self.sustainLiftDB)
        let isActiveSpeech = frame.isHeard && frame.loudnessDB >= sustainThresholdDB

        if isActiveSpeech {
          silentFrames = 0
        } else {
          recordFloorFrame(frame)
          silentFrames += 1
          if silentDuration + 1e-9 >= delay {
            triggered = true
            return true
          }
        }
      }
    }

    return false
  }

  private mutating func recordFloorFrame(_ frame: VoiceMeter.FrameReading) {
    guard frame.isHeard, frame.loudnessDB.isFinite else { return }
    if floorWindow.count >= Self.floorWindowSize {
      floorWindow.removeFirst()
    }
    floorWindow.append(frame.loudnessDB)
  }
}
