import Foundation

/// App-private incremental sync state tracking opaque contact identifiers and dictionary word UUIDs.
/// Never stores contact name strings.
public struct ContactsSyncState: Codable, Equatable, Sendable {
  public static let currentVersion = 1

  public var version: Int
  public var lastSyncedAt: Date?
  public var syncedContactIDs: [String]
  public var syncedWordIDs: [UUID]

  public init(
    version: Int = Self.currentVersion,
    lastSyncedAt: Date? = nil,
    syncedContactIDs: [String] = [],
    syncedWordIDs: [UUID] = []
  ) {
    self.version = version
    self.lastSyncedAt = lastSyncedAt
    self.syncedContactIDs = syncedContactIDs
    self.syncedWordIDs = syncedWordIDs
  }
}

public enum ContactsSyncStateError: Error, Equatable, Sendable {
  case corruptedFile
  case busy
}

/// Persists `ContactsSyncState` in app-private `Application Support/EnviousWispr/contacts-sync-state.json`
/// via `DurableFileIO` (`0o700` dir / `0o600` file).
public final class ContactsSyncStateStore: Sendable {
  private static let lockActivityReason = "EnviousWisprCore.ContactsSyncStateStore.lock"

  public let fileURL: URL
  public let lockTimeout: TimeInterval

  public init(fileURL: URL, lockTimeout: TimeInterval = 1.0) {
    self.fileURL = fileURL
    self.lockTimeout = lockTimeout
  }

  public convenience init(rootURL: URL, lockTimeout: TimeInterval = 1.0) {
    self.init(
      fileURL: rootURL.appendingPathComponent("contacts-sync-state.json"),
      lockTimeout: lockTimeout
    )
  }

  /// Resolves `<App Container>/Library/Application Support/EnviousWispr/contacts-sync-state.json`.
  public static func appPrivate(
    fileManager: FileManager = .default,
    lockTimeout: TimeInterval = 1.0
  ) -> ContactsSyncStateStore? {
    guard
      let appSupport = fileManager.urls(
        for: .applicationSupportDirectory,
        in: .userDomainMask
      ).first
    else {
      return nil
    }
    let directory = appSupport.appendingPathComponent("EnviousWispr", isDirectory: true)
    return ContactsSyncStateStore(rootURL: directory, lockTimeout: lockTimeout)
  }

  public func read() throws -> ContactsSyncState {
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      return ContactsSyncState()
    }
    return try withFileLock { [fileURL] in
      try Self.readFileIfPresent(at: fileURL) ?? ContactsSyncState()
    }
  }

  public func write(_ state: ContactsSyncState) throws {
    let normalized = Self.normalized(state)
    try withFileLock { [fileURL] in
      try Self.saveState(normalized, to: fileURL)
    }
  }

  @discardableResult
  public func recordSync(
    contactIDs: [String],
    wordIDs: [UUID],
    syncedAt: Date = Date()
  ) throws -> ContactsSyncState {
    try withFileLock { [fileURL] in
      var current = try Self.readFileIfPresent(at: fileURL) ?? ContactsSyncState()

      var seenContacts = Set(current.syncedContactIDs)
      for id in contactIDs where !id.isEmpty {
        if seenContacts.insert(id).inserted {
          current.syncedContactIDs.append(id)
        }
      }

      var seenWords = Set(current.syncedWordIDs)
      for id in wordIDs {
        if seenWords.insert(id).inserted {
          current.syncedWordIDs.append(id)
        }
      }

      current.version = ContactsSyncState.currentVersion
      current.lastSyncedAt = syncedAt
      try Self.saveState(current, to: fileURL)
      return current
    }
  }

  public func clear() throws {
    let directory = fileURL.deletingLastPathComponent()
    guard FileManager.default.fileExists(atPath: directory.path) else {
      return
    }
    try withFileLock { [fileURL] in
      if FileManager.default.fileExists(atPath: fileURL.path) {
        try FileManager.default.removeItem(at: fileURL)
        DurableFileIO.syncDirectoryBestEffort(fileURL.deletingLastPathComponent())
      }
    }
  }

  // MARK: - Private Helpers

  private var lockURL: URL {
    fileURL.deletingLastPathComponent().appendingPathComponent("\(fileURL.lastPathComponent).lock")
  }

  private func withFileLock<T: Sendable>(
    _ body: @escaping @Sendable () throws -> T
  ) throws -> T {
    try DurableFileIO.prepareDirectory(at: fileURL.deletingLastPathComponent())
    do {
      return try DurableFileIO.withExclusiveLock(
        lockURL: lockURL,
        timeout: lockTimeout,
        activityReason: Self.lockActivityReason,
        body
      )
    } catch DurableStorageError.busy {
      throw ContactsSyncStateError.busy
    }
  }

  private static func readFileIfPresent(at fileURL: URL) throws -> ContactsSyncState? {
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      return nil
    }
    let data: Data
    do {
      data = try Data(contentsOf: fileURL)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return nil
    } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == ENOENT {
      return nil
    } catch {
      throw ContactsSyncStateError.corruptedFile
    }

    do {
      let decoded = try makeDecoder().decode(ContactsSyncState.self, from: data)
      guard decoded.version == ContactsSyncState.currentVersion else {
        throw ContactsSyncStateError.corruptedFile
      }
      return normalized(decoded)
    } catch let error as ContactsSyncStateError {
      throw error
    } catch {
      throw ContactsSyncStateError.corruptedFile
    }
  }

  private static func saveState(_ state: ContactsSyncState, to fileURL: URL) throws {
    try DurableFileIO.prepareDirectory(at: fileURL.deletingLastPathComponent())
    let data = try makeEncoder().encode(state)
    try DurableFileIO.writeAtomically(
      data: data,
      to: fileURL,
      tempPrefix: ".\(fileURL.lastPathComponent)",
      fullSync: true
    )
  }

  private static func normalized(_ state: ContactsSyncState) -> ContactsSyncState {
    var seenContacts = Set<String>()
    var dedupedContacts: [String] = []
    for id in state.syncedContactIDs where !id.isEmpty {
      if seenContacts.insert(id).inserted {
        dedupedContacts.append(id)
      }
    }

    var seenWords = Set<UUID>()
    var dedupedWords: [UUID] = []
    for id in state.syncedWordIDs {
      if seenWords.insert(id).inserted {
        dedupedWords.append(id)
      }
    }

    return ContactsSyncState(
      version: ContactsSyncState.currentVersion,
      lastSyncedAt: state.lastSyncedAt,
      syncedContactIDs: dedupedContacts,
      syncedWordIDs: dedupedWords
    )
  }

  private static func makeEncoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    return encoder
  }

  private static func makeDecoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }
}
