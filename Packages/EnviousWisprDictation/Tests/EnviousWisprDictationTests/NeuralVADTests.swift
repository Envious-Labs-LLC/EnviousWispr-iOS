import CryptoKit
import Foundation
import Testing

@testable import EnviousWisprDictation

@Suite("SileroSpeechModel")
struct NeuralVADTests {
  private static func makeSyntheticWeights(seed: UInt64 = 1, scale: Float = 0.02) -> Data {
    var state = seed
    func nextFloat() -> Float {
      state &+= 0x9E37_79B9_7F4A_7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
      z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
      let unit = Float((z ^ (z >> 31)) >> 40) / Float(1 << 24)
      return (unit * 2 - 1) * scale
    }

    let floatCount = SileroSpeechModel.expectedByteCount / MemoryLayout<Float>.stride
    var floats = [Float](repeating: 0, count: floatCount)
    for index in 0..<floatCount {
      floats[index] = nextFloat()
    }
    floats[floatCount - 1] = -0.25
    return floats.withUnsafeBufferPointer { Data(buffer: $0) }
  }

  private static func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  private static func syntheticFloatChunk(
    count: Int = SileroSpeechModel.chunkSamples,
    amplitude: Float = 0.25
  ) -> [Float] {
    (0..<count).map { index in
      let phase = 2 * Float.pi * 240 * Float(index) / Float(SpeechAudio.sampleRate)
      return sin(phase) * amplitude
    }
  }

  @Test("rejects weight files of wrong byte size")
  func rejectsWrongWeightSize() throws {
    let shortData = Data(count: 400)
    #expect(throws: SileroSpeechModel.Failure.weightsSize(400)) {
      _ = try SileroSpeechModel(weightsData: shortData)
    }

    let overData = Data(count: SileroSpeechModel.expectedByteCount + 4)
    #expect(throws: SileroSpeechModel.Failure.weightsSize(SileroSpeechModel.expectedByteCount + 4))
    {
      _ = try SileroSpeechModel(weightsData: overData)
    }

    let url = FileManager.default.temporaryDirectory
      .appending(path: "silero-short-\(UUID().uuidString).bin")
    try shortData.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(throws: SileroSpeechModel.Failure.weightsSize(400)) {
      _ = try SileroSpeechModel(modelURL: url)
    }
  }

  @Test("rejects tampered SHA-256 weights and accepts matching digest")
  func rejectsTamperedSHA256() throws {
    var data = Self.makeSyntheticWeights(seed: 7)
    let validHash = Self.sha256Hex(data)
    let wrongHash = String(repeating: "0", count: 64)

    let url = FileManager.default.temporaryDirectory
      .appending(path: "silero-synth-\(UUID().uuidString).bin")
    try data.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }

    // Default pinned SHA-256 rejects synthetic weights.
    #expect(
      throws: SileroSpeechModel.Failure.sha256Mismatch(
        expected: SileroSpeechModel.pinnedSHA256,
        actual: validHash
      )
    ) {
      _ = try SileroSpeechModel(modelURL: url)
    }

    #expect(
      throws: SileroSpeechModel.Failure.sha256Mismatch(expected: wrongHash, actual: validHash)
    ) {
      _ = try SileroSpeechModel(modelURL: url, expectedSHA256: wrongHash)
    }

    // Matching digest (case-insensitive) loads cleanly.
    let loaded = try SileroSpeechModel(modelURL: url, expectedSHA256: validHash.uppercased())
    let chunk = Self.syntheticFloatChunk()
    let prob = try loaded.probability(chunk)
    #expect(prob.isFinite && prob >= 0 && prob <= 1)

    // Flipping a single byte invalidates the previously valid digest.
    data[128] ^= 0x01
    let tamperedHash = Self.sha256Hex(data)
    #expect(
      throws: SileroSpeechModel.Failure.sha256Mismatch(expected: validHash, actual: tamperedHash)
    ) {
      _ = try SileroSpeechModel(weightsData: data, expectedSHA256: validHash)
    }
  }

  @Test("frame-by-frame scoreFrame and speechProbability match chunk probability")
  func frameAndChunkEquivalence() throws {
    let data = Self.makeSyntheticWeights(seed: 19)
    let model = try SileroSpeechModel(weightsData: data)
    let chunk = Self.syntheticFloatChunk()

    let chunkProb = try model.probability(chunk)
    #expect(chunkProb.isFinite && chunkProb > 0 && chunkProb < 1)

    model.reset()
    var silent: Float16 = 1
    for start in stride(from: 0, to: chunk.count, by: SileroSpeechModel.frameSamples) {
      let frame = Array(chunk[start..<start + SileroSpeechModel.frameSamples])
      let frameProb = try model.speechProbability(frame512Samples: frame)
      #expect(frameProb.isFinite && frameProb >= 0 && frameProb <= 1)
      silent *= 1 - Float16(frameProb)
    }
    let combinedFromFrames = Float(1 - silent)
    #expect(abs(combinedFromFrames - chunkProb) <= 1e-3)

    // Verify Int16 PCM Data and UnsafeBufferPointer entrypoints match Float frame scoring.
    model.reset()
    let firstFramePCM = (0..<SileroSpeechModel.frameSamples).map { index -> Int16 in
      let scaled = chunk[index] * 32_768
      return Int16(max(-32_767, min(32_767, Int(scaled.rounded()))))
    }
    var pcmData = Data(capacity: firstFramePCM.count * 2)
    for sample in firstFramePCM {
      var le = sample.littleEndian
      withUnsafeBytes(of: &le) { pcmData.append(contentsOf: $0) }
    }
    let pcmDataProb = try model.speechProbability(frame512PCM: pcmData)

    model.reset()
    let bufferProb = try firstFramePCM.withUnsafeBufferPointer {
      try model.speechProbability(frame512PCM: $0)
    }
    #expect(pcmDataProb == bufferProb)

    model.reset()
    let quantizedFloats = firstFramePCM.map { Float($0) / 32_768 }
    let floatFrameProb = try model.speechProbability(frame512Samples: quantizedFloats)
    #expect(abs(pcmDataProb - floatFrameProb) <= 1e-4)

    model.reset()
    let float16Slice = quantizedFloats.map { Float16($0) }[...]
    let rawScore = model.scoreFrame(float16Slice)
    #expect(Float(rawScore) == floatFrameProb)
  }

  @Test("rejects invalid chunk and frame sizes")
  func rejectsInvalidSizes() throws {
    let model = try SileroSpeechModel(weightsData: Self.makeSyntheticWeights(seed: 23))

    #expect(throws: SileroSpeechModel.Failure.chunkSize(512)) {
      _ = try model.probability([Float](repeating: 0, count: 512))
    }
    #expect(throws: SileroSpeechModel.Failure.frameSize(256)) {
      _ = try model.speechProbability(frame512Samples: [Float](repeating: 0, count: 256))
    }
    #expect(throws: SileroSpeechModel.Failure.frameSize(256)) {
      _ = try model.speechProbability(frame512PCM: Data(count: 512))
    }
  }

  @Test("rejects non-finite inputs without poisoning subsequent inference")
  func rejectsNonFiniteCleanly() throws {
    let data = Self.makeSyntheticWeights(seed: 31)
    let model = try SileroSpeechModel(weightsData: data)
    let reference = try SileroSpeechModel(weightsData: data)
    let validChunk = Self.syntheticFloatChunk()

    let beforeNaN = try model.probability(validChunk)
    let refBefore = try reference.probability(validChunk)
    #expect(beforeNaN == refBefore)

    var nanChunk = validChunk
    nanChunk[100] = .nan
    #expect(throws: SileroSpeechModel.Failure.notFinite) {
      _ = try model.probability(nanChunk)
    }

    var infFrame = Array(validChunk.prefix(SileroSpeechModel.frameSamples))
    infFrame[10] = .infinity
    #expect(throws: SileroSpeechModel.Failure.notFinite) {
      _ = try model.speechProbability(frame512Samples: infFrame)
    }

    let afterNaN = try model.probability(validChunk)
    let refAfter = try reference.probability(validChunk)
    #expect(afterNaN.isFinite && afterNaN == refAfter)
  }

  @Test("reset restores identical deterministic predictions")
  func resetDeterminism() throws {
    let model = try SileroSpeechModel(weightsData: Self.makeSyntheticWeights(seed: 41))
    let chunks = [
      Self.syntheticFloatChunk(amplitude: 0.2),
      Self.syntheticFloatChunk(amplitude: 0.5),
      Self.syntheticFloatChunk(amplitude: 0.1),
    ]

    let firstRun = try chunks.map { try model.probability($0) }
    model.reset()
    let secondRun = try chunks.map { try model.probability($0) }
    #expect(firstRun == secondRun)
  }

  @Test("overloaded samples clamp cleanly and stay finite")
  func overloadStaysFinite() throws {
    let model = try SileroSpeechModel(weightsData: Self.makeSyntheticWeights(seed: 53))
    let overloaded = (0..<SileroSpeechModel.chunkSamples).map {
      $0 % 16 < 8 ? Float(10_000) : Float(-10_000)
    }
    let prob = try model.probability(overloaded)
    #expect(prob.isFinite && prob >= 0 && prob <= 1)

    let after = try model.probability(Self.syntheticFloatChunk())
    #expect(after.isFinite && after >= 0 && after <= 1)
  }
}
