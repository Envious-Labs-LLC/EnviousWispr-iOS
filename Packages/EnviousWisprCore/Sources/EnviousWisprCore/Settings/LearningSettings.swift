import Foundation

/// Whether the keyboard learns names and words the person fixes after dictating. On until the
/// person turns it off.
public struct LearningSettings: Codable, Equatable, Sendable {
  public var isOn: Bool = true

  public init(isOn: Bool = true) {
    self.isOn = isOn
  }

  private enum CodingKeys: String, CodingKey {
    case isOn
  }

  /// Missing or unreadable fields read as on.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    isOn = (try? values.decodeIfPresent(Bool.self, forKey: .isOn)) ?? true
  }
}

/// The "Words it learns" switch, in a small file in the folder the app and the keyboard share. The
/// app writes it. iOS lets a keyboard read that folder without Full Access, but not write to it.
public struct LearningSettingsStore: Sendable {
  private let fileURL: URL

  public init(rootURL: URL) {
    fileURL = rootURL.appendingPathComponent("learning-settings.json")
  }

  public init?(appGroup: String) {
    let trimmed = appGroup.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: trimmed)
    else { return nil }
    self.init(rootURL: container)
  }

  /// On when nothing was chosen yet or the file cannot be read.
  public func read() -> LearningSettings {
    guard let data = try? Data(contentsOf: fileURL),
      let settings = try? JSONDecoder().decode(LearningSettings.self, from: data)
    else { return LearningSettings() }
    return settings
  }

  public func write(_ settings: LearningSettings) throws {
    try DurableFileIO.prepareDirectory(at: fileURL.deletingLastPathComponent())
    try DurableFileIO.writeJSONAtomically(
      settings, to: fileURL, tempPrefix: "learning-settings")
  }
}
