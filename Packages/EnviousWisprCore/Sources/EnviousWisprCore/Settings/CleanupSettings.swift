import Foundation

/// The switches under Cleanup on the app's AI polish page.
public struct CleanupSettings: Codable, Equatable, Sendable {
  public var isOn = true
  public var spokenEmoji = true
  public var spokenPunctuation = false
  public var casualMode = false

  public init(
    isOn: Bool = true,
    spokenEmoji: Bool = true,
    spokenPunctuation: Bool = false,
    casualMode: Bool = false
  ) {
    self.isOn = isOn
    self.spokenEmoji = spokenEmoji
    self.spokenPunctuation = spokenPunctuation
    self.casualMode = casualMode
  }

  /// A choice the file does not name keeps its shipped default.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    isOn = try values.decodeIfPresent(Bool.self, forKey: .isOn) ?? true
    spokenEmoji = try values.decodeIfPresent(Bool.self, forKey: .spokenEmoji) ?? true
    spokenPunctuation =
      try values.decodeIfPresent(Bool.self, forKey: .spokenPunctuation) ?? false
    casualMode = try values.decodeIfPresent(Bool.self, forKey: .casualMode) ?? false
  }
}

/// The switches' choices, in a small file in the folder the app and the keyboard share. The app
/// writes it. iOS lets a keyboard read that folder without Full Access, but not write to it.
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

  /// Shipped defaults when nothing was chosen yet or the file can't be read.
  public func read() -> CleanupSettings {
    guard let data = try? Data(contentsOf: fileURL),
      let settings = try? JSONDecoder().decode(CleanupSettings.self, from: data)
    else { return CleanupSettings() }
    return settings
  }

  public func write(_ settings: CleanupSettings) throws {
    try DurableFileIO.writeJSONAtomically(settings, to: fileURL, tempPrefix: "cleanup-settings")
  }

  /// Saves one switch and leaves the others as they are saved now. Gives back what is saved.
  public func save(
    _ isOn: Bool, to key: WritableKeyPath<CleanupSettings, Bool>
  ) throws -> CleanupSettings {
    var next = read()
    next[keyPath: key] = isOn
    try write(next)
    return next
  }
}
