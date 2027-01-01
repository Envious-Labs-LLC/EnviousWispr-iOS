@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import UniformTypeIdentifiers

/// Decodes local audio and video files into `SpeechAudio` (16 kHz mono Int16 PCM) on device.
public enum AudioFileDecoder {
  /// 30 minutes at 16 kHz mono Int16 (`57,600,000` bytes).
  public static let maxDurationSeconds = 1_800
  /// 60 MB ceiling enforced while streaming buffers from `AVAssetReader`.
  public static let maxDecodedBytes = 60 * 1024 * 1024

  public static let supportedContentTypes: [UTType] = {
    var types: [UTType] = [
      .audio, .movie, .mpeg4Movie, .quickTimeMovie, .mpeg4Audio, .mp3, .wav, .aiff,
    ]
    for ext in ["caf", "flac", "m4v", "aac"] {
      if let type = UTType(filenameExtension: ext) {
        types.append(type)
      }
    }
    return types
  }()

  /// Facts read from the decoded source track for display alongside the transcript.
  public struct Metadata: Equatable, Sendable {
    public let seconds: Double
    public let byteCount: Int64
    public let codec: String
    public let sampleRate: Double
    public let channelCount: Int

    public init(
      seconds: Double,
      byteCount: Int64,
      codec: String,
      sampleRate: Double,
      channelCount: Int
    ) {
      self.seconds = seconds
      self.byteCount = byteCount
      self.codec = codec
      self.sampleRate = sampleRate
      self.channelCount = channelCount
    }
  }

  /// A decoded 16 kHz mono Int16 PCM buffer and source file metadata.
  public struct Decoded: Equatable, Sendable {
    public let pcmData: Data
    public let metadata: Metadata

    public init(pcmData: Data, metadata: Metadata) {
      self.pcmData = pcmData
      self.metadata = metadata
    }
  }

  /// Typed refusal reasons for invalid, protected, empty, or oversized media files.
  public enum Rejection: Error, Equatable, Sendable {
    case unreadable
    case protectedContent
    case noAudioTrack
    case noAudio
    case tooLong
    case decodeFailed(String)
  }

  /// Decodes `url` into 16 kHz mono Int16 PCM `Data`, holding any security-scoped resource access
  /// for the full async decode lifetime.
  @concurrent public static func decode(url: URL) async throws -> Decoded {
    try await decode(
      url: url,
      maxDurationSeconds: maxDurationSeconds,
      maxDecodedBytes: maxDecodedBytes
    )
  }

  @concurrent package static func decode(
    url: URL,
    maxDurationSeconds: Int,
    maxDecodedBytes: Int
  ) async throws -> Decoded {
    let didAccess = url.startAccessingSecurityScopedResource()
    defer {
      if didAccess { url.stopAccessingSecurityScopedResource() }
    }

    try Task.checkCancellation()
    guard FileManager.default.isReadableFile(atPath: url.path) else {
      throw Rejection.unreadable
    }

    let asset = AVURLAsset(url: url)

    let hasProtectedContent: Bool
    do {
      hasProtectedContent = try await asset.load(.hasProtectedContent)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw Rejection.unreadable
    }
    guard !hasProtectedContent else {
      throw Rejection.protectedContent
    }

    let tracks: [AVAssetTrack]
    do {
      tracks = try await asset.loadTracks(withMediaType: .audio)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw Rejection.unreadable
    }
    guard !tracks.isEmpty else {
      throw Rejection.noAudioTrack
    }

    let chosenTrack = await mainProgramTrack(in: tracks)
    if let timeRange = try? await chosenTrack.load(.timeRange),
      timeRange.duration.isNumeric,
      timeRange.duration.seconds <= 0
    {
      throw Rejection.noAudio
    }
    let formatDescriptions = try? await chosenTrack.load(.formatDescriptions)

    let reader: AVAssetReader
    do {
      reader = try AVAssetReader(asset: asset)
    } catch {
      throw Rejection.unreadable
    }

    let output = AVAssetReaderTrackOutput(
      track: chosenTrack,
      outputSettings: engineOutputSettings()
    )
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else {
      throw Rejection.decodeFailed("reader_rejected_output")
    }
    reader.add(output)
    guard reader.startReading() else {
      throw Rejection.decodeFailed(reader.error.map(String.init(describing:)) ?? "start_failed")
    }
    defer {
      if reader.status == .reading {
        reader.cancelReading()
      }
    }

    let maxDurationBytes =
      maxDurationSeconds > 0
      ? Int(min(Int64(Int.max), Int64(maxDurationSeconds) * Int64(SpeechAudio.bytesPerSecond)))
      : 0
    let effectiveMaxBytes = max(0, min(maxDecodedBytes, maxDurationBytes))

    var pcmData = Data()
    while let buffer = output.copyNextSampleBuffer() {
      defer { CMSampleBufferInvalidate(buffer) }
      try Task.checkCancellation()
      try appendPCMBytes(from: buffer, into: &pcmData, limit: effectiveMaxBytes)
    }

    try Task.checkCancellation()

    switch reader.status {
    case .completed:
      break
    case .cancelled where Task.isCancelled:
      throw CancellationError()
    case .failed, .cancelled, .reading, .unknown:
      throw Rejection.decodeFailed(
        reader.error.map(String.init(describing:)) ?? "read_incomplete")
    @unknown default:
      throw Rejection.decodeFailed("unknown_reader_status")
    }

    guard !pcmData.isEmpty else {
      throw Rejection.noAudio
    }

    let format = formatDescriptions?.first
    let basic = format.flatMap(CMAudioFormatDescriptionGetStreamBasicDescription)
    let byteCount =
      (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0

    return Decoded(
      pcmData: pcmData,
      metadata: Metadata(
        seconds: SpeechAudio.duration(ofBytes: pcmData.count),
        byteCount: byteCount,
        codec: format.map(codecName(for:)) ?? "audio",
        sampleRate: basic?.pointee.mSampleRate ?? SpeechAudio.sampleRate,
        channelCount: Int(basic?.pointee.mChannelsPerFrame ?? 1)
      )
    )
  }

  /// Selects the first enabled audio track, or falls back to the first track if none are enabled.
  package static func mainProgramTrack(in tracks: [AVAssetTrack]) async -> AVAssetTrack {
    for track in tracks {
      if (try? await track.load(.isEnabled)) == true {
        return track
      }
    }
    return tracks[0]
  }

  package static func engineOutputSettings() -> [String: Any] {
    [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: SpeechAudio.sampleRate,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 16,
      AVLinearPCMIsFloatKey: false,
      AVLinearPCMIsBigEndianKey: false,
      AVLinearPCMIsNonInterleaved: false,
    ]
  }

  private static func codecName(for description: CMAudioFormatDescription) -> String {
    switch CMFormatDescriptionGetMediaSubType(description) {
    case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: "AAC"
    case kAudioFormatMPEGLayer3: "MP3"
    case kAudioFormatLinearPCM: "PCM"
    case kAudioFormatAppleLossless: "ALAC"
    case kAudioFormatFLAC: "FLAC"
    case kAudioFormatOpus: "Opus"
    default: "audio"
    }
  }

  private static func appendPCMBytes(
    from buffer: CMSampleBuffer,
    into pcmData: inout Data,
    limit: Int
  ) throws {
    guard let blockBuffer = CMSampleBufferGetDataBuffer(buffer) else { return }
    try appendPCMBytes(from: blockBuffer, into: &pcmData, limit: limit)
  }

  package static func appendPCMBytes(
    from blockBuffer: CMBlockBuffer,
    into pcmData: inout Data,
    limit: Int
  ) throws {
    let totalLength = CMBlockBufferGetDataLength(blockBuffer)
    let usableBytes = totalLength - (totalLength % MemoryLayout<Int16>.size)
    guard usableBytes > 0 else { return }
    guard pcmData.count <= limit, usableBytes <= limit - pcmData.count else {
      throw Rejection.tooLong
    }

    var offset = 0
    while offset < usableBytes {
      var lengthAtOffset = 0
      var dataPointer: UnsafeMutablePointer<CChar>?
      let status = CMBlockBufferGetDataPointer(
        blockBuffer,
        atOffset: offset,
        lengthAtOffsetOut: &lengthAtOffset,
        totalLengthOut: nil,
        dataPointerOut: &dataPointer
      )
      guard status == kCMBlockBufferNoErr, let dataPointer, lengthAtOffset > 0 else {
        throw Rejection.decodeFailed("block_buffer_read_failed_\(status)")
      }
      let toCopy = min(lengthAtOffset, usableBytes - offset)
      dataPointer.withMemoryRebound(to: UInt8.self, capacity: toCopy) { bytes in
        pcmData.append(bytes, count: toCopy)
      }
      offset += toCopy
    }
  }
}
