import Foundation

/// Tracks speech onset and post-speech silence using exact 32 ms `VoiceMeter` frames.
///
/// Uses a P15 + stationarity-gated noise floor across a 1.6 s sliding window so startup ramps,
/// brief quiet dips (50-100 ms), and rising steady background noise never falsely arm or abort a
/// recording with `.nothingHeard`, while modulated speech never drags the floor upward.
struct SilenceStopTracker: Sendable {
  static let rawFloorDB: Float = -45
  static let speechLiftDB: Float = 5.5
  static let stationaritySpreadDB: Float = 4.5
  static let maxStationaryFloorDB: Float = -25.5
  static let weakSpinUpCeilingDB: Float = -35
  static let warmupLoudSpeechFloorDB: Float = -24
  static let windowSize = 50
  static let minPullDownFrames = 30
  static let onsetRequiredFrames = 8

  private(set) var delay: TimeInterval?
  private(set) var isArmed = false
  private(set) var consecutiveOnsetFrames = 0
  private(set) var stableFloorDB: Float?
  private var silentFrames = 0
  private var totalFrames = 0
  private var armedFrameCount: Int?
  private var window: [Float] = []
  private var onsetPeakDB: Float?
  private var peakLoudnessSinceArmDB: Float?
  private var triggered = false

  var silentDuration: TimeInterval {
    TimeInterval(silentFrames) * VoiceMeter.frameDuration
  }

  private var speechThresholdDB: Float {
    guard let stableFloorDB else { return Self.warmupLoudSpeechFloorDB }
    return max(Self.rawFloorDB, stableFloorDB + Self.speechLiftDB)
  }

  mutating func reset(delay: TimeInterval?) {
    if let delay, delay > 0 {
      self.delay = delay
    } else {
      self.delay = nil
    }
    disarm()
    stableFloorDB = nil
    totalFrames = 0
    window = []
    triggered = false
  }

  mutating func resetSilence() {
    silentFrames = 0
    if !isArmed {
      consecutiveOnsetFrames = 0
      onsetPeakDB = nil
    }
  }

  private mutating func disarm() {
    isArmed = false
    consecutiveOnsetFrames = 0
    silentFrames = 0
    armedFrameCount = nil
    onsetPeakDB = nil
    peakLoudnessSinceArmDB = nil
  }

  /// Advances the tracker by completed 32 ms frames. Returns `true` once when post-speech
  /// silence reaches `delay`.
  mutating func ingest(_ frames: [VoiceMeter.FrameReading]) -> Bool {
    guard let delay, delay > 0, !triggered else { return false }

    for frame in frames {
      updateNoiseFloor(with: frame)

      let isSpeech = frame.isHeard && frame.loudnessDB >= speechThresholdDB
      if !isArmed {
        if isSpeech {
          consecutiveOnsetFrames += 1
          onsetPeakDB = max(onsetPeakDB ?? frame.loudnessDB, frame.loudnessDB)
          if consecutiveOnsetFrames >= Self.onsetRequiredFrames {
            isArmed = true
            silentFrames = 0
            armedFrameCount = totalFrames
            peakLoudnessSinceArmDB = onsetPeakDB
          }
        } else {
          consecutiveOnsetFrames = 0
          onsetPeakDB = nil
        }
      } else if isSpeech {
        silentFrames = 0
      } else {
        silentFrames += 1
        if silentDuration + 1e-9 >= delay {
          triggered = true
          return true
        }
      }
    }

    return false
  }

  private mutating func updateNoiseFloor(with frame: VoiceMeter.FrameReading) {
    guard frame.isHeard, frame.loudnessDB.isFinite else { return }

    totalFrames += 1
    if window.count >= Self.windowSize {
      window.removeFirst()
    }
    window.append(frame.loudnessDB)

    if isArmed {
      peakLoudnessSinceArmDB = max(peakLoudnessSinceArmDB ?? frame.loudnessDB, frame.loudnessDB)
    }

    guard window.count >= Self.onsetRequiredFrames else { return }

    let sorted = window.sorted()
    let windowMin = sorted[0]
    let p15 = sorted[sorted.count / 6]
    let windowMax = sorted[sorted.count - 1]

    guard let currentFloor = stableFloorDB else {
      let median = sorted[sorted.count / 2]
      if median <= Self.maxStationaryFloorDB {
        stableFloorDB = median
      }
      return
    }

    if window.count >= Self.minPullDownFrames, p15 < currentFloor {
      stableFloorDB = p15
    } else if window.count >= Self.windowSize,
      windowMax - windowMin < Self.stationaritySpreadDB,
      p15 > currentFloor,
      p15 <= Self.maxStationaryFloorDB
    {
      stableFloorDB = p15
      if isArmed,
        let armedAt = armedFrameCount,
        let onsetPeak = onsetPeakDB,
        let peakSinceArm = peakLoudnessSinceArmDB,
        peakSinceArm < p15 + Self.speechLiftDB,
        armedAt > totalFrames - Self.windowSize || onsetPeak < Self.weakSpinUpCeilingDB
      {
        disarm()
      }
    }
  }
}
