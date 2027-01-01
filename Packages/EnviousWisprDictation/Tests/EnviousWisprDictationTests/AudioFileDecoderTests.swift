import AVFoundation
import Foundation
import Testing

@testable import EnviousWisprDictation

struct AudioFileDecoderTests {
  private static func temporaryURL(extension ext: String) -> URL {
    FileManager.default.temporaryDirectory
      .appending(path: "ew-decode-test-\(UUID().uuidString).\(ext)")
  }

  private static func writeToneWAV(
    to url: URL,
    sampleRate: Double = 44_100,
    channels: AVAudioChannelCount = 2,
    durationSeconds: Double = 1.0,
    frequency: Double = 440
  ) throws {
    let format = try #require(
      AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: sampleRate,
        channels: channels,
        interleaved: false
      )
    )
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    let frameCount = AVAudioFrameCount((sampleRate * durationSeconds).rounded())
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
    buffer.frameLength = frameCount
    if let channelData = buffer.floatChannelData {
      for frame in 0..<Int(frameCount) {
        let sample = Float(sin(2.0 * Double.pi * frequency * Double(frame) / sampleRate) * 0.4)
        for ch in 0..<Int(channels) {
          channelData[ch][frame] = sample
        }
      }
    }
    try file.write(from: buffer)
  }

  private static func writeM4A(
    to url: URL,
    sampleRate: Double = 44_100,
    channels: AVAudioChannelCount = 1,
    durationSeconds: Double = 1.0,
    frequency: Double = 440
  ) throws {
    let inputFormat = try #require(
      AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: sampleRate,
        channels: channels,
        interleaved: false
      )
    )
    let settings: [String: Any] = [
      AVFormatIDKey: kAudioFormatMPEG4AAC,
      AVSampleRateKey: sampleRate,
      AVNumberOfChannelsKey: channels,
      AVEncoderBitRateKey: 64_000,
    ]
    let file = try AVAudioFile(forWriting: url, settings: settings)
    let frameCount = AVAudioFrameCount((sampleRate * durationSeconds).rounded())
    let buffer = try #require(
      AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: frameCount))
    buffer.frameLength = frameCount
    if let channelData = buffer.floatChannelData {
      for frame in 0..<Int(frameCount) {
        let sample = Float(sin(2.0 * Double.pi * frequency * Double(frame) / sampleRate) * 0.4)
        for ch in 0..<Int(channels) {
          channelData[ch][frame] = sample
        }
      }
    }
    try file.write(from: buffer)
  }

  private static func writeTwoTrackMOV(
    to url: URL,
    firstAmplitude: Float,
    secondAmplitude: Float,
    firstFrequency: Double = 300,
    secondFrequency: Double = 900,
    durationSeconds: Double = 1.0
  ) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let outputSettings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: 16_000,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 16,
      AVLinearPCMIsFloatKey: false,
      AVLinearPCMIsBigEndianKey: false,
      AVLinearPCMIsNonInterleaved: false,
    ]
    let track1Input = AVAssetWriterInput(mediaType: .audio, outputSettings: outputSettings)
    let track2Input = AVAssetWriterInput(mediaType: .audio, outputSettings: outputSettings)
    track1Input.expectsMediaDataInRealTime = false
    track2Input.expectsMediaDataInRealTime = false
    try #require(writer.canAdd(track1Input))
    try #require(writer.canAdd(track2Input))
    writer.add(track1Input)
    writer.add(track2Input)
    try #require(writer.startWriting())
    writer.startSession(atSourceTime: .zero)

    let sampleRate = 16_000.0
    let totalFrames = Int((sampleRate * durationSeconds).rounded())
    let format = try #require(
      AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true))

    func makeSampleBuffer(frequency: Double, amplitude: Float) throws -> CMSampleBuffer {
      let dataLength = totalFrames * MemoryLayout<Int16>.size
      var blockBuffer: CMBlockBuffer?
      try #require(
        CMBlockBufferCreateWithMemoryBlock(
          allocator: kCFAllocatorDefault,
          memoryBlock: nil,
          blockLength: dataLength,
          blockAllocator: kCFAllocatorDefault,
          customBlockSource: nil,
          offsetToData: 0,
          dataLength: dataLength,
          flags: 0,
          blockBufferOut: &blockBuffer
        ) == kCMBlockBufferNoErr
      )
      let rawBuffer = try #require(blockBuffer)
      try #require(CMBlockBufferAssureBlockMemory(rawBuffer) == kCMBlockBufferNoErr)
      var pointer: UnsafeMutablePointer<CChar>?
      var lengthAtOffset = 0
      var totalLength = 0
      try #require(
        CMBlockBufferGetDataPointer(
          rawBuffer,
          atOffset: 0,
          lengthAtOffsetOut: &lengthAtOffset,
          totalLengthOut: &totalLength,
          dataPointerOut: &pointer
        ) == kCMBlockBufferNoErr
      )
      let base = try #require(pointer)
      base.withMemoryRebound(to: Int16.self, capacity: totalFrames) { ptr in
        for i in 0..<totalFrames {
          let value = sin(2.0 * Double.pi * frequency * Double(i) / sampleRate) * Double(amplitude)
          ptr[i] = Int16(max(-32_767, min(32_767, Int((value * 32_767.0).rounded()))))
        }
      }
      var formatDescription: CMAudioFormatDescription?
      let asbd = format.streamDescription
      try #require(
        CMAudioFormatDescriptionCreate(
          allocator: kCFAllocatorDefault,
          asbd: asbd,
          layoutSize: 0,
          layout: nil,
          magicCookieSize: 0,
          magicCookie: nil,
          extensions: nil,
          formatDescriptionOut: &formatDescription
        ) == noErr
      )
      var sampleBuffer: CMSampleBuffer?
      try #require(
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
          allocator: kCFAllocatorDefault,
          dataBuffer: rawBuffer,
          formatDescription: try #require(formatDescription),
          sampleCount: totalFrames,
          presentationTimeStamp: .zero,
          packetDescriptions: nil,
          sampleBufferOut: &sampleBuffer
        ) == noErr
      )
      return try #require(sampleBuffer)
    }

    let sb1 = try makeSampleBuffer(frequency: firstFrequency, amplitude: firstAmplitude)
    let sb2 = try makeSampleBuffer(frequency: secondFrequency, amplitude: secondAmplitude)
    try #require(track1Input.append(sb1))
    track1Input.markAsFinished()
    try #require(track2Input.append(sb2))
    track2Input.markAsFinished()
    await writer.finishWriting()
    try #require(writer.status == .completed)
  }

  private static func writeVideoOnlyMOV(to url: URL) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil)
    input.expectsMediaDataInRealTime = false
    try #require(writer.canAdd(input))
    writer.add(input)
    try #require(writer.startWriting())
    writer.startSession(atSourceTime: .zero)

    var pixelBufferOut: CVPixelBuffer?
    try #require(
      CVPixelBufferCreate(
        kCFAllocatorDefault,
        16,
        16,
        kCVPixelFormatType_32BGRA,
        nil,
        &pixelBufferOut
      ) == kCVReturnSuccess
    )
    let pixelBuffer = try #require(pixelBufferOut)

    var formatOut: CMVideoFormatDescription?
    try #require(
      CMVideoFormatDescriptionCreateForImageBuffer(
        allocator: kCFAllocatorDefault,
        imageBuffer: pixelBuffer,
        formatDescriptionOut: &formatOut
      ) == noErr
    )
    let format = try #require(formatOut)

    var timing = CMSampleTimingInfo(
      duration: CMTime(value: 1, timescale: 30),
      presentationTimeStamp: .zero,
      decodeTimeStamp: .invalid
    )
    var sampleBufferOut: CMSampleBuffer?
    try #require(
      CMSampleBufferCreateReadyWithImageBuffer(
        allocator: kCFAllocatorDefault,
        imageBuffer: pixelBuffer,
        formatDescription: format,
        sampleTiming: &timing,
        sampleBufferOut: &sampleBufferOut
      ) == noErr
    )
    try #require(input.append(try #require(sampleBufferOut)))
    input.markAsFinished()
    await writer.finishWriting()
    try #require(writer.status == .completed)
  }

  private static func expectRejection(
    _ expected: AudioFileDecoder.Rejection,
    _ operation: () async throws -> AudioFileDecoder.Decoded
  ) async {
    do {
      _ = try await operation()
      Issue.record("Expected Rejection.\(expected), but decode succeeded")
    } catch let actual as AudioFileDecoder.Rejection {
      #expect(actual == expected)
    } catch {
      Issue.record("Expected Rejection.\(expected), got \(error)")
    }
  }

  @Test func decodesStereoWAVTo16kHzMonoPCMWithMetadata() async throws {
    let url = Self.temporaryURL(extension: "wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try Self.writeToneWAV(to: url, sampleRate: 44_100, channels: 2, durationSeconds: 1.0)

    let decoded = try await AudioFileDecoder.decode(url: url)
    #expect(decoded.metadata.codec == "PCM")
    #expect(decoded.metadata.sampleRate == 44_100)
    #expect(decoded.metadata.channelCount == 2)
    #expect(decoded.metadata.byteCount > 0)
    #expect(decoded.metadata.seconds > 0.9 && decoded.metadata.seconds < 1.1)
    #expect(decoded.pcmData.count % MemoryLayout<Int16>.size == 0)
    let measured = tone(in: decoded.pcmData)
    #expect(abs(measured.frequency - 440) < 10)
    #expect(measured.amplitude > 0.2)
  }

  @Test func decodesAACM4AFileWithMetadata() async throws {
    let url = Self.temporaryURL(extension: "m4a")
    defer { try? FileManager.default.removeItem(at: url) }
    try Self.writeM4A(to: url, sampleRate: 44_100, channels: 1, durationSeconds: 1.0)

    let decoded = try await AudioFileDecoder.decode(url: url)
    #expect(decoded.metadata.codec == "AAC")
    #expect(decoded.metadata.byteCount > 0)
    #expect(decoded.metadata.seconds > 0.85 && decoded.metadata.seconds < 1.15)
    let measured = tone(in: decoded.pcmData)
    #expect(abs(measured.frequency - 440) < 15)
  }

  @Test func rejectsMissingOrCorruptOrVideoOnlyOrEmptyFiles() async throws {
    let missing = Self.temporaryURL(extension: "wav")
    await Self.expectRejection(.unreadable) {
      try await AudioFileDecoder.decode(url: missing)
    }

    let corrupt = Self.temporaryURL(extension: "m4a")
    defer { try? FileManager.default.removeItem(at: corrupt) }
    try Data("not an audio file".utf8).write(to: corrupt)
    await Self.expectRejection(.unreadable) {
      try await AudioFileDecoder.decode(url: corrupt)
    }

    let emptyWav = Self.temporaryURL(extension: "wav")
    defer { try? FileManager.default.removeItem(at: emptyWav) }
    try Self.writeToneWAV(to: emptyWav, durationSeconds: 0)
    await Self.expectRejection(.noAudio) {
      try await AudioFileDecoder.decode(url: emptyWav)
    }

    let videoOnly = Self.temporaryURL(extension: "mov")
    defer { try? FileManager.default.removeItem(at: videoOnly) }
    try await Self.writeVideoOnlyMOV(to: videoOnly)
    await Self.expectRejection(.noAudioTrack) {
      try await AudioFileDecoder.decode(url: videoOnly)
    }
  }

  @Test func selectsSingleMainAudioTrackWithoutMixingDubbedTracks() async throws {
    let url = Self.temporaryURL(extension: "mov")
    defer { try? FileManager.default.removeItem(at: url) }
    // Track 0 is silent; Track 1 has an audible 900 Hz tone. If mixed, decoded audio would have
    // audible energy. Single-track selection must read only Track 0 (silent).
    try await Self.writeTwoTrackMOV(to: url, firstAmplitude: 0.0, secondAmplitude: 0.6)

    let decoded = try await AudioFileDecoder.decode(url: url)
    let measured = tone(in: decoded.pcmData)
    #expect(measured.amplitude < 0.01)

    // Also verify mainProgramTrack prefers an enabled track over an earlier disabled track.
    let wavURL = Self.temporaryURL(extension: "wav")
    defer { try? FileManager.default.removeItem(at: wavURL) }
    try Self.writeToneWAV(to: wavURL, durationSeconds: 0.25)
    let sourceAsset = AVURLAsset(url: wavURL)
    let sourceTrack = try #require(await sourceAsset.loadTracks(withMediaType: .audio).first)
    let composition = AVMutableComposition()
    let disabledTrack = try #require(
      composition.addMutableTrack(
        withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
    let enabledTrack = try #require(
      composition.addMutableTrack(
        withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
    let span = CMTimeRange(
      start: .zero, duration: CMTime(seconds: 0.25, preferredTimescale: 1_000))
    try disabledTrack.insertTimeRange(span, of: sourceTrack, at: .zero)
    try enabledTrack.insertTimeRange(span, of: sourceTrack, at: .zero)
    disabledTrack.isEnabled = false
    enabledTrack.isEnabled = true

    let tracks = try await composition.loadTracks(withMediaType: .audio)
    let picked = await AudioFileDecoder.mainProgramTrack(in: tracks)
    #expect(picked.trackID == enabledTrack.trackID)
  }

  @Test func enforcesDurationAndByteCapsDuringDecode() async throws {
    let url = Self.temporaryURL(extension: "wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try Self.writeToneWAV(to: url, sampleRate: 16_000, channels: 1, durationSeconds: 2.5)

    await Self.expectRejection(.tooLong) {
      try await AudioFileDecoder.decode(
        url: url,
        maxDurationSeconds: 1,
        maxDecodedBytes: AudioFileDecoder.maxDecodedBytes
      )
    }

    await Self.expectRejection(.tooLong) {
      try await AudioFileDecoder.decode(
        url: url,
        maxDurationSeconds: AudioFileDecoder.maxDurationSeconds,
        maxDecodedBytes: 16_000
      )
    }
  }

  @Test func copiesNonContiguousCMBlockBufferChunksAccurately() throws {
    var emptyBuffer: CMBlockBuffer?
    try #require(
      CMBlockBufferCreateEmpty(
        allocator: kCFAllocatorDefault,
        capacity: 2,
        flags: 0,
        blockBufferOut: &emptyBuffer
      ) == kCMBlockBufferNoErr
    )
    let blockBuffer = try #require(emptyBuffer)

    func appendChunk(_ bytes: [UInt8]) throws {
      let ptr = UnsafeMutablePointer<UInt8>.allocate(capacity: bytes.count)
      bytes.withUnsafeBufferPointer { src in
        if let base = src.baseAddress {
          ptr.initialize(from: base, count: bytes.count)
        }
      }
      var customSource = CMBlockBufferCustomBlockSource(
        version: kCMBlockBufferCustomBlockSourceVersion,
        AllocateBlock: nil,
        FreeBlock: { _, memoryBlock, _ in
          memoryBlock.deallocate()
        },
        refCon: nil
      )
      try #require(
        CMBlockBufferAppendMemoryBlock(
          blockBuffer,
          memoryBlock: ptr,
          length: bytes.count,
          blockAllocator: nil,
          customBlockSource: &customSource,
          offsetToData: 0,
          dataLength: bytes.count,
          flags: 0
        ) == kCMBlockBufferNoErr
      )
    }

    let chunk1: [UInt8] = [0x11, 0x22, 0x33, 0x44, 0x55]
    let chunk2: [UInt8] = [0x66, 0x77, 0x88, 0x99, 0xAA, 0xBB]
    try appendChunk(chunk1)
    try appendChunk(chunk2)

    var pcmData = Data()
    try AudioFileDecoder.appendPCMBytes(from: blockBuffer, into: &pcmData, limit: 1_024)
    // Total is 11 bytes across 2 non-contiguous blocks; Int16 frame alignment keeps 10 bytes.
    #expect(pcmData == Data([0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xAA]))
  }

  @Test func cancelledTaskThrowsCancellationError() async throws {
    let url = Self.temporaryURL(extension: "wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try Self.writeToneWAV(to: url, durationSeconds: 1.0)

    let task = Task {
      try await AudioFileDecoder.decode(url: url)
    }
    task.cancel()
    do {
      _ = try await task.value
      Issue.record("Expected CancellationError")
    } catch is CancellationError {
      // Expected
    } catch {
      Issue.record("Expected CancellationError, got \(error)")
    }
  }
}

struct TimedTranscriptionSanitizationTests {
  @Test func sanitizesInvalidNegativeOverlappingAndOutOfBoundsCMTimeRanges() {
    let valid1 = CMTimeRange(
      start: CMTime(seconds: -0.25, preferredTimescale: 1_000),
      duration: CMTime(seconds: 2.0, preferredTimescale: 1_000)
    )
    let invalidNaN = CMTimeRange(
      start: CMTime.indefinite,
      duration: CMTime(seconds: 1.0, preferredTimescale: 1_000)
    )
    let zeroDuration = CMTimeRange(
      start: CMTime(seconds: 1.5, preferredTimescale: 1_000),
      duration: CMTime.zero
    )
    let pastEnd = CMTimeRange(
      start: CMTime(seconds: 6.0, preferredTimescale: 1_000),
      duration: CMTime(seconds: 1.5, preferredTimescale: 1_000)
    )

    let segments = AppleSpeech.sanitizeSegments(
      [
        (valid1, "First segment."),
        (invalidNaN, "Should be dropped."),
        (zeroDuration, "Second segment."),
        (pastEnd, "Trailing words."),
      ],
      mediaDurationMs: 5_000
    )

    #expect(segments.count == 2)
    // Negative start clamped to 0, end is round((-0.25 + 2.0)*1000) = 1750
    #expect(segments[0] == TimedSpeechSegment(startMs: 0, endMs: 1_750, text: "First segment."))
    // Overlapping start clamped to 1750, zero duration forced to start + 1 = 1751,
    // and past-end segment merged cleanly without overflowing mediaDurationMs.
    #expect(
      segments[1]
        == TimedSpeechSegment(
          startMs: 1_750, endMs: 1_751, text: "Second segment. Trailing words."))
    for seg in segments {
      #expect(seg.startMs >= 0)
      #expect(seg.endMs <= 5_000)
      #expect(seg.endMs >= seg.startMs + 1)
    }
  }

  @Test func proportionalFallbackSplitsSentencesAcrossAudioDuration() async throws {
    let speech = FakeSpeech(.success("Hello everyone. This is a test."))
    let twoSeconds = Data(count: SpeechAudio.bytesPerSecond * 2)
    let timed = try await speech.transcribeTimed(twoSeconds, locale: Locale(identifier: "en_US"))

    #expect(timed.text == "Hello everyone. This is a test.")
    try #require(timed.segments.count == 2)
    let first = try #require(timed.segments.first)
    let second = try #require(timed.segments.last)
    #expect(first.startMs == 0)
    #expect(first.endMs == second.startMs)
    #expect(second.endMs == 2_000)
  }
}
