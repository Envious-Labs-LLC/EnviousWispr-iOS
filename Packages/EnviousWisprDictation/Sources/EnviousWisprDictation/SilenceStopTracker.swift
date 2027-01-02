import Foundation

/// Tracks speech onset and post-speech silence using exact 32 ms `VoiceMeter` frames.
///
/// Silence timing arms only after sustained speech (>= 256 ms / 8 consecutive 32 ms frames) passes
/// both the normalized `VoiceMeter` threshold and the raw PCM RMS floor, so startup transients,
/// desk taps, and steady room noise never falsely terminate a recording with `.nothingHeard`.
struct SilenceStopTracker: Sendable {
  static let onsetLevelThreshold: Float = 0.15
  static let sustainLevelThreshold: Float = 0.10
  static let rawFloorDB: Float = -45
  static let sustainAdaptiveMarginDB: Float = 8
  static let warmupLoudSpeechFloorDB: Float = -28
  static let onsetRequiredFrames = 8

  private(set) var delay: TimeInterval?
  private(set) var isArmed = false
  private(set) var consecutiveOnsetFrames = 0
  private var silentFrames = 0
  private var framesSeen = 0
  private var observedMinLoudnessDB: Float = .infinity
  private var triggered = false

  var silentDuration: TimeInterval {
    TimeInterval(silentFrames) * VoiceMeter.frameDuration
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
    framesSeen = 0
    observedMinLoudnessDB = .infinity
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
      framesSeen += 1
      if frame.isHeard, frame.loudnessDB.isFinite {
        observedMinLoudnessDB = min(observedMinLoudnessDB, frame.loudnessDB)
      }

      if !isArmed {
        let isWarmup = framesSeen <= VoiceMeter.roomWindow
        let passesWarmupGuard =
          !isWarmup || !observedMinLoudnessDB.isFinite
          || frame.loudnessDB >= observedMinLoudnessDB + Self.sustainAdaptiveMarginDB
          || frame.loudnessDB >= Self.warmupLoudSpeechFloorDB
        let isOnset =
          frame.isHeard
          && frame.level >= Self.onsetLevelThreshold
          && frame.loudnessDB >= Self.rawFloorDB
          && passesWarmupGuard

        if isOnset {
          consecutiveOnsetFrames += 1
          if consecutiveOnsetFrames >= Self.onsetRequiredFrames {
            isArmed = true
            silentFrames = 0
          }
        } else {
          consecutiveOnsetFrames = 0
        }
      } else {
        let isActiveSpeech =
          frame.isHeard
          && frame.loudnessDB >= Self.rawFloorDB
          && (frame.level >= Self.sustainLevelThreshold
            || frame.loudnessDB >= frame.roomDB + Self.sustainAdaptiveMarginDB)

        if isActiveSpeech {
          silentFrames = 0
        } else {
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
}
