import Foundation

/// How long unsent recordings that did not turn into text are kept on this iPhone.
public enum AudioRetention: Int, Codable, CaseIterable, Identifiable, Sendable {
  case oneDay = 1
  case sevenDays = 7
  case thirtyDays = 30

  public var id: Int { rawValue }

  public var interval: TimeInterval {
    TimeInterval(rawValue) * 86_400
  }
}

/// The retention choice for unsent recordings. Defaults to seven days.
public struct AudioRetentionSettings: Codable, Equatable, Sendable {
  public var retention: AudioRetention = .sevenDays

  public init(retention: AudioRetention = .sevenDays) {
    self.retention = retention
  }

  private enum CodingKeys: String, CodingKey {
    case retention
  }

  /// An unknown, missing, or invalid choice reads as seven days.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    if let raw = try? values.decodeIfPresent(Int.self, forKey: .retention),
      let decoded = AudioRetention(rawValue: raw)
    {
      retention = decoded
    } else {
      retention = .sevenDays
    }
  }
}

/// Stores the unsent recording retention policy in the shared App Group container.
public struct AudioRetentionSettingsStore: Sendable {
  private let fileURL: URL

  public init(rootURL: URL) {
    fileURL = rootURL.appendingPathComponent("audio-retention.json")
  }

  public init?(appGroup: String) {
    let trimmed = appGroup.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: trimmed)
    else { return nil }
    self.init(rootURL: container)
  }

  private var lockURL: URL {
    fileURL.deletingLastPathComponent().appendingPathComponent("\(fileURL.lastPathComponent).lock")
  }

  /// Defaults to seven days when nothing was chosen yet or the file cannot be read.
  public func read() -> AudioRetentionSettings {
    guard let data = try? Data(contentsOf: fileURL),
      let settings = try? JSONDecoder().decode(AudioRetentionSettings.self, from: data)
    else { return AudioRetentionSettings() }
    return settings
  }

  public func write(_ settings: AudioRetentionSettings) throws {
    try DurableFileIO.prepareDirectory(at: fileURL.deletingLastPathComponent())
    try DurableFileIO.withExclusiveLock(lockURL: lockURL) {
      try DurableFileIO.writeJSONAtomically(
        settings, to: fileURL, tempPrefix: "audio-retention")
    }
  }

  /// Convenience for the active retention interval, defaulting nil or unreadable stores to seven days.
  public var retentionInterval: TimeInterval {
    read().retention.interval
  }

  public static func retentionInterval(from store: AudioRetentionSettingsStore?) -> TimeInterval {
    (store?.read().retention ?? .sevenDays).interval
  }
}

/// Formats raw 16 kHz mono signed 16-bit PCM recordings as playable RIFF/WAVE data.
public enum SavedAudioWAV: Sendable {
  public static let headerByteCount = 44
  public static let sampleRate: UInt32 = 16_000
  public static let channelCount: UInt16 = 1
  public static let bitsPerSample: UInt16 = 16

  /// Prepends a 44-byte RIFF/WAVE header onto `pcm`, truncating any trailing odd byte so 16-bit
  /// frames stay aligned. Returns nil when fewer than 2 bytes of PCM remain or the payload exceeds
  /// the 32-bit RIFF size limit.
  public static func wavData(from pcm: Data) -> Data? {
    let evenByteCount = pcm.count & ~1
    guard evenByteCount >= 2 else { return nil }
    let maxPayloadBytes = Int(UInt32.max) - (headerByteCount - 8)
    guard evenByteCount <= maxPayloadBytes else { return nil }

    let dataSize = UInt32(evenByteCount)
    let riffChunkSize = UInt32(headerByteCount - 8) + dataSize
    let byteRate = sampleRate * UInt32(channelCount) * UInt32(bitsPerSample / 8)
    let blockAlign = channelCount * (bitsPerSample / 8)

    var wav = Data()
    wav.reserveCapacity(headerByteCount + evenByteCount)
    wav.append(contentsOf: [0x52, 0x49, 0x46, 0x46])  // "RIFF"
    append(riffChunkSize, to: &wav)
    wav.append(contentsOf: [0x57, 0x41, 0x56, 0x45])  // "WAVE"
    wav.append(contentsOf: [0x66, 0x6D, 0x74, 0x20])  // "fmt "
    append(UInt32(16), to: &wav)  // PCM format chunk size
    append(UInt16(1), to: &wav)  // Linear PCM
    append(channelCount, to: &wav)
    append(sampleRate, to: &wav)
    append(byteRate, to: &wav)
    append(blockAlign, to: &wav)
    append(bitsPerSample, to: &wav)
    wav.append(contentsOf: [0x64, 0x61, 0x74, 0x61])  // "data"
    append(dataSize, to: &wav)
    wav.append(pcm.prefix(evenByteCount))
    return wav
  }

  private static func append(_ value: UInt16, to data: inout Data) {
    var little = value.littleEndian
    withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
  }

  private static func append(_ value: UInt32, to data: inout Data) {
    var little = value.littleEndian
    withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
  }
}
