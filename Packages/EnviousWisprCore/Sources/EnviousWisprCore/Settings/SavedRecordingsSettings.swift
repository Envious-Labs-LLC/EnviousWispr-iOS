import Foundation

/// How long finished dictation audio recordings are kept on this iPhone when opted in.
public enum SavedRecordingRetention: Int, Codable, CaseIterable, Identifiable, Sendable {
  case oneDay = 1
  case sevenDays = 7
  case thirtyDays = 30
  case untilDeleted = 0

  public var id: Int { rawValue }

  /// Retention interval in seconds, or `nil` when kept until manually deleted or capped.
  public var interval: TimeInterval? {
    switch self {
    case .oneDay: 86_400
    case .sevenDays: 7 * 86_400
    case .thirtyDays: 30 * 86_400
    case .untilDeleted: nil
    }
  }
}

/// Maximum total disk space reserved for saved delivered dictation audio.
public enum SavedRecordingStorageCap: Int64, Codable, CaseIterable, Identifiable, Sendable {
  case mb100 = 104_857_600
  case mb256 = 268_435_456
  case mb512 = 536_870_912

  public var id: Int64 { rawValue }

  public var bytes: Int64 { rawValue }
}

/// Effective policy passed to `DictationStore` for retaining and pruning delivered audio.
public struct SavedRecordingsPolicy: Equatable, Sendable {
  public let isEnabled: Bool
  public let retentionInterval: TimeInterval?
  public let maxBytes: Int64

  public static let off = SavedRecordingsPolicy(
    isEnabled: false,
    retentionInterval: 0,
    maxBytes: 0
  )

  public init(
    isEnabled: Bool,
    retentionInterval: TimeInterval?,
    maxBytes: Int64
  ) {
    self.isEnabled = isEnabled
    self.retentionInterval = retentionInterval
    self.maxBytes = maxBytes
  }
}

/// User preference for saving delivered dictation recordings. Strictly off by default.
public struct SavedRecordingsSettings: Codable, Equatable, Sendable {
  public var isEnabled: Bool = false
  public var retention: SavedRecordingRetention = .sevenDays
  public var storageCap: SavedRecordingStorageCap = .mb256

  public init(
    isEnabled: Bool = false,
    retention: SavedRecordingRetention = .sevenDays,
    storageCap: SavedRecordingStorageCap = .mb256
  ) {
    self.isEnabled = isEnabled
    self.retention = retention
    self.storageCap = storageCap
  }

  public var policy: SavedRecordingsPolicy {
    SavedRecordingsPolicy(
      isEnabled: isEnabled,
      retentionInterval: retention.interval,
      maxBytes: storageCap.bytes
    )
  }

  private enum CodingKeys: String, CodingKey {
    case isEnabled
    case retention
    case storageCap
  }

  /// Missing, unknown, or damaged fields read safely as off / 7 days / 256 MB.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    isEnabled = (try? values.decodeIfPresent(Bool.self, forKey: .isEnabled)) ?? false
    if let rawRetention = try? values.decodeIfPresent(Int.self, forKey: .retention),
      let decodedRetention = SavedRecordingRetention(rawValue: rawRetention)
    {
      retention = decodedRetention
    } else {
      retention = .sevenDays
    }
    if let rawCap = try? values.decodeIfPresent(Int64.self, forKey: .storageCap),
      let decodedCap = SavedRecordingStorageCap(rawValue: rawCap)
    {
      storageCap = decodedCap
    } else {
      storageCap = .mb256
    }
  }
}

/// Stores the opt-in saved dictation recordings policy in the shared App Group container.
public struct SavedRecordingsSettingsStore: Sendable {
  private let fileURL: URL

  public init(rootURL: URL) {
    fileURL = rootURL.appendingPathComponent("saved-recordings.json")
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

  /// Defaults to disabled (with 7 days / 256 MB presets) when missing or unreadable.
  public func read() -> SavedRecordingsSettings {
    guard let data = try? Data(contentsOf: fileURL),
      let settings = try? JSONDecoder().decode(SavedRecordingsSettings.self, from: data)
    else { return SavedRecordingsSettings() }
    return settings
  }

  public func write(_ settings: SavedRecordingsSettings) throws {
    try DurableFileIO.prepareDirectory(at: fileURL.deletingLastPathComponent())
    try DurableFileIO.withExclusiveLock(lockURL: lockURL) {
      try DurableFileIO.writeJSONAtomically(
        settings, to: fileURL, tempPrefix: "saved-recordings")
    }
  }

  @discardableResult
  public func save(
    isEnabled: Bool? = nil,
    retention: SavedRecordingRetention? = nil,
    storageCap: SavedRecordingStorageCap? = nil
  ) throws -> SavedRecordingsSettings {
    try DurableFileIO.prepareDirectory(at: fileURL.deletingLastPathComponent())
    return try DurableFileIO.withExclusiveLock(lockURL: lockURL) {
      var next = read()
      if let isEnabled { next.isEnabled = isEnabled }
      if let retention { next.retention = retention }
      if let storageCap { next.storageCap = storageCap }
      try DurableFileIO.writeJSONAtomically(
        next, to: fileURL, tempPrefix: "saved-recordings")
      return next
    }
  }

  /// Convenience for the active policy, preserving stored retention/cap even when `isEnabled` is false.
  public var policy: SavedRecordingsPolicy {
    read().policy
  }
}
