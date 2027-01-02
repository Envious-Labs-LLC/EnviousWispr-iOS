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

  static let vadFrameSamples = 512
  static let vadEMAAlpha: Float = 0.4
  static let vadHybridOnsetEMA: Float = 0.45
  static let vadHybridOnsetCount = 4
  static let vadHybridOnsetWindow = 8
  static let vadHighConfidenceOnsetProb: Float = 0.70
  static let vadHighConfidenceOnsetFrames = 2
  static let vadSustainEMA: Float = 0.30
  static let vadSustainRawProb: Float = 0.55

  private(set) var delay: TimeInterval?
  private(set) var isArmed = false
  private(set) var consecutiveOnsetFrames = 0
  private(set) var stableFloorDB: Float?
  private var armedWithNeural = false
  private var silentFrames = 0
  private var totalFrames = 0
  private var armedFrameCount: Int?
  private var window: [Float] = []
  private var onsetPeakDB: Float?
  private var peakLoudnessSinceArmDB: Float?
  private var vadEMA: Float = 0
  private var highConfidenceOnsetFrames = 0
  private var hybridOnsetMatches: [Bool] = []
  private var pcmSampleBuffer: [Int16] = []
  private var trailingOddByte: UInt8?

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
    pcmSampleBuffer.removeAll(keepingCapacity: true)
    trailingOddByte = nil
  }

  mutating func resetSilence() {
    silentFrames = 0
    resetNeuralTracking()
    pcmSampleBuffer.removeAll(keepingCapacity: true)
    trailingOddByte = nil
    if !isArmed {
      consecutiveOnsetFrames = 0
      onsetPeakDB = nil
    }
  }

  private mutating func resetNeuralTracking() {
    vadEMA = 0
    highConfidenceOnsetFrames = 0
    hybridOnsetMatches.removeAll(keepingCapacity: true)
  }

  private mutating func disarm() {
    isArmed = false
    armedWithNeural = false
    consecutiveOnsetFrames = 0
    silentFrames = 0
    armedFrameCount = nil
    onsetPeakDB = nil
    peakLoudnessSinceArmDB = nil
    resetNeuralTracking()
  }

  /// Advances the tracker by completed 32 ms frames (RMS-only mode) and returns `true` when
  /// post-speech silence reaches `delay`.
  mutating func ingest(_ frames: [VoiceMeter.FrameReading]) -> Bool {
    ingestCore(frames, pcm: Data(), scorer: nil)
  }

  /// Advances the tracker by completed 32 ms frames, pairing them 1:1 with 512-sample PCM frames
  /// scored by `vad`, and falling back cleanly to RMS when `vad` is `nil`, PCM is unavailable,
  /// or `vad` throws.
  mutating func ingest(
    _ frames: [VoiceMeter.FrameReading],
    pcm: Data,
    vad: (any SpeechProbabilityScoring)?
  ) -> Bool {
    guard let vad else {
      return ingestCore(frames, pcm: Data(), scorer: nil)
    }
    return ingestCore(frames, pcm: pcm) { samples in
      try vad.speechProbability(frame512PCM: samples)
    }
  }

  /// Advances the tracker using a per-512-sample-frame scoring closure, falling back to RMS when
  /// `scoreFrame` is `nil`, PCM is unavailable, or `scoreFrame` throws.
  mutating func ingest(
    _ frames: [VoiceMeter.FrameReading],
    pcm: Data,
    scoreFrame: ((UnsafeBufferPointer<Int16>) throws -> Float)?
  ) -> Bool {
    ingestCore(frames, pcm: pcm, scorer: scoreFrame)
  }

  private mutating func ingestCore(
    _ frames: [VoiceMeter.FrameReading],
    pcm: Data,
    scorer: ((UnsafeBufferPointer<Int16>) throws -> Float)?
  ) -> Bool {
    guard let delay, delay > 0 else { return false }

    let pcmFrames = scorer != nil ? extractCompletedPCMFrames(from: pcm) : []

    for (index, frame) in frames.enumerated() {
      updateNoiseFloor(with: frame)

      let energySpeech = frame.isHeard && frame.loudnessDB >= speechThresholdDB
      var rawProb: Float?
      if let scorer, index < pcmFrames.count {
        do {
          let prob = try pcmFrames[index].withUnsafeBufferPointer { try scorer($0) }
          if prob.isFinite {
            rawProb = max(0, min(1, prob))
          } else {
            resetNeuralTracking()
          }
        } catch {
          resetNeuralTracking()
        }
      }

      if let rawProb {
        vadEMA = Self.vadEMAAlpha * rawProb + (1 - Self.vadEMAAlpha) * vadEMA
        if !isArmed {
          consecutiveOnsetFrames = 0
          onsetPeakDB = nil

          let hybridMatch = energySpeech && vadEMA >= Self.vadHybridOnsetEMA
          if hybridOnsetMatches.count >= Self.vadHybridOnsetWindow {
            hybridOnsetMatches.removeFirst()
          }
          hybridOnsetMatches.append(hybridMatch)
          let hybridCount = hybridOnsetMatches.reduce(0) { $0 + ($1 ? 1 : 0) }

          if rawProb >= Self.vadHighConfidenceOnsetProb {
            highConfidenceOnsetFrames += 1
          } else {
            highConfidenceOnsetFrames = 0
          }

          if hybridCount >= Self.vadHybridOnsetCount
            || highConfidenceOnsetFrames >= Self.vadHighConfidenceOnsetFrames
          {
            isArmed = true
            armedWithNeural = true
            silentFrames = 0
            armedFrameCount = totalFrames
            peakLoudnessSinceArmDB = max(onsetPeakDB ?? frame.loudnessDB, frame.loudnessDB)
          }
        } else {
          let isSpeech =
            (energySpeech && vadEMA >= Self.vadSustainEMA) || rawProb >= Self.vadSustainRawProb
          if isSpeech {
            silentFrames = 0
          } else {
            silentFrames += 1
            if silentDuration + 1e-9 >= delay {
              return true
            }
          }
        }
      } else {
        if !isArmed {
          if energySpeech {
            consecutiveOnsetFrames += 1
            onsetPeakDB = max(onsetPeakDB ?? frame.loudnessDB, frame.loudnessDB)
            if consecutiveOnsetFrames >= Self.onsetRequiredFrames {
              isArmed = true
              armedWithNeural = false
              silentFrames = 0
              armedFrameCount = totalFrames
              peakLoudnessSinceArmDB = onsetPeakDB
            }
          } else {
            consecutiveOnsetFrames = 0
            onsetPeakDB = nil
          }
        } else if energySpeech {
          silentFrames = 0
        } else {
          silentFrames += 1
          if silentDuration + 1e-9 >= delay {
            return true
          }
        }
      }
    }

    return false
  }

  private mutating func extractCompletedPCMFrames(from pcm: Data) -> [[Int16]] {
    guard !pcm.isEmpty else { return [] }
    var completed: [[Int16]] = []
    var startOffset = 0
    if let odd = trailingOddByte {
      trailingOddByte = nil
      let value = Int16(bitPattern: UInt16(odd) | (UInt16(pcm[pcm.startIndex]) << 8))
      pcmSampleBuffer.append(value)
      if pcmSampleBuffer.count == Self.vadFrameSamples {
        completed.append(pcmSampleBuffer)
        pcmSampleBuffer.removeAll(keepingCapacity: true)
      }
      startOffset = 1
    }
    let remaining = pcm.count - startOffset
    let evenEnd = startOffset + (remaining & ~1)
    if evenEnd > startOffset {
      pcm.withUnsafeBytes { bytes in
        for offset in stride(from: startOffset, to: evenEnd, by: 2) {
          let value = Int16(
            littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self))
          pcmSampleBuffer.append(value)
          if pcmSampleBuffer.count == Self.vadFrameSamples {
            completed.append(pcmSampleBuffer)
            pcmSampleBuffer.removeAll(keepingCapacity: true)
          }
        }
      }
    }
    if remaining & 1 == 1 {
      trailingOddByte = pcm.last
    }
    return completed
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
        !armedWithNeural,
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
