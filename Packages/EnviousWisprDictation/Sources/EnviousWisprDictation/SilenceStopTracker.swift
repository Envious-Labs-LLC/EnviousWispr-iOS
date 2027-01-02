import Foundation

/// Tracks speech onset and post-speech silence using exact 32 ms `VoiceMeter` frames.
///
/// Uses a P15 + stationarity-gated noise floor across a 1.6 s sliding window so brief quiet dips
/// (50-100 ms) never tank the floor, modulated speech never drags the floor upward, and sustained
/// rising background noise (such as an AC turning on) still adapts the floor cleanly.
struct SilenceStopTracker: Sendable {
  static let rawFloorDB: Float = -45
  static let speechLiftDB: Float = 5.5
  static let stationaritySpreadDB: Float = 8
  static let maxStationaryFloorDB: Float = -30
  static let warmupLoudSpeechFloorDB: Float = -28
  static let fallbackRoomDB: Float = -50
  static let windowSize = 50
  static let minPullDownFrames = 30
  static let onsetRequiredFrames = 8

  private(set) var delay: TimeInterval?
  private(set) var isArmed = false
  private(set) var consecutiveOnsetFrames = 0
  private(set) var stableFloorDB: Float?
  private var silentFrames = 0
  private var window: [Float] = []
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
    stableFloorDB = nil
    silentFrames = 0
    window = []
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
      updateNoiseFloor(with: frame)

      if !isArmed {
        let isOnset: Bool
        if let floorDB = stableFloorDB {
          let thresholdDB = max(Self.rawFloorDB, floorDB + Self.speechLiftDB)
          isOnset = frame.isHeard && frame.loudnessDB >= thresholdDB
        } else {
          isOnset = frame.isHeard && frame.loudnessDB >= Self.warmupLoudSpeechFloorDB
        }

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
        let floorDB = stableFloorDB ?? Self.fallbackRoomDB
        let thresholdDB = max(Self.rawFloorDB, floorDB + Self.speechLiftDB)
        let isActiveSpeech = frame.isHeard && frame.loudnessDB >= thresholdDB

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

  private mutating func updateNoiseFloor(with frame: VoiceMeter.FrameReading) {
    guard frame.isHeard, frame.loudnessDB.isFinite else { return }

    if window.count >= Self.windowSize {
      window.removeFirst()
    }
    window.append(frame.loudnessDB)

    let sorted = window.sorted()
    let p15 = sorted[sorted.count / 6]
    let windowMax = sorted[sorted.count - 1]

    guard let currentFloor = stableFloorDB else {
      if frame.loudnessDB < Self.warmupLoudSpeechFloorDB {
        stableFloorDB = frame.loudnessDB
      } else if window.count >= Self.windowSize,
        windowMax - p15 < Self.stationaritySpreadDB,
        p15 <= Self.maxStationaryFloorDB
      {
        stableFloorDB = p15
      }
      return
    }

    if window.count >= Self.minPullDownFrames, p15 < currentFloor {
      stableFloorDB = p15
    } else if window.count >= Self.windowSize,
      windowMax - p15 < Self.stationaritySpreadDB,
      p15 > currentFloor,
      p15 <= Self.maxStationaryFloorDB
    {
      stableFloorDB = p15
    }
  }
}
