import Foundation

/// How long to wait in silence after speech before ending an in-app, Action button, or widget
/// dictation.
public enum SilenceStopDelay: String, Codable, CaseIterable, Identifiable, Sendable {
  case off
  case twoSeconds
  case threeSeconds
  case fiveSeconds

  public var id: String { rawValue }

  /// Seconds of post-speech silence before stopping, or `nil` when off.
  public var seconds: TimeInterval? {
    switch self {
    case .off: nil
    case .twoSeconds: 2.0
    case .threeSeconds: 3.0
    case .fiveSeconds: 5.0
    }
  }
}

/// The auto-stop-on-silence choice on the app's Settings page. Defaults to off.
public struct SilenceStopSettings: Codable, Equatable, Sendable {
  public var delay: SilenceStopDelay = .off

  public init(delay: SilenceStopDelay = .off) {
    self.delay = delay
  }

  private enum CodingKeys: String, CodingKey {
    case delay
  }

  /// An unknown or missing choice reads as off.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    if let raw = try? values.decodeIfPresent(String.self, forKey: .delay),
      let decoded = SilenceStopDelay(rawValue: raw)
    {
      delay = decoded
    } else {
      delay = .off
    }
  }
}

/// The auto-stop-on-silence choice, in a small file in the folder the app and the keyboard share.
public struct SilenceStopSettingsStore: Sendable {
  private let fileURL: URL

  public init(rootURL: URL) {
    fileURL = rootURL.appendingPathComponent("silence-stop-settings.json")
  }

  public init?(appGroup: String) {
    let trimmed = appGroup.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: trimmed)
    else { return nil }
    self.init(rootURL: container)
  }

  /// Defaults to off when nothing was chosen yet or the file cannot be read.
  public func read() -> SilenceStopSettings {
    guard let data = try? Data(contentsOf: fileURL),
      let settings = try? JSONDecoder().decode(SilenceStopSettings.self, from: data)
    else { return SilenceStopSettings() }
    return settings
  }

  private var lockURL: URL {
    fileURL.deletingLastPathComponent().appendingPathComponent("\(fileURL.lastPathComponent).lock")
  }

  private func withFileLock<T: Sendable>(
    _ body: @escaping @Sendable () throws -> T
  ) throws -> T {
    try DurableFileIO.prepareDirectory(at: fileURL.deletingLastPathComponent())
    return try DurableFileIO.withExclusiveLock(lockURL: lockURL, body)
  }

  public func write(_ settings: SilenceStopSettings) throws {
    try withFileLock {
      try DurableFileIO.writeJSONAtomically(
        settings, to: fileURL, tempPrefix: "silence-stop-settings")
    }
  }

  public func save(_ delay: SilenceStopDelay) throws -> SilenceStopSettings {
    try withFileLock {
      let next = SilenceStopSettings(delay: delay)
      try DurableFileIO.writeJSONAtomically(
        next, to: fileURL, tempPrefix: "silence-stop-settings")
      return next
    }
  }
}
