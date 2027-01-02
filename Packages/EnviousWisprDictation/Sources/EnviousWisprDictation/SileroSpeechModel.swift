import Accelerate
import CryptoKit
import Foundation
import simd

/// Narrow per-frame speech probability interface for `SilenceStopTracker`.
///
/// One object holds one stream's state: `speechProbability(frame512PCM:)` consumes the next
/// 512-sample (32 ms at 16 kHz) frame and `reset()` starts a new stream. Both are synchronous
/// and called from a single owner (`@MainActor DictationSession`) so calls never interleave.
package protocol SpeechProbabilityScoring: Sendable {
  func speechProbability(frame512PCM samples: UnsafeBufferPointer<Int16>) throws -> Float
  func reset()
}

/// Pure Swift + Accelerate Silero VAD v6.0 speech detector, one stream per instance.
///
/// Computes in 16-bit (`Float16`) matching the Core ML v6.0 graph's rounding order, with zero
/// Core ML, ONNX, or MNN dependency. Weights are verified by exact byte length (`1_236_484`
/// bytes) and SHA-256 digest before loading.
package final class SileroSpeechModel: SpeechProbabilityScoring, @unchecked Sendable {
  package enum Failure: Error, Equatable, Sendable {
    case weightsSize(Int)
    case sha256Mismatch(expected: String, actual: String)
    case chunkSize(Int)
    case frameSize(Int)
    case notFinite
  }

  package static let frameSamples = 512
  package static let chunkSamples = 4_096
  package static let expectedByteCount = 1_236_484
  package static let pinnedSHA256 =
    "9b085cb6515bee81c9637d6e38fbbcf09ecec196ad57eadb47b621b362f62adc"

  private static let context = 64
  private static let bins = 129
  private static let state = 128
  /// The convolution layers: channels in, channels out, step.
  private static let layers = [(bins, 128, 1), (128, 64, 2), (64, 64, 2), (64, state, 1)]
  /// The Core ML graph cut every layer's output at this value.
  private static let ceiling: Float16 = 10_000
  /// Far above real audio; keeps overloaded input finite in 16-bit arithmetic.
  private static let loudest: Float = 64

  private let basis: RunningSum
  private let kernels: [(sum: RunningSum, bias: [Float16])]
  /// Rows in the order input gate, forget gate, new value, output gate.
  private let inputWeight: [Float]
  private let stateWeight: [Float]
  private let gateBias: [Float]
  private let headWeight: [Float16]
  private let headBias: Float16

  private var past = [Float16](repeating: 0, count: context)
  private var hidden = [Float](repeating: 0, count: state)
  private var cell = [Float](repeating: 0, count: state)

  private static let tensorSizes: [Int] = {
    var sizes = [2 * bins * 256]
    for (input, output, _) in layers {
      sizes += [output * input * 3, output]
    }
    let gates = 4 * state
    sizes += [gates * state, gates * state, gates, state, 1]
    return sizes
  }()

  private static let totalFloatCount = tensorSizes.reduce(0, +)

  /// Loads `modelURL` after checking exact byte count and SHA-256 digest.
  package convenience init(modelURL: URL, expectedSHA256: String = SileroSpeechModel.pinnedSHA256)
    throws
  {
    let data = try Data(contentsOf: modelURL)
    try self.init(weightsData: data, expectedSHA256: expectedSHA256)
  }

  /// Loads raw Float32 weights from `weightsData`, optionally verifying `expectedSHA256`.
  package init(weightsData data: Data, expectedSHA256: String? = nil) throws {
    let expectedBytes = Self.totalFloatCount * MemoryLayout<Float>.stride
    guard data.count == expectedBytes else {
      throw Failure.weightsSize(data.count)
    }
    if let expectedSHA256 {
      let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
      let normalizedExpected = expectedSHA256.lowercased()
      guard actual == normalizedExpected else {
        throw Failure.sha256Mismatch(expected: normalizedExpected, actual: actual)
      }
    }

    var values = [Float](repeating: 0, count: Self.totalFloatCount)
    _ = values.withUnsafeMutableBytes { data.copyBytes(to: $0) }
    var parts: [[Float]] = []
    parts.reserveCapacity(Self.tensorSizes.count)
    var start = 0
    for size in Self.tensorSizes {
      parts.append(Array(values[start..<start + size]))
      start += size
    }

    basis = RunningSum(rows: 2 * Self.bins, weights: parts[0])
    kernels = Self.layers.enumerated().map { index, layer in
      (
        RunningSum(rows: layer.1, weights: parts[1 + 2 * index]),
        parts[2 + 2 * index].map { Float16($0) }
      )
    }
    inputWeight = parts[9]
    stateWeight = parts[10]
    gateBias = parts[11]
    headWeight = parts[12].map { Float16($0) }
    headBias = Float16(parts[13][0])
  }

  /// Probability that at least one of the 4,096-sample (8 x 32 ms) chunk's frames holds speech.
  package func probability(_ samples: [Float]) throws -> Float {
    guard samples.count == Self.chunkSamples else { throw Failure.chunkSize(samples.count) }
    // One non-finite sample would poison the recurrent state for the rest of the take.
    guard samples.allSatisfy(\.isFinite) else { throw Failure.notFinite }
    let audio = samples.map { Float16(max(-Self.loudest, min(Self.loudest, $0))) }
    var silent: Float16 = 1
    for start in stride(from: 0, to: audio.count, by: Self.frameSamples) {
      let prob = scoreFrame(audio[start..<start + Self.frameSamples])
      guard prob.isFinite else {
        reset()
        throw Failure.notFinite
      }
      silent *= 1 - prob
    }
    let combined = Float(1 - silent)
    guard combined.isFinite else {
      reset()
      throw Failure.notFinite
    }
    return combined
  }

  /// Speech probability for a single 512-sample (32 ms at 16 kHz) `Float` frame.
  package func speechProbability(frame512Samples samples: [Float]) throws -> Float {
    guard samples.count == Self.frameSamples else { throw Failure.frameSize(samples.count) }
    guard samples.allSatisfy(\.isFinite) else { throw Failure.notFinite }
    let audio = samples.map { Float16(max(-Self.loudest, min(Self.loudest, $0))) }
    let prob = scoreFrame(audio[...])
    guard prob.isFinite else {
      reset()
      throw Failure.notFinite
    }
    return Float(prob)
  }

  /// Speech probability for a single 512-sample (1,024-byte) little-endian Int16 PCM frame.
  package func speechProbability(frame512PCM data: Data) throws -> Float {
    let expectedBytes = Self.frameSamples * MemoryLayout<Int16>.size
    guard data.count == expectedBytes else {
      throw Failure.frameSize(data.count / MemoryLayout<Int16>.size)
    }
    var samples = [Int16](repeating: 0, count: Self.frameSamples)
    data.withUnsafeBytes { bytes in
      for index in 0..<Self.frameSamples {
        samples[index] = Int16(
          littleEndian: bytes.loadUnaligned(fromByteOffset: index * 2, as: Int16.self))
      }
    }
    return try samples.withUnsafeBufferPointer { try speechProbability(frame512PCM: $0) }
  }

  /// Speech probability for a single 512-sample Int16 PCM buffer.
  package func speechProbability(frame512PCM samples: UnsafeBufferPointer<Int16>) throws -> Float {
    guard samples.count == Self.frameSamples else { throw Failure.frameSize(samples.count) }
    var float16Samples = [Float16](repeating: 0, count: Self.frameSamples)
    for index in 0..<Self.frameSamples {
      float16Samples[index] = Float16(Float(samples[index]) / 32_768)
    }
    let prob = scoreFrame(float16Samples[...])
    guard prob.isFinite else {
      reset()
      throw Failure.notFinite
    }
    return Float(prob)
  }

  /// Resets recurrent LSTM state and frame lookback context to zero.
  package func reset() {
    past = [Float16](repeating: 0, count: Self.context)
    hidden = [Float](repeating: 0, count: Self.state)
    cell = hidden
  }

  /// Speech score of one 512-sample `Float16` frame.
  package func scoreFrame(_ samples: ArraySlice<Float16>) -> Float16 {
    var audio = past + samples
    past = Array(samples.suffix(Self.context))
    // Mirror the end without repeating the last sample.
    audio += audio[(audio.count - 1 - Self.context)..<(audio.count - 1)].reversed()

    var columns = magnitude(audio)
    for (index, layer) in Self.layers.enumerated() {
      columns = convolve(columns, step: layer.2, kernel: kernels[index])
    }
    return remember(columns[0].map { Float($0) })
  }

  /// Spectrum of four windows of 256 samples, 128 apart: 4 columns of `bins` values.
  private func magnitude(_ audio: [Float16]) -> [[Float16]] {
    let floor: Float16 = 0x1p-24
    return (0..<4).map { step in
      let parts = basis.apply(Array(audio[(step * 128)..<(step * 128 + 256)]))
      return (0..<Self.bins).map { bin in
        // Two roundings, matching Core ML non-FMA power sum.
        let real = parts[bin] * parts[bin]
        let imaginary = parts[Self.bins + bin] * parts[Self.bins + bin]
        let power: Float16 = real + imaginary
        return min(power + floor, .greatestFiniteMagnitude).squareRoot()
      }
    }
  }

  /// Width-3 convolution with one zero on each side, then clamped to `0...ceiling`.
  private func convolve(
    _ input: [[Float16]], step: Int, kernel: (sum: RunningSum, bias: [Float16])
  ) -> [[Float16]] {
    let channels = input[0].count
    return stride(from: 0, to: input.count, by: step).map { column in
      var patch = [Float16](repeating: 0, count: channels * 3)
      for tap in 0..<3 where input.indices.contains(column + tap - 1) {
        let source = input[column + tap - 1]
        for channel in 0..<channels { patch[channel * 3 + tap] = source[channel] }
      }
      return zip(kernel.sum.apply(patch), kernel.bias).map {
        max(0, min(Self.ceiling, $0 + $1))
      }
    }
  }

  /// One LSTM step in 32-bit numbers with a 16-bit state, then the output head.
  private func remember(_ features: [Float]) -> Float16 {
    let size = Self.state
    let fromInput = Self.product(inputWeight, features)
    let fromState = Self.product(stateWeight, hidden)
    var logit: Float16 = 0
    for index in 0..<size {
      func gate(_ row: Int) -> Float {
        let at = row * size + index
        return fromInput[at] + fromState[at] + gateBias[at]
      }
      let next = Self.sigmoid(gate(1)) * cell[index] + Self.sigmoid(gate(0)) * tanh(gate(2))
      let shown = Float16(Self.sigmoid(gate(3)) * tanh(next))
      cell[index] = Float(Float16(next))
      hidden[index] = Float(shown)
      logit.addProduct(headWeight[index], max(0, shown))
    }
    return Float16(Self.sigmoid(Float(logit + headBias)))
  }

  private static func sigmoid(_ value: Float) -> Float { 1 / (1 + exp(-value)) }

  private static func product(_ weights: [Float], _ vector: [Float]) -> [Float] {
    var result = [Float](repeating: 0, count: 4 * state)
    vDSP_mmul(weights, 1, vector, 1, &result, 1, vDSP_Length(4 * state), 1, vDSP_Length(state))
    return result
  }

  /// Weights times a vector in 16-bit numbers: one running sum per row, rounded after each term.
  private struct RunningSum {
    private let rows: Int
    private let lanes: Int
    private let terms: [SIMD8<Float16>]

    init(rows: Int, weights: [Float]) {
      self.rows = rows
      lanes = (rows + 7) / 8
      let count = weights.count / rows
      var terms = [SIMD8<Float16>](repeating: .zero, count: lanes * count)
      for row in 0..<rows {
        for term in 0..<count {
          terms[term * lanes + row / 8][row % 8] = Float16(weights[row * count + term])
        }
      }
      self.terms = terms
    }

    func apply(_ vector: [Float16]) -> [Float16] {
      var sums = [SIMD8<Float16>](repeating: .zero, count: lanes)
      sums.withUnsafeMutableBufferPointer { sums in
        terms.withUnsafeBufferPointer { terms in
          guard let sum = sums.baseAddress, var weight = terms.baseAddress else { return }
          for value in vector {
            if value != 0 {
              let scale = simd_half8(repeating: value)
              var lane = 0
              while lane < lanes {
                sum[lane] = simd_muladd(weight[lane], scale, sum[lane])
                lane += 1
              }
            }
            weight += lanes
          }
        }
      }
      return (0..<rows).map { sums[$0 / 8][$0 % 8] }
    }
  }
}
