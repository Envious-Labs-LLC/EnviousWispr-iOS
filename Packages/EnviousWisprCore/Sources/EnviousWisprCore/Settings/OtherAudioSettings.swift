import Foundation

/// What happens to other audio playing on this iPhone during an in-app, Action button, or widget
/// dictation.
public enum OtherAudioMode: String, Codable, CaseIterable, Sendable {
  case pause
  case duck
  case mix
}

/// The other-audio choice on the app's Settings page. Defaults to pausing other audio.
public struct OtherAudioSettings: Codable, Equatable, Sendable {
  public var mode: OtherAudioMode = .pause

  public init(mode: OtherAudioMode = .pause) {
    self.mode = mode
  }

  private enum CodingKeys: String, CodingKey {
    case mode
  }

  /// An unknown or missing choice reads as pausing other audio.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    if let raw = try? values.decodeIfPresent(String.self, forKey: .mode),
      let decoded = OtherAudioMode(rawValue: raw)
    {
      mode = decoded
    } else {
      mode = .pause
    }
  }
}

/// The other-audio choice, in a small file in the folder the app and the keyboard share.
public struct OtherAudioSettingsStore: Sendable {
  private let fileURL: URL

  public init(rootURL: URL) {
    fileURL = rootURL.appendingPathComponent("other-audio-settings.json")
  }

  public init?(appGroup: String) {
    guard
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup)
    else { return nil }
    self.init(rootURL: container)
  }

  /// Pauses other audio when nothing was chosen yet or the file cannot be read.
  public func read() -> OtherAudioSettings {
    guard let data = try? Data(contentsOf: fileURL),
      let settings = try? JSONDecoder().decode(OtherAudioSettings.self, from: data)
    else { return OtherAudioSettings() }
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

  public func write(_ settings: OtherAudioSettings) throws {
    try withFileLock {
      try DurableFileIO.writeJSONAtomically(
        settings, to: fileURL, tempPrefix: "other-audio-settings")
    }
  }

  public func save(_ mode: OtherAudioMode) throws -> OtherAudioSettings {
    try withFileLock {
      let next = OtherAudioSettings(mode: mode)
      try DurableFileIO.writeJSONAtomically(
        next, to: fileURL, tempPrefix: "other-audio-settings")
      return next
    }
  }
}
