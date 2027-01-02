import Foundation

/// Whether EnviousWispr checks for new contacts when the app opens and adds distinctive names
/// to the on-device dictionary. Off by default; strictly opt-in.
public struct ContactsSyncSettings: Codable, Equatable, Sendable {
  public var isEnabled: Bool = false

  public init(isEnabled: Bool = false) {
    self.isEnabled = isEnabled
  }

  private enum CodingKeys: String, CodingKey {
    case isEnabled
  }

  /// Missing or unreadable fields read as off so Contacts access never runs silently.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    isEnabled = (try? values.decodeIfPresent(Bool.self, forKey: .isEnabled)) ?? false
  }
}

/// Persists the opt-in Contacts launch sync switch in the shared App Group container.
public struct ContactsSyncSettingsStore: Sendable {
  private static let lockActivityReason = "EnviousWisprCore.ContactsSyncSettingsStore.lock"

  private let fileURL: URL
  private let lockTimeout: TimeInterval

  public init(rootURL: URL, lockTimeout: TimeInterval = 1.0) {
    self.fileURL = rootURL.appendingPathComponent("contacts-sync-settings.json")
    self.lockTimeout = lockTimeout
  }

  public init?(appGroup: String, lockTimeout: TimeInterval = 1.0) {
    let trimmed = appGroup.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: trimmed
      )
    else {
      return nil
    }
    self.init(rootURL: container, lockTimeout: lockTimeout)
  }

  /// Off when nothing was chosen yet or the file cannot be read.
  public func read() -> ContactsSyncSettings {
    guard let data = try? Data(contentsOf: fileURL),
      let settings = try? JSONDecoder().decode(ContactsSyncSettings.self, from: data)
    else {
      return ContactsSyncSettings()
    }
    return settings
  }

  public func write(_ settings: ContactsSyncSettings) throws {
    let directory = fileURL.deletingLastPathComponent()
    try DurableFileIO.prepareDirectory(at: directory)
    try DurableFileIO.withExclusiveLock(
      lockURL: lockURL,
      timeout: lockTimeout,
      activityReason: Self.lockActivityReason
    ) { [fileURL] in
      try DurableFileIO.writeJSONAtomically(
        settings,
        to: fileURL,
        tempPrefix: "contacts-sync-settings"
      )
    }
  }

  @discardableResult
  public func setEnabled(_ isEnabled: Bool) throws -> ContactsSyncSettings {
    let next = ContactsSyncSettings(isEnabled: isEnabled)
    try write(next)
    return next
  }

  private var lockURL: URL {
    fileURL.deletingLastPathComponent().appendingPathComponent("\(fileURL.lastPathComponent).lock")
  }
}
