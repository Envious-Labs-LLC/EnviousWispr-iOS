import Foundation

/// Which bundled vocabulary packs the person has turned on. All packs start off.
public struct VocabularyPackSettings: Codable, Equatable, Sendable {
  public var enabled: Set<VocabularyPackID>

  public init(enabled: Set<VocabularyPackID> = []) {
    self.enabled = enabled
  }

  public func isEnabled(_ id: VocabularyPackID) -> Bool {
    enabled.contains(id)
  }

  private enum CodingKeys: String, CodingKey {
    case enabled
  }

  /// Unknown pack names are ignored; unreadable files start with all packs off.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    let rawIDs = (try? values.decodeIfPresent([String].self, forKey: .enabled)) ?? []
    self.enabled = Set(rawIDs.compactMap(VocabularyPackID.init(rawValue:)))
  }

  public func encode(to encoder: any Encoder) throws {
    var values = encoder.container(keyedBy: CodingKeys.self)
    try values.encode(enabled.map(\.rawValue).sorted(), forKey: .enabled)
  }
}

/// Persists enabled vocabulary packs in the shared App Group so both the app and keyboard
/// read the latest choice without Full Access.
public struct VocabularyPackSettingsStore: Sendable {
  private static let lockActivityReason = "EnviousWisprCore.VocabularyPackSettingsStore.lock"

  private let fileURL: URL

  public init(rootURL: URL) {
    fileURL = rootURL.appendingPathComponent("vocabulary-packs.json")
  }

  public init?(appGroup: String) {
    let trimmed = appGroup.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: trimmed
      )
    else {
      return nil
    }
    self.init(rootURL: container)
  }

  /// All packs off when nothing was saved yet or the file cannot be read.
  public func read() -> VocabularyPackSettings {
    guard let data = try? Data(contentsOf: fileURL),
      let settings = try? JSONDecoder().decode(VocabularyPackSettings.self, from: data)
    else {
      return VocabularyPackSettings()
    }
    return settings
  }

  private var lockURL: URL {
    fileURL.deletingLastPathComponent().appendingPathComponent("\(fileURL.lastPathComponent).lock")
  }

  private func withFileLock<T: Sendable>(
    _ body: @escaping @Sendable () throws -> T
  ) throws -> T {
    try DurableFileIO.prepareDirectory(at: fileURL.deletingLastPathComponent())
    return try DurableFileIO.withExclusiveLock(
      lockURL: lockURL,
      activityReason: Self.lockActivityReason,
      body
    )
  }

  public func write(_ settings: VocabularyPackSettings) throws {
    try withFileLock {
      try DurableFileIO.writeJSONAtomically(
        settings,
        to: fileURL,
        tempPrefix: "vocabulary-packs"
      )
    }
  }

  @discardableResult
  public func setEnabled(_ id: VocabularyPackID, isOn: Bool) throws -> VocabularyPackSettings {
    try withFileLock {
      var next = read()
      if isOn {
        next.enabled.insert(id)
      } else {
        next.enabled.remove(id)
      }
      try DurableFileIO.writeJSONAtomically(
        next,
        to: fileURL,
        tempPrefix: "vocabulary-packs"
      )
      return next
    }
  }

  /// Returns entries only for currently enabled packs. Does not decode anything when all packs are off.
  public func enabledPackWords(
    using store: VocabularyPackStore = VocabularyPackStore()
  ) -> [CustomWordEntry] {
    let enabled = read().enabled
    guard !enabled.isEmpty else { return [] }
    return store.entries(for: enabled)
  }
}
