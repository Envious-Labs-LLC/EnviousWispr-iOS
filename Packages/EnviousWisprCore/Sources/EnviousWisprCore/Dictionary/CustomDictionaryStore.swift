import Foundation

public struct CustomWordRecord: Identifiable, Codable, Equatable, Hashable, Sendable {
  public let id: UUID
  public let word: String
  public let aliases: [String]
  public let caseSensitive: Bool
  public let strictness: CustomWordMatchStrictness?
  public let createdAt: Date
  public let updatedAt: Date
  /// True for a word learned from the person's own corrections. Absent for one they added.
  public let learned: Bool?

  public init(
    id: UUID = UUID(),
    word: String,
    aliases: [String] = [],
    caseSensitive: Bool = false,
    strictness: CustomWordMatchStrictness? = nil,
    createdAt: Date,
    updatedAt: Date,
    learned: Bool? = nil
  ) {
    self.id = id
    self.word = word
    self.aliases = aliases
    self.caseSensitive = caseSensitive
    self.strictness = strictness
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.learned = learned
  }

  public var cleanupEntry: CustomWordEntry {
    CustomWordEntry(
      word: word,
      aliases: aliases,
      caseSensitive: caseSensitive,
      minSimilarityOverride: strictness?.similarityOverride
    )
  }
}

public enum CustomDictionaryError: Error, Equatable, Sendable {
  case emptyWord
  case duplicateWord(String)
  case wordNotFound(UUID)
  case corruptedFile
  case busy
}

public enum QuickAddOutcome: Equatable, Sendable {
  case added(CustomWordRecord)
  case mergedAliases(CustomWordRecord)
  case alreadyPresent(CustomWordRecord)
}

public struct CustomWordsImportOutcome: Equatable, Sendable {
  public let result: CustomWordsImportResult
  public let createdWordIDs: [UUID]

  public init(result: CustomWordsImportResult, createdWordIDs: [UUID]) {
    self.result = result
    self.createdWordIDs = createdWordIDs
  }

  public var added: Int { result.added }
  public var skippedExisting: Int { result.skippedExisting }
}

private struct CustomDictionaryFile: Codable, Sendable {
  static let currentSchemaVersion = 1

  var schemaVersion: Int
  var words: [CustomWordRecord]

  init(schemaVersion: Int = Self.currentSchemaVersion, words: [CustomWordRecord] = []) {
    self.schemaVersion = schemaVersion
    self.words = words
  }
}

public final class CustomDictionaryStore: Sendable {
  private static let lockActivityReason = "EnviousWisprCore.CustomDictionaryStore.lock"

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
      fileURL: rootURL.appendingPathComponent("custom-words.json"),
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
    let directory = containerURL.appendingPathComponent("Dictionary", isDirectory: true)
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

  public func readRecords() throws -> [CustomWordRecord] {
    guard let file = try readFileIfPresent() else {
      return []
    }
    return Self.sortedRecords(file.words)
  }

  public func readCleanupEntries() throws -> [CustomWordEntry] {
    try readRecords().map(\.cleanupEntry)
  }

  // MARK: - Locked App Mutations

  public func add(
    word: String,
    aliases: [String] = [],
    caseSensitive: Bool = false,
    strictness: CustomWordMatchStrictness? = nil,
    learned: Bool? = nil
  ) throws -> CustomWordRecord {
    let normalized = try Self.normalize(word: word, aliases: aliases)

    return try withFileLock { [self] in
      var file = try loadFileForMutation()
      if let existing = file.words.first(where: {
        $0.word.lowercased() == normalized.canonicalLower
      }) {
        throw CustomDictionaryError.duplicateWord(existing.word)
      }

      let timestamp = now()
      let record = CustomWordRecord(
        id: UUID(),
        word: normalized.word,
        aliases: normalized.aliases,
        caseSensitive: caseSensitive,
        strictness: strictness,
        createdAt: timestamp,
        updatedAt: timestamp,
        learned: learned
      )
      file.words.append(record)
      try saveFile(file)
      return record
    }
  }

  public func upsert(
    word: String,
    aliases: [String] = [],
    caseSensitive: Bool = false,
    strictness: CustomWordMatchStrictness? = nil
  ) throws -> CustomWordRecord {
    let normalized = try Self.normalize(word: word, aliases: aliases)

    return try withFileLock { [self] in
      var file = try loadFileForMutation()
      let timestamp = now()
      let result: CustomWordRecord

      if let index = file.words.firstIndex(where: {
        $0.word.lowercased() == normalized.canonicalLower
      }) {
        let existing = file.words[index]
        let updated = CustomWordRecord(
          id: existing.id,
          word: normalized.word,
          aliases: normalized.aliases,
          caseSensitive: caseSensitive,
          strictness: strictness,
          createdAt: existing.createdAt,
          updatedAt: timestamp,
          learned: existing.learned
        )
        file.words[index] = updated
        result = updated
      } else {
        let created = CustomWordRecord(
          id: UUID(),
          word: normalized.word,
          aliases: normalized.aliases,
          caseSensitive: caseSensitive,
          strictness: strictness,
          createdAt: timestamp,
          updatedAt: timestamp
        )
        file.words.append(created)
        result = created
      }

      try saveFile(file)
      return result
    }
  }

  public func quickAdd(
    word: String,
    heardAs: [String] = [],
    caseSensitive: Bool = false
  ) throws -> QuickAddOutcome {
    let singleLineAliases = heardAs.map { alias in
      guard alias.contains(where: \.isNewline) else { return alias }
      return alias.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    let normalized = try Self.normalize(word: word, aliases: singleLineAliases)

    return try withFileLock { [self] in
      var file = try loadFileForMutation()
      let timestamp = now()

      if let index = file.words.firstIndex(where: {
        $0.word.lowercased() == normalized.canonicalLower
      }) {
        let existing = file.words[index]
        var seenAliases = Set(existing.aliases.map { $0.lowercased() })
        seenAliases.insert(existing.word.lowercased())

        var mergedAliases = existing.aliases
        for alias in normalized.aliases {
          if seenAliases.insert(alias.lowercased()).inserted {
            mergedAliases.append(alias)
          }
        }

        let nextCaseSensitive = existing.caseSensitive || caseSensitive
        guard mergedAliases != existing.aliases || nextCaseSensitive != existing.caseSensitive
        else {
          return .alreadyPresent(existing)
        }

        let updated = CustomWordRecord(
          id: existing.id,
          word: existing.word,
          aliases: mergedAliases,
          caseSensitive: nextCaseSensitive,
          strictness: existing.strictness,
          createdAt: existing.createdAt,
          updatedAt: timestamp,
          learned: existing.learned
        )
        file.words[index] = updated
        try saveFile(file)
        return .mergedAliases(updated)
      }

      let created = CustomWordRecord(
        id: UUID(),
        word: normalized.word,
        aliases: normalized.aliases,
        caseSensitive: caseSensitive,
        strictness: nil,
        createdAt: timestamp,
        updatedAt: timestamp,
        learned: nil
      )
      file.words.append(created)
      try saveFile(file)
      return .added(created)
    }
  }

  public func update(
    id: UUID,
    word: String,
    aliases: [String] = [],
    caseSensitive: Bool = false,
    strictness: CustomWordMatchStrictness?? = nil,
    preservingExternalAliasesSince baseAliases: [String]? = nil
  ) throws -> CustomWordRecord {
    let normalized = try Self.normalize(word: word, aliases: aliases)

    return try withFileLock { [self] in
      var file = try loadFileForMutation()
      guard let index = file.words.firstIndex(where: { $0.id == id }) else {
        throw CustomDictionaryError.wordNotFound(id)
      }
      if let collision = file.words.first(where: {
        $0.id != id && $0.word.lowercased() == normalized.canonicalLower
      }) {
        throw CustomDictionaryError.duplicateWord(collision.word)
      }

      let existing = file.words[index]
      let resolvedAliases: [String]
      let resolvedCaseSensitive: Bool
      if let baseAliases {
        let baseLower = Set(baseAliases.map { $0.lowercased() })
        var seen = Set([normalized.canonicalLower])
        seen.formUnion(normalized.aliases.map { $0.lowercased() })
        var merged = normalized.aliases
        for existingAlias in existing.aliases {
          let key = existingAlias.lowercased()
          if !baseLower.contains(key), seen.insert(key).inserted {
            merged.append(existingAlias)
          }
        }
        resolvedAliases = merged
        resolvedCaseSensitive = caseSensitive || existing.caseSensitive
      } else {
        resolvedAliases = normalized.aliases
        resolvedCaseSensitive = caseSensitive
      }
      let resolvedStrictness = strictness ?? existing.strictness
      let updated = CustomWordRecord(
        id: existing.id,
        word: normalized.word,
        aliases: resolvedAliases,
        caseSensitive: resolvedCaseSensitive,
        strictness: resolvedStrictness,
        createdAt: existing.createdAt,
        updatedAt: now(),
        learned: existing.learned
      )
      file.words[index] = updated
      try saveFile(file)
      return updated
    }
  }

  public func importRecords(_ entries: [CustomWordsTransferEntry]) throws -> CustomWordsImportResult
  {
    try importRecordsReturningIDs(entries).result
  }

  public func importRecordsReturningIDs(
    _ entries: [CustomWordsTransferEntry]
  ) throws -> CustomWordsImportOutcome {
    guard !entries.isEmpty else {
      return CustomWordsImportOutcome(
        result: CustomWordsImportResult(added: 0, skippedExisting: 0),
        createdWordIDs: []
      )
    }

    return try withFileLock { [self] in
      var file = try loadFileForMutation()
      var existingKeys = Set(file.words.map { $0.word.lowercased() })
      var added = 0
      var skippedExisting = 0
      var createdWordIDs: [UUID] = []
      let timestamp = now()

      for entry in entries {
        guard let normalized = try? Self.normalize(word: entry.word, aliases: entry.aliases) else {
          continue
        }
        guard existingKeys.insert(normalized.canonicalLower).inserted else {
          skippedExisting += 1
          continue
        }
        let record = CustomWordRecord(
          id: UUID(),
          word: normalized.word,
          aliases: normalized.aliases,
          caseSensitive: entry.caseSensitive,
          strictness: entry.strictness,
          createdAt: timestamp,
          updatedAt: timestamp,
          learned: false
        )
        file.words.append(record)
        createdWordIDs.append(record.id)
        added += 1
      }

      if added > 0 {
        try saveFile(file)
      }
      return CustomWordsImportOutcome(
        result: CustomWordsImportResult(added: added, skippedExisting: skippedExisting),
        createdWordIDs: createdWordIDs
      )
    }
  }

  @discardableResult
  public func remove(id: UUID) throws -> Bool {
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      return false
    }

    return try withFileLock { [self] in
      guard let loaded = try readFileIfPresent() else {
        return false
      }
      var file = loaded
      guard let index = file.words.firstIndex(where: { $0.id == id }) else {
        return false
      }
      file.words.remove(at: index)
      try saveFile(file)
      return true
    }
  }

  @discardableResult
  public func removeMany(ids: Set<UUID>) throws -> Int {
    guard !ids.isEmpty, FileManager.default.fileExists(atPath: fileURL.path) else {
      return 0
    }

    return try withFileLock { [self] in
      guard var file = try readFileIfPresent() else {
        return 0
      }
      let originalCount = file.words.count
      file.words.removeAll { ids.contains($0.id) }
      let removedCount = originalCount - file.words.count
      guard removedCount > 0 else {
        return 0
      }
      try saveFile(file)
      return removedCount
    }
  }

  @discardableResult
  public func quarantineCorruptedFile() throws -> URL? {
    let fileManager = FileManager.default
    guard fileManager.fileExists(atPath: fileURL.path) else {
      return nil
    }

    return try withFileLock { [self] in
      do {
        _ = try readFileIfPresent()
        return nil
      } catch CustomDictionaryError.corruptedFile {
        let backupURL = fileURL.deletingLastPathComponent().appendingPathComponent(
          "\(fileURL.lastPathComponent).corrupted-\(UUID().uuidString)"
        )
        try FileManager.default.moveItem(at: fileURL, to: backupURL)
        DurableFileIO.syncDirectoryBestEffort(fileURL.deletingLastPathComponent())
        return backupURL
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
        expiringActivityRunner: expiringActivityRunner,
        activityReason: Self.lockActivityReason,
        body
      )
    } catch DurableStorageError.busy {
      throw CustomDictionaryError.busy
    }
  }

  private func readFileIfPresent() throws -> CustomDictionaryFile? {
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
      throw CustomDictionaryError.corruptedFile
    }

    do {
      let decoded = try JSONDecoder().decode(CustomDictionaryFile.self, from: data)
      guard decoded.schemaVersion == CustomDictionaryFile.currentSchemaVersion else {
        throw CustomDictionaryError.corruptedFile
      }
      return decoded
    } catch let error as CustomDictionaryError {
      throw error
    } catch {
      throw CustomDictionaryError.corruptedFile
    }
  }

  private func loadFileForMutation() throws -> CustomDictionaryFile {
    try readFileIfPresent() ?? CustomDictionaryFile()
  }

  private func saveFile(_ file: CustomDictionaryFile) throws {
    var sorted = file
    sorted.words = Self.sortedRecords(sorted.words)
    try DurableFileIO.writeJSONAtomically(
      sorted,
      to: fileURL,
      tempPrefix: ".\(fileURL.lastPathComponent)"
    )
  }

  private static func normalize(
    word: String,
    aliases: [String]
  ) throws -> (word: String, canonicalLower: String, aliases: [String]) {
    let trimmedWord = word.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedWord.isEmpty else {
      throw CustomDictionaryError.emptyWord
    }
    let canonicalLower = trimmedWord.lowercased()

    var seen: Set<String> = [canonicalLower]
    var cleanedAliases: [String] = []
    for alias in aliases {
      let trimmedAlias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmedAlias.isEmpty else { continue }
      let aliasLower = trimmedAlias.lowercased()
      guard seen.insert(aliasLower).inserted else { continue }
      cleanedAliases.append(trimmedAlias)
    }

    return (word: trimmedWord, canonicalLower: canonicalLower, aliases: cleanedAliases)
  }

  private static func sortedRecords(_ records: [CustomWordRecord]) -> [CustomWordRecord] {
    records.sorted { lhs, rhs in
      let order = lhs.word.localizedCaseInsensitiveCompare(rhs.word)
      if order != .orderedSame {
        return order == .orderedAscending
      }
      return lhs.id.uuidString < rhs.id.uuidString
    }
  }
}
