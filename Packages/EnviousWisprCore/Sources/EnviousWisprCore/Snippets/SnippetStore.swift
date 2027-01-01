import Foundation

public enum SnippetValidationError: Error, Equatable, Sendable {
  case triggerEmpty
  case expansionEmpty
  case duplicateTrigger(existing: String)
  case keywordNotOneWord
}

public enum SnippetStoreError: Error, Equatable, Sendable {
  case unreadable
  case unsupportedVersion(Int)
  case busy
  case snippetNotFound(UUID)
  case libraryLimitReached
}

public enum SnippetStoreReadState: Equatable, Sendable {
  case missing
  case loaded(SnippetVocabulary)
  case unreadable
  case unsupportedVersion(Int)
}

public struct SnippetImportResult: Equatable, Sendable {
  public let added: Int
  public let updated: Int
  public let skipped: Int

  public init(added: Int, updated: Int, skipped: Int) {
    self.added = added
    self.updated = updated
    self.skipped = skipped
  }
}

private struct StoredVersionEnvelope: Decodable {
  let version: Int
}

private struct StoredSnippetsFile: Codable, Sendable {
  static let currentVersion = 1

  var version: Int
  var keyword: String
  var snippets: [Snippet]

  init(
    version: Int = Self.currentVersion,
    keyword: String = SnippetVocabulary.defaultKeyword,
    snippets: [Snippet] = []
  ) {
    self.version = version
    self.keyword = keyword
    self.snippets = snippets
  }
}

/// App Group JSON store for snippets using `version: 1` compatibility with Mac and Android.
public final class SnippetStore: Sendable {
  public static let maxSnippets = 5_000
  public static let maxFileBytes = 8 * 1024 * 1024

  private static let lockActivityReason = "EnviousWisprCore.SnippetStore.lock"
  private static let fileName = "snippets.json"

  public let fileURL: URL
  public let lockTimeout: TimeInterval

  private let expiringActivityRunner: ExpiringActivityRunner
  private let now: @Sendable () -> Date

  public init(
    fileURL: URL,
    lockTimeout: TimeInterval = 1.0,
    now: @escaping @Sendable () -> Date = Date.init
  ) {
    self.fileURL = fileURL
    self.lockTimeout = lockTimeout
    self.expiringActivityRunner = DurableFileIO.defaultExpiringActivityRunner
    self.now = now
  }

  public convenience init(
    rootURL: URL,
    lockTimeout: TimeInterval = 1.0,
    now: @escaping @Sendable () -> Date = Date.init
  ) {
    self.init(
      fileURL: rootURL.appendingPathComponent(Self.fileName),
      lockTimeout: lockTimeout,
      now: now
    )
  }

  public convenience init?(
    appGroup: String,
    lockTimeout: TimeInterval = 1.0,
    now: @escaping @Sendable () -> Date = Date.init
  ) {
    let trimmedGroup = appGroup.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedGroup.isEmpty,
      let containerURL = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: trimmedGroup
      )
    else {
      return nil
    }
    let directory = containerURL.appendingPathComponent("Snippets", isDirectory: true)
    self.init(rootURL: directory, lockTimeout: lockTimeout, now: now)
  }

  package init(
    fileURL: URL,
    lockTimeout: TimeInterval = 1.0,
    expiringActivityRunner: @escaping ExpiringActivityRunner,
    now: @escaping @Sendable () -> Date = Date.init
  ) {
    self.fileURL = fileURL
    self.lockTimeout = lockTimeout
    self.expiringActivityRunner = expiringActivityRunner
    self.now = now
  }

  // MARK: - Lock-free Reads (Keyboard Extension Safe)

  public func readState(maxBytes: Int? = nil) -> SnippetStoreReadState {
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      return .missing
    }

    if let maxBytes,
      let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
      let fileSize = attributes[.size] as? Int,
      fileSize > maxBytes
    {
      return .unreadable
    }

    let data: Data
    do {
      data = try Data(contentsOf: fileURL)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return .missing
    } catch let error as NSError
      where error.domain == NSPOSIXErrorDomain && error.code == ENOENT
    {
      return .missing
    } catch {
      return .unreadable
    }

    let decoder = JSONDecoder()
    guard let envelope = try? decoder.decode(StoredVersionEnvelope.self, from: data) else {
      return .unreadable
    }
    if envelope.version > StoredSnippetsFile.currentVersion {
      return .unsupportedVersion(envelope.version)
    }
    guard envelope.version == StoredSnippetsFile.currentVersion else {
      return .unreadable
    }

    guard let file = try? decoder.decode(StoredSnippetsFile.self, from: data) else {
      return .unreadable
    }
    let normalizedKeyword = SnippetText.normalize(file.keyword)
    let keyword =
      normalizedKeyword.isEmpty ? SnippetVocabulary.defaultKeyword : normalizedKeyword
    return .loaded(SnippetVocabulary(snippets: file.snippets, keyword: keyword))
  }

  public func readVocabulary(maxBytes: Int? = nil) throws -> SnippetVocabulary {
    switch readState(maxBytes: maxBytes) {
    case .missing:
      return .empty
    case .loaded(let vocabulary):
      return vocabulary
    case .unreadable:
      throw SnippetStoreError.unreadable
    case .unsupportedVersion(let version):
      throw SnippetStoreError.unsupportedVersion(version)
    }
  }

  public static func vocabulary(in appGroup: String) -> SnippetVocabulary {
    guard let store = SnippetStore(appGroup: appGroup) else {
      return .empty
    }
    return vocabulary(using: store)
  }

  package static func vocabulary(using store: SnippetStore) -> SnippetVocabulary {
    (try? store.readVocabulary(maxBytes: maxFileBytes)) ?? .empty
  }

  // MARK: - Locked App Mutations

  public func loadOrSeedStarters() throws -> SnippetVocabulary {
    try withFileLock { [self] in
      switch readState() {
      case .loaded(let vocabulary):
        return vocabulary
      case .unreadable:
        throw SnippetStoreError.unreadable
      case .unsupportedVersion(let version):
        throw SnippetStoreError.unsupportedVersion(version)
      case .missing:
        guard !hasCorruptedArchiveSibling() else {
          return SnippetVocabulary(snippets: [], keyword: SnippetVocabulary.defaultKeyword)
        }
        let seeded = StoredSnippetsFile(
          version: StoredSnippetsFile.currentVersion,
          keyword: SnippetVocabulary.defaultKeyword,
          snippets: SnippetStarters.all(createdAt: now())
        )
        try saveFile(seeded)
        return SnippetVocabulary(snippets: seeded.snippets, keyword: seeded.keyword)
      }
    }
  }

  public func add(trigger: String, expansion: String) throws -> Snippet {
    let trimmedTrigger = trigger.trimmingCharacters(in: .whitespacesAndNewlines)

    return try withFileLock { [self] in
      var file = try loadFileForMutation()
      let candidate = Snippet(
        id: UUID(),
        trigger: trimmedTrigger,
        expansion: expansion,
        createdAt: now()
      )
      try Self.validate(candidate, against: file.snippets)
      file.snippets.insert(candidate, at: 0)
      try saveFile(file)
      return candidate
    }
  }

  public func update(id: UUID, trigger: String, expansion: String) throws -> Snippet {
    let trimmedTrigger = trigger.trimmingCharacters(in: .whitespacesAndNewlines)

    return try withFileLock { [self] in
      var file = try loadFileForMutation()
      guard let index = file.snippets.firstIndex(where: { $0.id == id }) else {
        throw SnippetStoreError.snippetNotFound(id)
      }
      let existing = file.snippets[index]
      let updated = Snippet(
        id: existing.id,
        trigger: trimmedTrigger,
        expansion: expansion,
        createdAt: existing.createdAt
      )
      try Self.validate(updated, against: file.snippets)
      file.snippets[index] = updated
      try saveFile(file)
      return updated
    }
  }

  @discardableResult
  public func upsert(_ snippet: Snippet) throws -> SnippetVocabulary {
    let trimmed = Snippet(
      id: snippet.id,
      trigger: snippet.trigger.trimmingCharacters(in: .whitespacesAndNewlines),
      expansion: snippet.expansion,
      createdAt: snippet.createdAt
    )

    return try withFileLock { [self] in
      var file = try loadFileForMutation()
      try Self.validate(trimmed, against: file.snippets)
      if let index = file.snippets.firstIndex(where: { $0.id == trimmed.id }) {
        file.snippets[index] = trimmed
      } else {
        file.snippets.insert(trimmed, at: 0)
      }
      try saveFile(file)
      return SnippetVocabulary(snippets: file.snippets, keyword: file.keyword)
    }
  }

  @discardableResult
  public func remove(id: UUID) throws -> Bool {
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      return false
    }

    return try withFileLock { [self] in
      switch readState() {
      case .missing:
        return false
      case .unreadable:
        throw SnippetStoreError.unreadable
      case .unsupportedVersion(let version):
        throw SnippetStoreError.unsupportedVersion(version)
      case .loaded(let vocabulary):
        guard let index = vocabulary.snippets.firstIndex(where: { $0.id == id }) else {
          return false
        }
        var snippets = vocabulary.snippets
        snippets.remove(at: index)
        try saveFile(
          StoredSnippetsFile(keyword: vocabulary.keyword, snippets: snippets),
          enforcingLimits: false
        )
        return true
      }
    }
  }

  public enum DuplicatePolicy: String, CaseIterable, Sendable {
    case skipExisting
    case replaceExisting
  }

  public func importSnippets(
    _ entries: [SnippetTransferEntry],
    policy: DuplicatePolicy = .skipExisting
  ) throws -> SnippetImportResult {
    try withFileLock { [self] in
      var file = try loadFileForMutation()
      var added = 0
      var updated = 0
      var skipped = 0
      var newSnippets: [Snippet] = []
      newSnippets.reserveCapacity(entries.count)
      var seenBatchKeys: Set<String> = []
      seenBatchKeys.reserveCapacity(entries.count)

      var existingIndexByKey: [String: Int] = [:]
      existingIndexByKey.reserveCapacity(file.snippets.count)
      for (index, snippet) in file.snippets.enumerated() {
        if let key = snippet.collisionKey, existingIndexByKey[key] == nil {
          existingIndexByKey[key] = index
        }
      }

      let timestamp = now()

      for entry in entries {
        let trimmedTrigger = entry.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = Snippet(
          id: UUID(),
          trigger: trimmedTrigger,
          expansion: entry.expansion,
          createdAt: timestamp
        )
        guard let key = candidate.collisionKey,
          !entry.expansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
          skipped += 1
          continue
        }
        guard seenBatchKeys.insert(key).inserted else {
          skipped += 1
          continue
        }

        if let existingIndex = existingIndexByKey[key] {
          switch policy {
          case .skipExisting:
            skipped += 1
          case .replaceExisting:
            let existing = file.snippets[existingIndex]
            file.snippets[existingIndex] = Snippet(
              id: existing.id,
              trigger: existing.trigger,
              expansion: entry.expansion,
              createdAt: existing.createdAt
            )
            updated += 1
          }
        } else {
          newSnippets.append(candidate)
          added += 1
          if file.snippets.count + newSnippets.count > Self.maxSnippets {
            throw SnippetStoreError.libraryLimitReached
          }
        }
      }

      if !newSnippets.isEmpty {
        file.snippets.insert(contentsOf: newSnippets, at: 0)
      }
      if added > 0 || updated > 0 {
        try saveFile(file)
      }
      return SnippetImportResult(added: added, updated: updated, skipped: skipped)
    }
  }

  @discardableResult
  public func setKeyword(_ keyword: String) throws -> SnippetVocabulary {
    try Self.validateKeyword(keyword)
    let cleaned = SnippetText.normalize(keyword)
    let nextKeyword = cleaned.isEmpty ? SnippetVocabulary.defaultKeyword : cleaned

    return try withFileLock { [self] in
      var file = try loadFileForMutation()
      file.keyword = nextKeyword
      try saveFile(file)
      return SnippetVocabulary(snippets: file.snippets, keyword: file.keyword)
    }
  }

  /// Explicit recovery only: moves an unreadable corrupt file aside without touching valid or
  /// newer-version files.
  @discardableResult
  public func quarantineCorruptedFile() throws -> URL? {
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      return nil
    }

    return try withFileLock { [self] in
      switch readState() {
      case .missing, .loaded, .unsupportedVersion:
        return nil
      case .unreadable:
        let backupURL = fileURL.deletingLastPathComponent().appendingPathComponent(
          "\(fileURL.lastPathComponent).corrupted-\(UUID().uuidString)"
        )
        try FileManager.default.moveItem(at: fileURL, to: backupURL)
        DurableFileIO.syncDirectoryBestEffort(fileURL.deletingLastPathComponent())
        return backupURL
      }
    }
  }

  // MARK: - Validation

  public static func validate(_ snippet: Snippet, against existing: [Snippet]) throws {
    guard !snippet.triggerTokens.isEmpty else {
      throw SnippetValidationError.triggerEmpty
    }
    guard !snippet.expansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw SnippetValidationError.expansionEmpty
    }
    if let collision = existing.first(where: { $0.id != snippet.id && $0.collidesWith(snippet) }) {
      throw SnippetValidationError.duplicateTrigger(existing: collision.trigger)
    }
  }

  public static func validateKeyword(_ keyword: String) throws {
    let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    let stripped =
      SnippetText.leading.isEmpty
      ? trimmed
      : stripOuterPunctuation(trimmed)
    let words = stripped.split(whereSeparator: \.isWhitespace)
    guard words.count <= 1 else {
      throw SnippetValidationError.keywordNotOneWord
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
        expiringActivityRunner: expiringActivityRunner,
        activityReason: Self.lockActivityReason,
        body
      )
    } catch DurableStorageError.busy {
      throw SnippetStoreError.busy
    }
  }

  private func loadFileForMutation() throws -> StoredSnippetsFile {
    switch readState() {
    case .missing:
      return StoredSnippetsFile()
    case .loaded(let vocabulary):
      return StoredSnippetsFile(keyword: vocabulary.keyword, snippets: vocabulary.snippets)
    case .unreadable:
      throw SnippetStoreError.unreadable
    case .unsupportedVersion(let version):
      throw SnippetStoreError.unsupportedVersion(version)
    }
  }

  private func saveFile(_ file: StoredSnippetsFile, enforcingLimits: Bool = true) throws {
    if enforcingLimits {
      guard file.snippets.count <= Self.maxSnippets else {
        throw SnippetStoreError.libraryLimitReached
      }
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(file)
    if enforcingLimits {
      guard data.count <= Self.maxFileBytes else {
        throw SnippetStoreError.libraryLimitReached
      }
    }
    try DurableFileIO.writeAtomically(
      data: data,
      to: fileURL,
      tempPrefix: ".\(Self.fileName)",
      fullSync: true
    )
  }

  private func hasCorruptedArchiveSibling() -> Bool {
    let directory = fileURL.deletingLastPathComponent()
    let siblings = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    return siblings.contains { $0.hasPrefix("\(Self.fileName).corrupted-") }
  }

  private static func stripOuterPunctuation(_ raw: String) -> String {
    var slice = Substring(raw)
    while let first = slice.first, SnippetText.leading.contains(first) || first.isWhitespace {
      slice = slice.dropFirst()
    }
    while let last = slice.last, SnippetText.trailing.contains(last) || last.isWhitespace {
      slice = slice.dropLast()
    }
    return String(slice)
  }
}
