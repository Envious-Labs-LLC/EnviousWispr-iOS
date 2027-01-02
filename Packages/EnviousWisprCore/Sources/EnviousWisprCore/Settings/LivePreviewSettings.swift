import Foundation

/// Whether in-app dictation shows live words as the person speaks. Enabled until turned off.
public struct LivePreviewSettings: Codable, Equatable, Sendable {
  public var isEnabled: Bool = true

  public init(isEnabled: Bool = true) {
    self.isEnabled = isEnabled
  }

  private enum CodingKeys: String, CodingKey {
    case isEnabled
  }

  /// Missing or unreadable fields read as enabled.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    isEnabled = (try? values.decodeIfPresent(Bool.self, forKey: .isEnabled)) ?? true
  }
}

/// The live transcript preview preference, stored in the shared App Group container.
public struct LivePreviewSettingsStore: Sendable {
  private let fileURL: URL

  public init(rootURL: URL) {
    fileURL = rootURL.appendingPathComponent("live-preview-settings.json")
  }

  public init?(appGroup: String) {
    let trimmed = appGroup.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: trimmed)
    else { return nil }
    self.init(rootURL: container)
  }

  /// Enabled when nothing was chosen yet or the file cannot be read.
  public func read() -> LivePreviewSettings {
    guard let data = try? Data(contentsOf: fileURL),
      let settings = try? JSONDecoder().decode(LivePreviewSettings.self, from: data)
    else { return LivePreviewSettings() }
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

  public func write(_ settings: LivePreviewSettings) throws {
    try withFileLock {
      try DurableFileIO.writeJSONAtomically(
        settings, to: fileURL, tempPrefix: "live-preview-settings")
    }
  }

  @discardableResult
  public func save(_ isEnabled: Bool) throws -> LivePreviewSettings {
    try withFileLock {
      let next = LivePreviewSettings(isEnabled: isEnabled)
      try DurableFileIO.writeJSONAtomically(
        next, to: fileURL, tempPrefix: "live-preview-settings")
      return next
    }
  }

  /// Convenience helper returning `true` when the store is unavailable or unread.
  public static func isEnabled(in appGroup: String) -> Bool {
    LivePreviewSettingsStore(appGroup: appGroup)?.read().isEnabled ?? true
  }
}
