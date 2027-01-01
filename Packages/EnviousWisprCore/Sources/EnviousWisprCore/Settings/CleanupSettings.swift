import Foundation

/// The switches on the app's Cleanup and AI polish page. Cleanup and spoken emoji are on until
/// the person turns them off; spoken punctuation and casual mode start off.
public struct CleanupSettings: Codable, Equatable, Sendable {
  public var isOn = true
  public var spokenPunctuation = false
  public var casualMode = false
  public var spokenEmoji = true

  public init(
    isOn: Bool = true,
    spokenPunctuation: Bool = false,
    casualMode: Bool = false,
    spokenEmoji: Bool = true
  ) {
    self.isOn = isOn
    self.spokenPunctuation = spokenPunctuation
    self.casualMode = casualMode
    self.spokenEmoji = spokenEmoji
  }

  /// A choice the file does not name keeps its starting value.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    isOn = try values.decodeIfPresent(Bool.self, forKey: .isOn) ?? true
    spokenPunctuation = try values.decodeIfPresent(Bool.self, forKey: .spokenPunctuation) ?? false
    casualMode = try values.decodeIfPresent(Bool.self, forKey: .casualMode) ?? false
    spokenEmoji = try values.decodeIfPresent(Bool.self, forKey: .spokenEmoji) ?? true
  }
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

  private var lockURL: URL {
    fileURL.deletingLastPathComponent().appendingPathComponent("\(fileURL.lastPathComponent).lock")
  }

  private func withFileLock<T: Sendable>(
    _ body: @escaping @Sendable () throws -> T
  ) throws -> T {
    try DurableFileIO.prepareDirectory(at: fileURL.deletingLastPathComponent())
    return try DurableFileIO.withExclusiveLock(lockURL: lockURL, body)
  }

  public func write(_ settings: CleanupSettings) throws {
    try withFileLock {
      try DurableFileIO.writeJSONAtomically(settings, to: fileURL, tempPrefix: "cleanup-settings")
    }
  }

  /// Saves one switch and leaves the others as they are saved now, whatever a page was showing.
  /// Gives back what is saved after.
  public func save(
    _ isOn: Bool, to key: WritableKeyPath<CleanupSettings, Bool>
  ) throws -> CleanupSettings {
    let apply: @Sendable (inout CleanupSettings) -> Void =
      switch key {
      case \.isOn: { $0.isOn = isOn }
      case \.spokenPunctuation: { $0.spokenPunctuation = isOn }
      case \.casualMode: { $0.casualMode = isOn }
      case \.spokenEmoji: { $0.spokenEmoji = isOn }
      default: { _ in }
      }
    return try withFileLock {
      var next = read()
      apply(&next)
      try DurableFileIO.writeJSONAtomically(next, to: fileURL, tempPrefix: "cleanup-settings")
      return next
    }
  }
}
