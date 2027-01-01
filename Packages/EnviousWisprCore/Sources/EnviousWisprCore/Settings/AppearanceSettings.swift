import Foundation

/// Whether the app and the keyboard follow iPhone's setting, stay light, or stay dark.
public enum AppearancePreference: String, Codable, CaseIterable, Sendable {
  case system
  case light
  case dark
}

/// The appearance choice on the app's Settings page. Follows the iPhone until changed.
public struct AppearanceSettings: Codable, Equatable, Sendable {
  public var preference: AppearancePreference = .system

  public init(preference: AppearancePreference = .system) {
    self.preference = preference
  }

  private enum CodingKeys: String, CodingKey {
    case preference
  }

  /// An unknown or missing choice reads as System.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    if let raw = try? values.decodeIfPresent(String.self, forKey: .preference),
      let decoded = AppearancePreference(rawValue: raw)
    {
      preference = decoded
    } else {
      preference = .system
    }
  }
}

/// The appearance choice, in a small file in the folder the app and the keyboard share. The app
/// writes it. iOS lets a keyboard read that folder without Full Access, but not write to it.
public struct AppearanceSettingsStore: Sendable {
  private let fileURL: URL

  public init(rootURL: URL) {
    fileURL = rootURL.appendingPathComponent("appearance-settings.json")
  }

  public init?(appGroup: String) {
    guard
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup)
    else { return nil }
    self.init(rootURL: container)
  }

  /// Follows the iPhone when nothing was chosen yet or the file cannot be read.
  public func read() -> AppearanceSettings {
    guard let data = try? Data(contentsOf: fileURL),
      let settings = try? JSONDecoder().decode(AppearanceSettings.self, from: data)
    else { return AppearanceSettings() }
    return settings
  }

  public func write(_ settings: AppearanceSettings) throws {
    try DurableFileIO.writeJSONAtomically(
      settings, to: fileURL, tempPrefix: "appearance-settings")
  }
}
