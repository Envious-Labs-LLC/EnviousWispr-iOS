import AVFAudio
import Foundation
import Testing

@testable import EnviousWisprDictation

struct SpeechAudioTests {
  @Test func bytesSurviveARoundTrip() throws {
    let samples: [Int16] = [0, 1, -1, .max, .min, 1_234]
    let pcm = samples.withUnsafeBytes { Data($0) }
    let format = try #require(SpeechAudio.format(sampleRate: SpeechAudio.sampleRate))
    let buffer = try #require(SpeechAudio.buffer(from: pcm, format: format))
    #expect(SpeechAudio.data(from: buffer) == pcm)
  }

  @Test func anOddTrailingByteIsIgnored() throws {
    let format = try #require(SpeechAudio.format(sampleRate: SpeechAudio.sampleRate))
    let buffer = try #require(SpeechAudio.buffer(from: Data([1, 0, 7]), format: format))
    #expect(buffer.frameLength == 1)
  }

  @Test func piecewiseConversionKeepsTheWholeRecording() throws {
    let input = try #require(SpeechAudio.format(sampleRate: 48_000))
    let output = try #require(SpeechAudio.format(sampleRate: SpeechAudio.sampleRate))
    let converter = try #require(PCMConverter(from: input, to: output))
    var converted = 0
    for _ in 0..<50 {
      let piece = try #require(
        SpeechAudio.buffer(from: Data(count: 4_096 * 2), format: input))
      converted += Int(try converter.convert(piece)?.frameLength ?? 0)
    }
    converted += Int(try converter.convert(nil)?.frameLength ?? 0)
    #expect(abs(converted - 50 * 4_096 / 3) <= 64)
  }
}
