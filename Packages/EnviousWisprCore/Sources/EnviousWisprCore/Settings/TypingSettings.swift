import Foundation

/// The switches on the app's Typing page. Each one is on until the person turns it off, but key
/// vibration starts off, as on Apple's keyboard.
public struct TypingSettings: Codable, Equatable, Sendable {
  public var autocorrect = true
  public var automaticCapitals = true
  public var doubleSpacePeriod = true
  public var swipeTyping = true
  public var smartPunctuation = true
  public var keyVibration = false

  public init() {}

  /// A choice the file does not name is as it starts.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    autocorrect = try values.decodeIfPresent(Bool.self, forKey: .autocorrect) ?? true
    automaticCapitals = try values.decodeIfPresent(Bool.self, forKey: .automaticCapitals) ?? true
    doubleSpacePeriod = try values.decodeIfPresent(Bool.self, forKey: .doubleSpacePeriod) ?? true
    swipeTyping = try values.decodeIfPresent(Bool.self, forKey: .swipeTyping) ?? true
    smartPunctuation = try values.decodeIfPresent(Bool.self, forKey: .smartPunctuation) ?? true
    keyVibration = try values.decodeIfPresent(Bool.self, forKey: .keyVibration) ?? false
  }
}

/// The Typing page's choices, in a small file in the folder the app and the keyboard share. The app
/// writes it. iOS lets a keyboard read that folder without Full Access, but not write to it.
public struct TypingSettingsStore: Sendable {
  private let fileURL: URL

  public init(rootURL: URL) {
    fileURL = rootURL.appendingPathComponent("typing-settings.json")
  }

  public init?(appGroup: String) {
    guard
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup)
    else { return nil }
    self.init(rootURL: container)
  }

  /// As the switches start when nothing was chosen yet or the file can't be read.
  public func read() -> TypingSettings {
    guard let data = try? Data(contentsOf: fileURL),
      let settings = try? JSONDecoder().decode(TypingSettings.self, from: data)
    else { return TypingSettings() }
    return settings
  }

  public func write(_ settings: TypingSettings) throws {
    try DurableFileIO.writeJSONAtomically(settings, to: fileURL, tempPrefix: "typing-settings")
  }

  /// Saves one switch and leaves the others as they are saved now, whatever a page was showing.
  /// Gives back what is saved after.
  public func save(
    _ isOn: Bool, to key: WritableKeyPath<TypingSettings, Bool>
  ) throws -> TypingSettings {
    var next = read()
    next[keyPath: key] = isOn
    try write(next)
    return next
  }
}
