import Foundation

public final class DictationStore: Sendable {
  public let rootURL: URL
  public let staleAfter: TimeInterval
  public let retentionInterval: TimeInterval
  public let lockTimeout: TimeInterval

  private let expiringActivityRunner: ExpiringActivityRunner
  private let now: @Sendable () -> Date

  package var currentDate: Date {
    now()
  }

  public init(
    rootURL: URL,
    staleAfter: TimeInterval = 10,
    retentionInterval: TimeInterval = 7 * 86_400,
    lockTimeout: TimeInterval = 1.0,
    now: @escaping @Sendable () -> Date = Date.init
  ) {
    self.rootURL = rootURL
    self.staleAfter = staleAfter
    self.retentionInterval = retentionInterval
    self.lockTimeout = lockTimeout
    self.expiringActivityRunner = DurableFileIO.defaultExpiringActivityRunner
    self.now = now

    try? ensureBaseDirectories()
  }

  package init(
    rootURL: URL,
    staleAfter: TimeInterval = 10,
    retentionInterval: TimeInterval = 7 * 86_400,
    lockTimeout: TimeInterval = 1.0,
    expiringActivityRunner: @escaping ExpiringActivityRunner,
    now: @escaping @Sendable () -> Date = Date.init
  ) {
    self.rootURL = rootURL
    self.staleAfter = staleAfter
    self.retentionInterval = retentionInterval
    self.lockTimeout = lockTimeout
    self.expiringActivityRunner = expiringActivityRunner
    self.now = now

    try? ensureBaseDirectories()
  }

  // MARK: - Lifecycle & Audio

  public func begin(owner: DictationOwner, language: String) throws -> DictationClaim {
    try ensureBaseDirectories()

    let id = UUID()
    let currentNow = now()
    let record = DictationRecord(
      schemaVersion: DictationRecord.currentSchemaVersion,
      id: id,
      createdAt: currentNow,
      updatedAt: currentNow,
      heartbeatAt: currentNow,
      owner: owner,
      claimNumber: 1,
      state: .recording,
      language: language,
      rawText: nil,
      finalText: nil,
      failureReason: nil,
      audioByteCount: 0
    )

    try withRecordLock(id: id) { [self] in
      do {
        try writeRecord(record)
      } catch {
        try? FileManager.default.removeItem(at: lockURL(for: id))
        throw error
      }
    }

    return DictationClaim(recordID: id, owner: owner, claimNumber: 1)
  }

  public func appendAudio(_ pcm16kMono: Data, claim: DictationClaim) throws {
    try ensureBaseDirectories()

    if pcm16kMono.isEmpty {
      try mutateRecord(claim: claim) { [self] record in
        try validateAppendableAudio(record, claim: claim)
        let currentNow = now()
        record.heartbeatAt = currentNow
        record.updatedAt = currentNow
      }
      return
    }

    let recURL = recordURL(for: claim.recordID)
    guard FileManager.default.fileExists(atPath: recURL.path) else {
      throw DictationStoreError.recordNotFound(claim.recordID)
    }

    guard pcm16kMono.count % 2 == 0 else {
      // Validate claim/state ordering when possible before rejecting odd byte count.
      try withRecordLock(id: claim.recordID) { [self] in
        let record = try loadExistingRecordCleaningOrphanLock(id: claim.recordID)
        try validateAppendableAudio(record, claim: claim)
      }
      throw DictationStoreError.invalidAudioData(byteCount: pcm16kMono.count)
    }

    // Pre-validate claim & state before creating audio/<id>/ or writing any temp file.
    let preflightRecord = try loadExistingRecord(id: claim.recordID)
    try validateAppendableAudio(preflightRecord, claim: claim)

    let audioDir = audioDirectoryURL(for: claim.recordID)
    try DurableFileIO.prepareDirectory(at: audioDir)
    let tmpPieceURL = try DurableFileIO.writeTempFile(
      data: pcm16kMono,
      in: audioDir,
      tempPrefix: ".piece",
      fullSync: false
    )

    do {
      try withRecordLock(id: claim.recordID) { [self] in
        var committedPieceURL: URL?
        do {
          var record = try loadExistingRecordCleaningOrphanLock(id: claim.recordID)
          try validateAppendableAudio(record, claim: claim)

          // Ensure audioDir still exists (e.g. if a concurrent operation altered it).
          try DurableFileIO.prepareDirectory(at: audioDir)
          let nextIndex = try maxAudioPieceIndex(in: audioDir) + 1
          let destinationURL = audioDir.appendingPathComponent(
            formatPieceFilename(index: nextIndex))
          try DurableFileIO.renameTempFile(
            tmpPieceURL,
            to: destinationURL,
            fullSyncDirectory: false
          )
          committedPieceURL = destinationURL

          let currentNow = now()
          record.audioByteCount += pcm16kMono.count
          record.heartbeatAt = currentNow
          record.updatedAt = currentNow
          try writeRecord(record)
        } catch {
          try? FileManager.default.removeItem(at: tmpPieceURL)
          if let committedPieceURL {
            try? FileManager.default.removeItem(at: committedPieceURL)
          }
          if let contents = try? FileManager.default.contentsOfDirectory(atPath: audioDir.path),
            contents.isEmpty
          {
            try? FileManager.default.removeItem(at: audioDir)
          }
          throw error
        }
      }
    } catch {
      try? FileManager.default.removeItem(at: tmpPieceURL)
      if let contents = try? FileManager.default.contentsOfDirectory(atPath: audioDir.path),
        contents.isEmpty
      {
        try? FileManager.default.removeItem(at: audioDir)
      }
      throw error
    }
  }

  public func heartbeat(claim: DictationClaim) throws {
    try mutateRecord(claim: claim) { [self] record in
      switch record.state {
      case .recording, .captured, .delivering:
        let currentNow = now()
        record.heartbeatAt = currentNow
        record.updatedAt = currentNow
      case .ready, .delivered, .failed:
        throw DictationStoreError.invalidStateTransition(
          recordID: record.id,
          from: record.state,
          operation: "heartbeat"
        )
      }
    }
  }

  public func finishCapture(claim: DictationClaim) throws {
    try mutateRecord(claim: claim) { [self] record in
      guard record.state == .recording else {
        throw DictationStoreError.invalidStateTransition(
          recordID: record.id,
          from: record.state,
          operation: "finishCapture"
        )
      }
      let currentNow = now()
      record.state = .captured
      record.heartbeatAt = currentNow
      record.updatedAt = currentNow
    }
  }

  public func saveText(raw: String, final: String, claim: DictationClaim) throws {
    try mutateRecord(claim: claim) { [self] record in
      switch record.state {
      case .captured, .failed, .ready:
        let currentNow = now()
        record.state = .ready
        record.rawText = raw
        record.finalText = final
        record.failureReason = nil
        record.heartbeatAt = currentNow
        record.updatedAt = currentNow
      case .recording, .delivering, .delivered:
        throw DictationStoreError.invalidStateTransition(
          recordID: record.id,
          from: record.state,
          operation: "saveText"
        )
      }
    }
  }

  public func updateFinalText(_ final: String, claim: DictationClaim) throws {
    try mutateRecord(claim: claim) { [self] record in
      switch record.state {
      case .ready, .delivered:
        record.finalText = final
        record.updatedAt = now()
      case .recording, .captured, .delivering, .failed:
        throw DictationStoreError.invalidStateTransition(
          recordID: record.id,
          from: record.state,
          operation: "updateFinalText"
        )
      }
    }
  }

  public func beginDelivery(claim: DictationClaim) throws {
    try mutateRecord(claim: claim) { [self] record in
      guard record.state == .ready else {
        throw DictationStoreError.invalidStateTransition(
          recordID: record.id,
          from: record.state,
          operation: "beginDelivery"
        )
      }
      let currentNow = now()
      record.state = .delivering
      record.heartbeatAt = currentNow
      record.updatedAt = currentNow
    }
  }

  public func finishDelivery(claim: DictationClaim) throws {
    try finishDeliveryLocked(
      claim: claim,
      allowedStates: [.delivering, .ready],
      operation: "finishDelivery"
    )
  }

  public func finishDelivery(claim: DictationClaim, raw: String, final: String) throws {
    try finishDeliveryLocked(
      claim: claim,
      allowedStates: [.captured, .failed, .ready],
      operation: "finishDelivery(claim:raw:final:)"
    ) { record in
      record.rawText = raw
      record.finalText = final
      record.failureReason = nil
    }
  }

  package func commitRepolish(
    _ final: String,
    expected: DictationRecord,
    owner: DictationOwner
  ) throws -> DictationRecord {
    guard FileManager.default.fileExists(atPath: recordURL(for: expected.id).path) else {
      throw DictationStoreError.recordNotFound(expected.id)
    }

    return try withRecordLock(id: expected.id) { [self] in
      var record = try loadExistingRecordCleaningOrphanLock(id: expected.id)
      guard record == expected else {
        throw DictationHistoryError.recordChanged(expected.id)
      }

      record.owner = owner
      record.claimNumber += 1
      let timestamp = now()
      record.heartbeatAt = timestamp
      record.updatedAt = timestamp
      record.finalText = final
      try writeRecord(record)
      return record
    }
  }

  private func finishDeliveryLocked(
    claim: DictationClaim,
    allowedStates: Set<DictationState>,
    operation: String,
    extraMutation: (@Sendable (inout DictationRecord) -> Void)? = nil
  ) throws {
    let recURL = recordURL(for: claim.recordID)
    guard FileManager.default.fileExists(atPath: recURL.path) else {
      throw DictationStoreError.recordNotFound(claim.recordID)
    }

    try withRecordLock(id: claim.recordID) { [self] in
      var record = try loadExistingRecordCleaningOrphanLock(id: claim.recordID)
      try validateClaim(claim, against: record)

      guard allowedStates.contains(record.state) else {
        throw DictationStoreError.invalidStateTransition(
          recordID: record.id,
          from: record.state,
          operation: operation
        )
      }

      let currentNow = now()
      record.state = .delivered
      record.heartbeatAt = currentNow
      record.updatedAt = currentNow
      extraMutation?(&record)
      try writeRecord(record)

      // Delete audio immediately (best-effort) inside the same flock right after durable .delivered commit.
      let audioDir = audioDirectoryURL(for: claim.recordID)
      try? FileManager.default.removeItem(at: audioDir)
    }
  }

  public func fail(reason: String, claim: DictationClaim) throws {
    try mutateRecord(claim: claim) { [self] record in
      switch record.state {
      case .recording, .captured, .ready, .delivering, .failed:
        let currentNow = now()
        record.state = .failed
        record.failureReason = reason
        record.heartbeatAt = currentNow
        record.updatedAt = currentNow
      case .delivered:
        throw DictationStoreError.invalidStateTransition(
          recordID: record.id,
          from: record.state,
          operation: "fail"
        )
      }
    }
  }

  public func cancel(claim: DictationClaim) throws {
    let id = claim.recordID
    let recURL = recordURL(for: id)
    guard FileManager.default.fileExists(atPath: recURL.path) else {
      throw DictationStoreError.recordNotFound(id)
    }

    let lockFile = lockURL(for: id)

    try withRecordLock(id: id) { [self] in
      let record = try loadExistingRecordCleaningOrphanLock(id: id)
      try validateClaim(claim, against: record)

      if FileManager.default.fileExists(atPath: recURL.path) {
        try FileManager.default.removeItem(at: recURL)
      }
      try? FileManager.default.removeItem(at: audioDirectoryURL(for: id))
    }

    // Remove companion lock file best-effort after unlocking and closing.
    try? FileManager.default.removeItem(at: lockFile)
  }

  public func claim(
    id: UUID,
    owner: DictationOwner,
    forceUserDeliveryRecovery: Bool = false
  ) throws -> DictationClaim {
    try ensureBaseDirectories()

    guard FileManager.default.fileExists(atPath: recordURL(for: id).path) else {
      throw DictationStoreError.recordNotFound(id)
    }

    return try withRecordLock(id: id) { [self] in
      var record = try loadExistingRecordCleaningOrphanLock(id: id)
      let currentNow = now()

      if forceUserDeliveryRecovery && record.state != .delivering {
        throw DictationStoreError.invalidStateTransition(
          recordID: record.id,
          from: record.state,
          operation: "claim(forceUserDeliveryRecovery: true)"
        )
      }

      switch record.state {
      case .ready, .failed, .delivered:
        break
      case .recording, .captured:
        guard currentNow.timeIntervalSince(record.heartbeatAt) >= staleAfter else {
          throw DictationStoreError.activeRecordLockedByAnotherOwner(
            recordID: record.id,
            currentState: record.state
          )
        }
      case .delivering:
        guard currentNow.timeIntervalSince(record.heartbeatAt) >= staleAfter else {
          throw DictationStoreError.activeRecordLockedByAnotherOwner(
            recordID: record.id,
            currentState: record.state
          )
        }
        guard forceUserDeliveryRecovery else {
          throw DictationStoreError.deliveryRecoveryRequiresExplicitForce(recordID: record.id)
        }
      }

      record.claimNumber += 1
      record.owner = owner
      record.heartbeatAt = currentNow
      record.updatedAt = currentNow
      try writeRecord(record)

      return DictationClaim(
        recordID: record.id,
        owner: owner,
        claimNumber: record.claimNumber
      )
    }
  }

  // MARK: - Queries

  public func records() throws -> [DictationRecord] {
    let fileManager = FileManager.default
    let dir = recordsDirectoryURL
    guard fileManager.fileExists(atPath: dir.path) else {
      return []
    }

    let urls = try fileManager.contentsOfDirectory(
      at: dir,
      includingPropertiesForKeys: [.isRegularFileKey],
      options: [.skipsHiddenFiles]
    )

    var loaded: [DictationRecord] = []
    for url in urls where url.pathExtension == "json" {
      do {
        let data = try Data(contentsOf: url)
        let record = try JSONDecoder().decode(DictationRecord.self, from: data)
        loaded.append(record)
      } catch is DecodingError {
        continue
      } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
        continue
      } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == ENOENT
      {
        continue
      }
    }

    loaded.sort { lhs, rhs in
      if lhs.createdAt != rhs.createdAt {
        return lhs.createdAt > rhs.createdAt
      }
      return lhs.id.uuidString < rhs.id.uuidString
    }
    return loaded
  }

  public func record(id: UUID) throws -> DictationRecord? {
    let url = recordURL(for: id)
    guard FileManager.default.fileExists(atPath: url.path) else {
      return nil
    }
    do {
      let data = try Data(contentsOf: url)
      return try JSONDecoder().decode(DictationRecord.self, from: data)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return nil
    } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == ENOENT {
      return nil
    }
  }

  public func audioPieceURLs(id: UUID) throws -> [URL] {
    guard FileManager.default.fileExists(atPath: recordURL(for: id).path) else {
      throw DictationStoreError.recordNotFound(id)
    }

    let audioDir = audioDirectoryURL(for: id)
    guard FileManager.default.fileExists(atPath: audioDir.path) else {
      return []
    }

    let urls = try FileManager.default.contentsOfDirectory(
      at: audioDir,
      includingPropertiesForKeys: [.isRegularFileKey],
      options: [.skipsHiddenFiles]
    )

    let pieces = urls.filter { $0.pathExtension == "pcm" }
    return pieces.sorted { lhs, rhs in
      let lhsIndex = parsePieceIndex(from: lhs) ?? Int.max
      let rhsIndex = parsePieceIndex(from: rhs) ?? Int.max
      if lhsIndex != rhsIndex {
        return lhsIndex < rhsIndex
      }
      return lhs.lastPathComponent < rhs.lastPathComponent
    }
  }

  public func audio(id: UUID) throws -> Data {
    let urls = try audioPieceURLs(id: id)
    var combined = Data()
    for url in urls {
      combined.append(try Data(contentsOf: url))
    }
    return combined
  }

  // MARK: - Maintenance

  @discardableResult
  public func purgeExpired(now: Date? = nil) throws -> Int {
    let currentNow = now ?? self.now()
    let fileManager = FileManager.default
    var cleanedCount = 0

    // (c) Orphan audio/<uuid>/ directories with no matching records/<uuid>.json
    // Run before sweeping .tmp files inside audio/ so removing a .tmp doesn't bump the orphan directory's mtime.
    if fileManager.fileExists(atPath: audioRootURL.path) {
      let audioEntries = try fileManager.contentsOfDirectory(
        at: audioRootURL,
        includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
        options: []
      )
      for entry in audioEntries {
        let values = try? entry.resourceValues(forKeys: [
          .isDirectoryKey, .contentModificationDateKey,
        ])
        guard values?.isDirectory == true else { continue }
        let dirName = entry.lastPathComponent
        guard let uuid = UUID(uuidString: dirName) else { continue }
        let expectedRecord = recordURL(for: uuid)
        guard !fileManager.fileExists(atPath: expectedRecord.path) else { continue }
        if let modDate = values?.contentModificationDate,
          currentNow.timeIntervalSince(modDate) >= staleAfter
        {
          if (try? fileManager.removeItem(at: entry)) != nil {
            cleanedCount += 1
          }
        }
      }
    }

    // (b) Orphan .tmp files in records/ and audio/**, plus orphan records/<id>.lock files
    if fileManager.fileExists(atPath: recordsDirectoryURL.path) {
      let recordEntries = try fileManager.contentsOfDirectory(
        at: recordsDirectoryURL,
        includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
        options: []
      )
      for entry in recordEntries {
        let ext = entry.pathExtension
        if ext == "tmp" {
          let values = try? entry.resourceValues(forKeys: [
            .isRegularFileKey, .contentModificationDateKey,
          ])
          guard values?.isRegularFile == true,
            let modDate = values?.contentModificationDate,
            currentNow.timeIntervalSince(modDate) >= staleAfter
          else { continue }
          if (try? fileManager.removeItem(at: entry)) != nil {
            cleanedCount += 1
          }
        } else if ext == "lock" {
          let stem = entry.deletingPathExtension().lastPathComponent
          guard let uuid = UUID(uuidString: stem) else { continue }
          let expectedRecord = recordURL(for: uuid)
          guard !fileManager.fileExists(atPath: expectedRecord.path) else { continue }
          let values = try? entry.resourceValues(forKeys: [
            .isRegularFileKey, .contentModificationDateKey,
          ])
          guard values?.isRegularFile == true,
            let modDate = values?.contentModificationDate,
            currentNow.timeIntervalSince(modDate) >= staleAfter
          else { continue }
          if DurableFileIO.tryRemovingOrphanLockFile(
            at: entry,
            whenMissing: expectedRecord,
            expiringActivityRunner: expiringActivityRunner
          ) {
            cleanedCount += 1
          }
        }
      }
    }

    if fileManager.fileExists(atPath: audioRootURL.path) {
      if let enumerator = fileManager.enumerator(
        at: audioRootURL,
        includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
        options: []
      ) {
        var tmpURLs: [URL] = []
        for case let entry as URL in enumerator where entry.pathExtension == "tmp" {
          tmpURLs.append(entry)
        }
        for entry in tmpURLs {
          let values = try? entry.resourceValues(forKeys: [
            .isRegularFileKey, .contentModificationDateKey,
          ])
          guard values?.isRegularFile == true,
            let modDate = values?.contentModificationDate,
            currentNow.timeIntervalSince(modDate) >= staleAfter
          else { continue }
          if (try? fileManager.removeItem(at: entry)) != nil {
            cleanedCount += 1
          }
        }
      }
    }

    // (a) Expired .failed audio (re-checking state == .failed under brief flock)
    if fileManager.fileExists(atPath: recordsDirectoryURL.path) {
      let recordEntries = try fileManager.contentsOfDirectory(
        at: recordsDirectoryURL,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles]
      )
      for entry in recordEntries where entry.pathExtension == "json" {
        let stem = entry.deletingPathExtension().lastPathComponent
        guard let id = UUID(uuidString: stem) else { continue }
        let audioDir = audioDirectoryURL(for: id)
        guard fileManager.fileExists(atPath: audioDir.path) else { continue }

        let didRemove = try withRecordLock(id: id) { [self] in
          let record: DictationRecord
          do {
            record = try loadExistingRecordCleaningOrphanLock(id: id)
          } catch DictationStoreError.recordNotFound {
            return false
          } catch is DecodingError {
            return false
          }
          let shouldRemove: Bool
          switch record.state {
          case .delivered:
            shouldRemove = true
          case .failed:
            shouldRemove = currentNow.timeIntervalSince(record.updatedAt) >= retentionInterval
          case .recording, .captured, .ready, .delivering:
            shouldRemove = false
          }
          guard shouldRemove, FileManager.default.fileExists(atPath: audioDir.path) else {
            return false
          }
          try FileManager.default.removeItem(at: audioDir)
          return true
        }
        if didRemove {
          cleanedCount += 1
        }
      }
    }

    return cleanedCount
  }

  // MARK: - Private Helpers

  private var recordsDirectoryURL: URL {
    rootURL.appendingPathComponent("records", isDirectory: true)
  }

  private var audioRootURL: URL {
    rootURL.appendingPathComponent("audio", isDirectory: true)
  }

  private func recordURL(for id: UUID) -> URL {
    recordsDirectoryURL.appendingPathComponent("\(id.uuidString).json")
  }

  private func lockURL(for id: UUID) -> URL {
    recordsDirectoryURL.appendingPathComponent("\(id.uuidString).lock")
  }

  private func audioDirectoryURL(for id: UUID) -> URL {
    audioRootURL.appendingPathComponent(id.uuidString, isDirectory: true)
  }

  private func ensureBaseDirectories() throws {
    try DurableFileIO.prepareDirectory(at: rootURL)
    try DurableFileIO.prepareDirectory(at: recordsDirectoryURL)
    try DurableFileIO.prepareDirectory(at: audioRootURL, excludeFromBackup: true)
  }

  private func withRecordLock<T: Sendable>(
    id: UUID,
    _ body: @escaping @Sendable () throws -> T
  ) throws -> T {
    do {
      return try DurableFileIO.withExclusiveLock(
        lockURL: lockURL(for: id),
        timeout: lockTimeout,
        expiringActivityRunner: expiringActivityRunner,
        body
      )
    } catch DurableStorageError.busy {
      throw DictationStoreError.busy(recordID: id)
    }
  }

  private func mutateRecord(
    claim: DictationClaim,
    _ body: @escaping @Sendable (inout DictationRecord) throws -> Void
  ) throws {
    guard FileManager.default.fileExists(atPath: recordURL(for: claim.recordID).path) else {
      throw DictationStoreError.recordNotFound(claim.recordID)
    }
    try withRecordLock(id: claim.recordID) { [self] in
      var record = try loadExistingRecordCleaningOrphanLock(id: claim.recordID)
      try validateClaim(claim, against: record)
      try body(&record)
      try writeRecord(record)
    }
  }

  private func loadExistingRecordCleaningOrphanLock(id: UUID) throws -> DictationRecord {
    do {
      return try loadExistingRecord(id: id)
    } catch DictationStoreError.recordNotFound {
      try? FileManager.default.removeItem(at: lockURL(for: id))
      throw DictationStoreError.recordNotFound(id)
    }
  }

  private func loadExistingRecord(id: UUID) throws -> DictationRecord {
    let url = recordURL(for: id)
    guard FileManager.default.fileExists(atPath: url.path) else {
      throw DictationStoreError.recordNotFound(id)
    }
    do {
      let data = try Data(contentsOf: url)
      return try JSONDecoder().decode(DictationRecord.self, from: data)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      throw DictationStoreError.recordNotFound(id)
    } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == ENOENT {
      throw DictationStoreError.recordNotFound(id)
    }
  }

  private func validateAppendableAudio(_ record: DictationRecord, claim: DictationClaim) throws {
    try validateClaim(claim, against: record)
    guard record.state == .recording else {
      throw DictationStoreError.invalidStateTransition(
        recordID: record.id,
        from: record.state,
        operation: "appendAudio"
      )
    }
  }

  private func validateClaim(_ claim: DictationClaim, against record: DictationRecord) throws {
    guard record.claimNumber == claim.claimNumber else {
      throw DictationStoreError.staleClaim(
        recordID: record.id,
        expectedClaim: record.claimNumber,
        actualClaim: claim.claimNumber
      )
    }
    guard record.owner == claim.owner else {
      throw DictationStoreError.ownerMismatch(recordID: record.id)
    }
  }

  private func writeRecord(_ record: DictationRecord) throws {
    try DurableFileIO.writeJSONAtomically(
      record,
      to: recordURL(for: record.id),
      tempPrefix: ".\(record.id.uuidString)"
    )
  }

  private func maxAudioPieceIndex(in directory: URL) throws -> Int {
    let urls = try FileManager.default.contentsOfDirectory(
      at: directory,
      includingPropertiesForKeys: nil,
      options: [.skipsHiddenFiles]
    )
    var maxIndex = 0
    for url in urls where url.pathExtension == "pcm" {
      if let index = parsePieceIndex(from: url), index > maxIndex {
        maxIndex = index
      }
    }
    return maxIndex
  }

  private func parsePieceIndex(from url: URL) -> Int? {
    let stem = url.deletingPathExtension().lastPathComponent
    return Int(stem)
  }

  private func formatPieceFilename(index: Int) -> String {
    let digits = String(index)
    let padding = String(repeating: "0", count: max(0, 8 - digits.count))
    return "\(padding)\(digits).pcm"
  }
}
