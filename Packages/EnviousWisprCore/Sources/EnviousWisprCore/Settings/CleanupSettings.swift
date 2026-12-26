import Foundation

/// The "Clean up my words" switch on the app's Cleanup and AI polish page. On until the person turns
/// it off.
public struct CleanupSettings: Codable, Equatable, Sendable {
  public var isOn = true

  public init() {}
}

/// The switch's choice, in a small file in the folder the app and the keyboard share. The app writes
/// it. iOS lets a keyboard read that folder without Full Access, but not write to it.
public struct CleanupSettingsStore: Sendable {
  private let fileURL: URL

  public init(rootURL: URL) {
    fileURL = rootURL.appendingPathComponent("cleanup-settings.json")
  }

  public init?(appGroup: String) {
    guard
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup)
    else { return nil }
    self.init(rootURL: container)
  }

  /// On when nothing was chosen yet or the file can't be read.
  public func read() -> CleanupSettings {
    guard let data = try? Data(contentsOf: fileURL),
      let settings = try? JSONDecoder().decode(CleanupSettings.self, from: data)
    else { return CleanupSettings() }
    return settings
  }

  public func write(_ settings: CleanupSettings) throws {
    try DurableFileIO.writeJSONAtomically(settings, to: fileURL, tempPrefix: "cleanup-settings")
  }
}
