import Foundation
import notify

public final class DictationStore: Sendable {
  private static let historyChangedNotification = "com.enviouswispr.ios.history-changed"

  private static func postHistoryChanged() {
    notify_post(historyChangedNotification)
  }
  public let rootURL: URL
  public let staleAfter: TimeInterval
  public let lockTimeout: TimeInterval

  private let retentionIntervalProvider: @Sendable () -> TimeInterval
  private let savedRecordingsPolicyProvider: @Sendable () -> SavedRecordingsPolicy
  private let expiringActivityRunner: ExpiringActivityRunner
  private let now: @Sendable () -> Date

  /// How long failed recordings are kept before `purgeExpired` removes them.
  public var retentionInterval: TimeInterval {
    retentionIntervalProvider()
  }

  /// How delivered dictation recordings are kept or pruned on this iPhone.
  public var savedRecordingsPolicy: SavedRecordingsPolicy {
    savedRecordingsPolicyProvider()
  }

  /// The clock the records are dated by.
  public var currentDate: Date {
    now()
  }

  /// Whether whoever wrote `record` has given no sign of life for too long. A sign from the future
  /// means the clock was set back since, and says nothing of anyone being at work now.
  public func isAbandoned(_ record: DictationRecord, at date: Date? = nil) -> Bool {
    abs((date ?? now()).timeIntervalSince(record.heartbeatAt)) >= staleAfter
  }

  /// When a failed or abandoned recording expires (`updatedAt + retentionInterval`), or nil when it
  /// is active, ready for delivery, or already delivered.
  public func expirationDate(
    for record: DictationRecord,
    at date: Date? = nil,
    retentionInterval: TimeInterval? = nil
  ) -> Date? {
    guard canExpire(record, at: date ?? now()) else { return nil }
    return record.updatedAt.addingTimeInterval(retentionInterval ?? retentionIntervalProvider())
  }

  /// Whether `record` has reached or passed its retention expiry at `date`.
  public func isExpired(
    _ record: DictationRecord,
    at date: Date? = nil,
    retentionInterval: TimeInterval? = nil
  ) -> Bool {
    let currentNow = date ?? now()
    guard canExpire(record, at: currentNow) else { return false }
    return currentNow.timeIntervalSince(record.updatedAt)
      >= (retentionInterval ?? retentionIntervalProvider())
  }

  private func canExpire(_ record: DictationRecord, at currentNow: Date) -> Bool {
    switch record.state {
    case .failed:
      return true
    case .recording, .captured:
      return isAbandoned(record, at: currentNow)
    case .ready, .delivering, .delivered:
      return false
    }
  }

  /// Opens the shared `Dictations` store in `appGroup`, wired to `AudioRetentionSettingsStore` so
  /// retention policy updates take effect dynamically across the app and keyboard.
  public convenience init?(
    appGroup: String,
    staleAfter: TimeInterval = 10,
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
    let retentionStore = AudioRetentionSettingsStore(rootURL: containerURL)
    let savedRecordingsStore = SavedRecordingsSettingsStore(rootURL: containerURL)
    let rootURL = containerURL.appendingPathComponent("Dictations", isDirectory: true)
    self.init(
      rootURL: rootURL,
      staleAfter: staleAfter,
      retentionIntervalProvider: { retentionStore.retentionInterval },
      lockTimeout: lockTimeout,
      now: now,
      savedRecordingsPolicyProvider: { savedRecordingsStore.policy }
    )
  }

  public init(
    rootURL: URL,
    staleAfter: TimeInterval = 10,
    retentionInterval: TimeInterval = 7 * 86_400,
    lockTimeout: TimeInterval = 1.0,
    now: @escaping @Sendable () -> Date = Date.init,
    savedRecordingsPolicyProvider: @escaping @Sendable () -> SavedRecordingsPolicy = { .off }
  ) {
    self.rootURL = rootURL
    self.staleAfter = staleAfter
    self.retentionIntervalProvider = { retentionInterval }
    self.savedRecordingsPolicyProvider = savedRecordingsPolicyProvider
    self.lockTimeout = lockTimeout
    self.expiringActivityRunner = DurableFileIO.defaultExpiringActivityRunner
    self.now = now

    try? ensureBaseDirectories()
  }

  public init(
    rootURL: URL,
    staleAfter: TimeInterval = 10,
    retentionIntervalProvider: @escaping @Sendable () -> TimeInterval,
    lockTimeout: TimeInterval = 1.0,
    now: @escaping @Sendable () -> Date = Date.init,
    savedRecordingsPolicyProvider: @escaping @Sendable () -> SavedRecordingsPolicy = { .off }
  ) {
    self.rootURL = rootURL
    self.staleAfter = staleAfter
    self.retentionIntervalProvider = retentionIntervalProvider
    self.savedRecordingsPolicyProvider = savedRecordingsPolicyProvider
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
    now: @escaping @Sendable () -> Date = Date.init,
    savedRecordingsPolicyProvider: @escaping @Sendable () -> SavedRecordingsPolicy = { .off }
  ) {
    self.rootURL = rootURL
    self.staleAfter = staleAfter
    self.retentionIntervalProvider = { retentionInterval }
    self.savedRecordingsPolicyProvider = savedRecordingsPolicyProvider
    self.lockTimeout = lockTimeout
    self.expiringActivityRunner = expiringActivityRunner
    self.now = now

    try? ensureBaseDirectories()
  }

  // MARK: - Lifecycle & Audio

  /// `startedAt` is when the person asked to dictate, which can be a while before the first audio.
  public func begin(
    owner: DictationOwner, language: String, startedAt: Date? = nil
  ) throws -> DictationClaim {
    try ensureBaseDirectories()

    let id = UUID()
    let currentNow = now()
    let record = DictationRecord(
      schemaVersion: DictationRecord.currentSchemaVersion,
      id: id,
      createdAt: startedAt ?? currentNow,
      updatedAt: currentNow,
      heartbeatAt: currentNow,
      owner: owner,
      claimNumber: 1,
      state: .recording,
      language: language,
      rawText: nil,
      finalText: nil,
      failureReason: nil,
      audioByteCount: 0,
      sourceKind: owner.kind
    )

    try withRecordLock(id: id) { [self] requestUnlink in
      do {
        try writeRecord(record)
      } catch {
        requestUnlink()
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

    guard recordExists(id: claim.recordID) else {
      throw DictationStoreError.recordNotFound(claim.recordID)
    }

    guard pcm16kMono.count % 2 == 0 else {
      try withRecordLock(id: claim.recordID) { [self] requestUnlink in
        let record = try loadExistingRecordCleaningOrphanLock(
          id: claim.recordID,
          requestUnlink: requestUnlink
        )
        try validateAppendableAudio(record, claim: claim)
      }
      throw DictationStoreError.invalidAudioData(byteCount: pcm16kMono.count)
    }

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
      try withRecordLock(id: claim.recordID) { [self] requestUnlink in
        var committedPieceURL: URL?
        do {
          var record = try loadExistingRecordCleaningOrphanLock(
            id: claim.recordID,
            requestUnlink: requestUnlink
          )
          try validateAppendableAudio(record, claim: claim)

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

  /// The language can change only while the recording goes on.
  public func setLanguage(_ language: String, claim: DictationClaim) throws {
    try mutateRecord(claim: claim) { [self] record in
      guard record.state == .recording else {
        throw DictationStoreError.invalidStateTransition(
          recordID: record.id,
          from: record.state,
          operation: "setLanguage"
        )
      }
      record.language = language
      record.updatedAt = now()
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

  public func saveText(
    raw: String, final: String, claim: DictationClaim, isOnClipboard: Bool = false,
    snippets: SnippetPresence = .none
  ) throws {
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
        if record.completedAt == nil { record.completedAt = currentNow }
        record.isOnClipboard = isOnClipboard ? true : nil
        record.snippets = snippets.any ? snippets : nil
      case .recording, .delivering, .delivered:
        throw DictationStoreError.invalidStateTransition(
          recordID: record.id,
          from: record.state,
          operation: "saveText"
        )
      }
    }
    Self.postHistoryChanged()
  }

  public func updateFinalText(
    _ final: String, snippets: SnippetPresence? = nil, claim: DictationClaim
  ) throws {
    try mutateRecord(claim: claim) { [self] record in
      switch record.state {
      case .ready, .delivered:
        record.finalText = final
        if let snippets { record.snippets = snippets }
        record.updatedAt = now()
      case .recording, .captured, .delivering, .failed:
        throw DictationStoreError.invalidStateTransition(
          recordID: record.id,
          from: record.state,
          operation: "updateFinalText"
        )
      }
    }
    Self.postHistoryChanged()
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

  public func finishDelivery(
    claim: DictationClaim, raw: String, final: String, snippets: SnippetPresence = .none
  ) throws {
    try finishDeliveryLocked(
      claim: claim,
      allowedStates: [.captured, .failed, .ready],
      operation: "finishDelivery(claim:raw:final:)"
    ) { record in
      record.rawText = raw
      record.finalText = final
      record.failureReason = nil
      record.snippets = snippets.any ? snippets : nil
    }
  }

  private func finishDeliveryLocked(
    claim: DictationClaim,
    allowedStates: Set<DictationState>,
    operation: String,
    extraMutation: (@Sendable (inout DictationRecord) -> Void)? = nil
  ) throws {
    guard recordExists(id: claim.recordID) else {
      throw DictationStoreError.recordNotFound(claim.recordID)
    }
    try ensureBaseDirectories()

    try withRecordLock(id: claim.recordID) { [self] requestUnlink in
      var record = try loadExistingRecordCleaningOrphanLock(
        id: claim.recordID,
        requestUnlink: requestUnlink
      )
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
      if record.completedAt == nil { record.completedAt = currentNow }
      extraMutation?(&record)
      try writeRecord(record)

      let audioDir = audioDirectoryURL(for: claim.recordID)
      if !savedRecordingsPolicyProvider().isEnabled {
        try? FileManager.default.removeItem(at: audioDir)
      }
      requestUnlink()
    }
    Self.postHistoryChanged()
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
    guard recordExists(id: id) else {
      throw DictationStoreError.recordNotFound(id)
    }

    try withRecordLock(id: id) { [self] requestUnlink in
      let record = try loadExistingRecordCleaningOrphanLock(
        id: id,
        requestUnlink: requestUnlink
      )
      try validateClaim(claim, against: record)

      try Self.removeFileIfPresent(at: deliveredRecordURL(for: id))
      try Self.removeFileIfPresent(at: recordURL(for: id))
      try? FileManager.default.removeItem(at: audioDirectoryURL(for: id))
      requestUnlink()
    }
  }

  /// `onlyWithoutWords` is for who transcribes it: not once another process has its words.
  public func claim(
    id: UUID,
    owner: DictationOwner,
    forceUserDeliveryRecovery: Bool = false,
    onlyWithoutWords: Bool = false
  ) throws -> DictationClaim {
    guard recordExists(id: id) else {
      throw DictationStoreError.recordNotFound(id)
    }
    try ensureBaseDirectories()

    return try withRecordLock(id: id) { [self] requestUnlink in
      var record = try loadExistingRecordCleaningOrphanLock(
        id: id,
        requestUnlink: requestUnlink
      )

      let currentNow = now()

      if forceUserDeliveryRecovery && record.state != .delivering {
        throw DictationStoreError.invalidStateTransition(
          recordID: record.id,
          from: record.state,
          operation: "claim(forceUserDeliveryRecovery: true)"
        )
      }

      if onlyWithoutWords, [.ready, .delivering, .delivered].contains(record.state) {
        throw DictationStoreError.invalidStateTransition(
          recordID: record.id,
          from: record.state,
          operation: "claim(onlyWithoutWords: true)"
        )
      }

      switch record.state {
      case .ready, .failed, .delivered:
        break
      case .recording, .captured:
        guard isAbandoned(record, at: currentNow) else {
          throw DictationStoreError.activeRecordLockedByAnotherOwner(
            recordID: record.id,
            currentState: record.state
          )
        }
      case .delivering:
        guard isAbandoned(record, at: currentNow) else {
          throw DictationStoreError.activeRecordLockedByAnotherOwner(
            recordID: record.id,
            currentState: record.state
          )
        }
        guard forceUserDeliveryRecovery else {
          throw DictationStoreError.deliveryRecoveryRequiresExplicitForce(recordID: record.id)
        }
      }

      if record.sourceKind == nil {
        record.sourceKind = record.owner.kind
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
    try pendingRecords(includeLegacyDelivered: false)
  }

  public func deliveredRecords() throws -> [DictationRecord] {
    let fileManager = FileManager.default
    let dir = deliveredDirectoryURL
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

    return Self.sortedNewestFirst(loaded)
  }

  public func allRecords() throws -> [DictationRecord] {
    let active = try pendingRecords(includeLegacyDelivered: true)
    let delivered = try deliveredRecords()

    var byID: [UUID: DictationRecord] = [:]
    byID.reserveCapacity(active.count + delivered.count)
    for record in active {
      byID[record.id] = record
    }
    for record in delivered {
      byID[record.id] = record
    }

    return Self.sortedNewestFirst(Array(byID.values))
  }

  private func pendingRecords(includeLegacyDelivered: Bool) throws -> [DictationRecord] {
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
      let stem = url.deletingPathExtension().lastPathComponent
      if let uuid = UUID(uuidString: stem),
        fileManager.fileExists(atPath: deliveredRecordURL(for: uuid).path)
      {
        continue
      }
      do {
        let data = try Data(contentsOf: url)
        let record = try JSONDecoder().decode(DictationRecord.self, from: data)
        guard includeLegacyDelivered || record.state != .delivered else { continue }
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

    return Self.sortedNewestFirst(loaded)
  }

  public func record(id: UUID) throws -> DictationRecord? {
    do {
      return try loadExistingRecord(id: id)
    } catch DictationStoreError.recordNotFound {
      return nil
    }
  }

  public func audioPieceURLs(id: UUID) throws -> [URL] {
    guard recordExists(id: id) else {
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

  // MARK: - Fast History Deletion Seams

  package func deleteRecord(
    id: UUID,
    forceActiveDeliveryDeletion: Bool = false,
    now: Date? = nil
  ) throws {
    let fileManager = FileManager.default
    let deliveredURL = deliveredRecordURL(for: id)
    let pendingURL = recordURL(for: id)

    if fileManager.fileExists(atPath: deliveredURL.path) {
      if forceActiveDeliveryDeletion {
        throw DictationStoreError.invalidStateTransition(
          recordID: id,
          from: .delivered,
          operation: "claim(forceUserDeliveryRecovery: true)"
        )
      }
      guard try Self.removeFileIfPresent(at: deliveredURL) else {
        throw DictationStoreError.recordNotFound(id)
      }
      try? FileManager.default.removeItem(at: pendingURL)
      try? FileManager.default.removeItem(at: audioDirectoryURL(for: id))
      Self.postHistoryChanged()
      return
    }

    guard fileManager.fileExists(atPath: pendingURL.path) else {
      throw DictationStoreError.recordNotFound(id)
    }

    let currentNow = now ?? self.now()
    let didDelete = try withRecordLock(id: id) { [self] requestUnlink in
      if FileManager.default.fileExists(atPath: deliveredURL.path) {
        if forceActiveDeliveryDeletion {
          requestUnlink()
          throw DictationStoreError.invalidStateTransition(
            recordID: id,
            from: .delivered,
            operation: "claim(forceUserDeliveryRecovery: true)"
          )
        }
        let removed = try Self.removeFileIfPresent(at: deliveredURL)
        try? FileManager.default.removeItem(at: pendingURL)
        try? FileManager.default.removeItem(at: audioDirectoryURL(for: id))
        requestUnlink()
        return removed
      }

      let record = try loadExistingRecordCleaningOrphanLock(
        id: id,
        requestUnlink: requestUnlink
      )

      if forceActiveDeliveryDeletion && record.state != .delivering {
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
        guard isAbandoned(record, at: currentNow) else {
          throw DictationStoreError.activeRecordLockedByAnotherOwner(
            recordID: record.id,
            currentState: record.state
          )
        }
      case .delivering:
        guard isAbandoned(record, at: currentNow) else {
          throw DictationStoreError.activeRecordLockedByAnotherOwner(
            recordID: record.id,
            currentState: record.state
          )
        }
        guard forceActiveDeliveryDeletion else {
          throw DictationStoreError.deliveryRecoveryRequiresExplicitForce(recordID: record.id)
        }
      }

      let removed = try Self.removeFileIfPresent(at: pendingURL)
      try? FileManager.default.removeItem(at: audioDirectoryURL(for: id))
      requestUnlink()
      return removed
    }
    if didDelete {
      Self.postHistoryChanged()
    }
  }

  @discardableResult
  package func deleteAllNonActive(now: Date? = nil) throws -> Int {
    let currentNow = now ?? self.now()
    let fileManager = FileManager.default
    var deletedIDs = Set<UUID>()

    // Pass 1: delete delivered/ directly without claim writes or lock creation.
    if fileManager.fileExists(atPath: deliveredDirectoryURL.path) {
      let deliveredURLs = try fileManager.contentsOfDirectory(
        at: deliveredDirectoryURL,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles]
      )
      for url in deliveredURLs where url.pathExtension == "json" {
        let stem = url.deletingPathExtension().lastPathComponent
        guard let id = UUID(uuidString: stem) else { continue }
        if try Self.removeFileIfPresent(at: url) {
          try? fileManager.removeItem(at: recordURL(for: id))
          try? fileManager.removeItem(at: audioDirectoryURL(for: id))
          deletedIDs.insert(id)
        }
      }
    }

    // Pass 2: delete non-active records in records/, protecting active (< staleAfter) and busy items.
    if fileManager.fileExists(atPath: recordsDirectoryURL.path) {
      let pendingURLs = try fileManager.contentsOfDirectory(
        at: recordsDirectoryURL,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles]
      )
      for url in pendingURLs where url.pathExtension == "json" {
        let stem = url.deletingPathExtension().lastPathComponent
        guard let id = UUID(uuidString: stem), !deletedIDs.contains(id) else { continue }

        do {
          let didDelete = try withRecordLock(id: id) { [self] requestUnlink in
            let record: DictationRecord
            do {
              record = try loadExistingRecordCleaningOrphanLock(
                id: id,
                requestUnlink: requestUnlink
              )
            } catch DictationStoreError.recordNotFound {
              requestUnlink()
              return false
            } catch is DecodingError {
              return false
            }

            switch record.state {
            case .recording, .captured, .delivering:
              if !isAbandoned(record, at: currentNow) { return false }
            case .ready, .failed, .delivered:
              break
            }

            _ = try Self.removeFileIfPresent(at: recordURL(for: id))
            _ = try Self.removeFileIfPresent(at: deliveredRecordURL(for: id))
            try? FileManager.default.removeItem(at: audioDirectoryURL(for: id))
            requestUnlink()
            return true
          }
          if didDelete {
            deletedIDs.insert(id)
          }
        } catch DictationStoreError.busy {
          continue
        }
      }
    }

    if !deletedIDs.isEmpty {
      Self.postHistoryChanged()
    }
    return deletedIDs.count
  }

  // MARK: - Maintenance

  private struct DeliveredAudioCandidate {
    let id: UUID
    let directoryURL: URL
    let bytes: Int64
    let savedDate: Date
  }

  /// Total bytes currently used by retained delivered dictation audio in `Dictations/audio/`.
  /// Never enumerates `delivered/` and never deletes or counts pending/failed audio.
  public func savedAudioUsage() -> Int64 {
    let fileManager = FileManager.default
    guard fileManager.fileExists(atPath: audioRootURL.path),
      let audioEntries = try? fileManager.contentsOfDirectory(
        at: audioRootURL,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: []
      )
    else {
      return 0
    }

    var totalBytes: Int64 = 0
    for entry in audioEntries {
      let values = try? entry.resourceValues(forKeys: [.isDirectoryKey])
      guard values?.isDirectory == true,
        let uuid = UUID(uuidString: entry.lastPathComponent)
      else { continue }
      guard fileManager.fileExists(atPath: deliveredRecordURL(for: uuid).path) else { continue }
      totalBytes += Self.directoryFileBytes(at: entry)
    }
    return totalBytes
  }

  /// Deletes retained audio for a single delivered dictation while preserving its transcript.
  public func deleteDeliveredAudio(id: UUID) throws {
    let fileManager = FileManager.default
    let deliveredURL = deliveredRecordURL(for: id)
    let pendingURL = recordURL(for: id)

    if fileManager.fileExists(atPath: deliveredURL.path) {
      let removed = try Self.removeDirectoryIfPresent(at: audioDirectoryURL(for: id))
      if removed {
        Self.postHistoryChanged()
      }
      return
    }

    guard fileManager.fileExists(atPath: pendingURL.path) else {
      throw DictationStoreError.recordNotFound(id)
    }

    let removed = try withRecordLock(id: id) { [self] requestUnlink in
      if FileManager.default.fileExists(atPath: deliveredURL.path) {
        let deleted = try Self.removeDirectoryIfPresent(at: audioDirectoryURL(for: id))
        requestUnlink()
        return deleted
      }
      let record = try loadExistingRecordCleaningOrphanLock(
        id: id,
        requestUnlink: requestUnlink
      )
      guard record.state == .delivered else {
        throw DictationStoreError.invalidStateTransition(
          recordID: record.id,
          from: record.state,
          operation: "deleteDeliveredAudio"
        )
      }
      let deleted = try Self.removeDirectoryIfPresent(at: audioDirectoryURL(for: id))
      requestUnlink()
      return deleted
    }
    if removed {
      Self.postHistoryChanged()
    }
  }

  /// Deletes retained audio for all delivered dictations while leaving transcripts and pending/failed
  /// audio untouched. Never enumerates `delivered/`.
  @discardableResult
  public func deleteAllDeliveredAudio() throws -> Int {
    let fileManager = FileManager.default
    guard fileManager.fileExists(atPath: audioRootURL.path) else {
      return 0
    }

    let audioEntries = try fileManager.contentsOfDirectory(
      at: audioRootURL,
      includingPropertiesForKeys: [.isDirectoryKey],
      options: []
    )

    var deletedCount = 0
    for entry in audioEntries {
      let values = try? entry.resourceValues(forKeys: [.isDirectoryKey])
      guard values?.isDirectory == true,
        let uuid = UUID(uuidString: entry.lastPathComponent)
      else { continue }
      guard fileManager.fileExists(atPath: deliveredRecordURL(for: uuid).path) else { continue }
      if try Self.removeDirectoryIfPresent(at: entry) {
        deletedCount += 1
      }
    }

    if deletedCount > 0 {
      Self.postHistoryChanged()
    }
    return deletedCount
  }

  @discardableResult
  public func purgeExpired(now: Date? = nil) throws -> Int {
    let currentNow = now ?? self.now()
    let activeRetentionInterval = retentionIntervalProvider()
    let savedPolicy = savedRecordingsPolicyProvider()
    let fileManager = FileManager.default
    var cleanedCount = 0
    var deliveredAudioCandidates: [DeliveredAudioCandidate] = []
    var seenCandidateIDs = Set<UUID>()

    // (a) Orphan audio/<uuid>/ directories and retained delivered audio (never walks deliveredDirectoryURL).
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
        guard !fileManager.fileExists(atPath: recordURL(for: uuid).path) else { continue }

        if fileManager.fileExists(atPath: deliveredRecordURL(for: uuid).path) {
          let bytes = Self.directoryFileBytes(at: entry)
          let savedDate = deliveredAudioSavedDate(
            for: uuid,
            audioDirModDate: values?.contentModificationDate,
            fallbackNow: currentNow
          )
          deliveredAudioCandidates.append(
            DeliveredAudioCandidate(
              id: uuid,
              directoryURL: entry,
              bytes: bytes,
              savedDate: savedDate
            )
          )
          seenCandidateIDs.insert(uuid)
        } else if let modDate = values?.contentModificationDate,
          currentNow.timeIntervalSince(modDate) >= staleAfter
        {
          if (try? fileManager.removeItem(at: entry)) != nil {
            cleanedCount += 1
          }
        }
      }
    }

    // (b) Orphan .tmp files in records/ and audio/**, plus orphan records/<id>.lock files.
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

    // (c) Expired .failed and abandoned .recording/.captured records, plus crash-leftover
    // duplicates in records/ (never walks delivered/).
    if fileManager.fileExists(atPath: recordsDirectoryURL.path) {
      let recordEntries = try fileManager.contentsOfDirectory(
        at: recordsDirectoryURL,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles]
      )
      for entry in recordEntries where entry.pathExtension == "json" {
        let stem = entry.deletingPathExtension().lastPathComponent
        guard let id = UUID(uuidString: stem) else { continue }
        let deliveredURL = deliveredRecordURL(for: id)
        let pendingURL = recordURL(for: id)
        let audioDir = audioDirectoryURL(for: id)

        let isDuplicate = fileManager.fileExists(atPath: deliveredURL.path)
        var shouldInspectUnderLock = isDuplicate
        if !shouldInspectUnderLock {
          let preflightRecord: DictationRecord
          do {
            let data = try Data(contentsOf: entry)
            preflightRecord = try JSONDecoder().decode(DictationRecord.self, from: data)
          } catch is DecodingError {
            continue
          } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            continue
          } catch let error as NSError
            where error.domain == NSPOSIXErrorDomain && error.code == ENOENT
          {
            continue
          }
          shouldInspectUnderLock =
            isExpired(
              preflightRecord,
              at: currentNow,
              retentionInterval: activeRetentionInterval
            ) || preflightRecord.state == .delivered
        }
        guard shouldInspectUnderLock else { continue }

        let didPurge = try withRecordLock(id: id) { [self] requestUnlink in
          if FileManager.default.fileExists(atPath: deliveredURL.path) {
            var cleaned = false
            if (try? Self.removeFileIfPresent(at: pendingURL)) == true {
              cleaned = true
            }
            if FileManager.default.fileExists(atPath: audioDir.path),
              !savedPolicy.isEnabled && savedPolicy.maxBytes <= 0
            {
              try? FileManager.default.removeItem(at: audioDir)
              cleaned = true
            }
            requestUnlink()
            return cleaned
          }

          let record: DictationRecord
          do {
            record = try decodeRecordFile(at: pendingURL, id: id)
          } catch DictationStoreError.recordNotFound {
            requestUnlink()
            return false
          } catch is DecodingError {
            return false
          }

          switch record.state {
          case .failed, .recording, .captured:
            guard
              isExpired(
                record,
                at: currentNow,
                retentionInterval: activeRetentionInterval
              )
            else {
              return false
            }
            _ = try Self.removeFileIfPresent(at: pendingURL)
            try? FileManager.default.removeItem(at: audioDir)
            requestUnlink()
            return true
          case .delivered:
            requestUnlink()
            if FileManager.default.fileExists(atPath: audioDir.path) {
              try? FileManager.default.removeItem(at: audioDir)
              return true
            }
            return false
          case .ready, .delivering:
            return false
          }
        }
        if didPurge {
          cleanedCount += 1
        }
        if fileManager.fileExists(atPath: deliveredURL.path),
          fileManager.fileExists(atPath: audioDir.path),
          !seenCandidateIDs.contains(id)
        {
          let modDate =
            (try? audioDir.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate
          deliveredAudioCandidates.append(
            DeliveredAudioCandidate(
              id: id,
              directoryURL: audioDir,
              bytes: Self.directoryFileBytes(at: audioDir),
              savedDate: deliveredAudioSavedDate(
                for: id,
                audioDirModDate: modDate,
                fallbackNow: currentNow
              )
            )
          )
          seenCandidateIDs.insert(id)
        }
      }
    }

    // (d) Enforce retention and storage cap on retained delivered audio regardless of `isEnabled`
    // (never deletes delivered/<uuid>.json or pending/failed audio).
    if !deliveredAudioCandidates.isEmpty {
      var remaining: [DeliveredAudioCandidate] = []
      remaining.reserveCapacity(deliveredAudioCandidates.count)

      for candidate in deliveredAudioCandidates {
        if let retention = savedPolicy.retentionInterval,
          currentNow.timeIntervalSince(candidate.savedDate) >= retention
        {
          if (try? fileManager.removeItem(at: candidate.directoryURL)) != nil {
            cleanedCount += 1
          }
        } else {
          remaining.append(candidate)
        }
      }

      var totalBytes = remaining.reduce(Int64(0)) { $0 + $1.bytes }
      if totalBytes > savedPolicy.maxBytes {
        let oldestFirst = remaining.sorted { lhs, rhs in
          if lhs.savedDate != rhs.savedDate {
            return lhs.savedDate < rhs.savedDate
          }
          return lhs.id.uuidString < rhs.id.uuidString
        }
        for candidate in oldestFirst {
          guard totalBytes > savedPolicy.maxBytes else { break }
          if (try? fileManager.removeItem(at: candidate.directoryURL)) != nil {
            totalBytes -= candidate.bytes
            cleanedCount += 1
          }
        }
      }
    }

    return cleanedCount
  }

  // MARK: - Private Helpers

  private var recordsDirectoryURL: URL {
    rootURL.appendingPathComponent("records", isDirectory: true)
  }

  private var deliveredDirectoryURL: URL {
    rootURL.appendingPathComponent("delivered", isDirectory: true)
  }

  private var audioRootURL: URL {
    rootURL.appendingPathComponent("audio", isDirectory: true)
  }

  private func recordURL(for id: UUID) -> URL {
    recordsDirectoryURL.appendingPathComponent("\(id.uuidString).json")
  }

  private func deliveredRecordURL(for id: UUID) -> URL {
    deliveredDirectoryURL.appendingPathComponent("\(id.uuidString).json")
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
    try DurableFileIO.prepareDirectory(at: deliveredDirectoryURL)
    try DurableFileIO.prepareDirectory(at: audioRootURL, excludeFromBackup: true)
  }

  private func withRecordLock<T: Sendable>(
    id: UUID,
    _ body: @escaping @Sendable (_ requestUnlink: @Sendable () -> Void) throws -> T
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
    guard recordExists(id: claim.recordID) else {
      throw DictationStoreError.recordNotFound(claim.recordID)
    }
    try withRecordLock(id: claim.recordID) { [self] requestUnlink in
      var record = try loadExistingRecordCleaningOrphanLock(
        id: claim.recordID,
        requestUnlink: requestUnlink
      )
      try validateClaim(claim, against: record)
      try body(&record)
      try writeRecord(record)
    }
  }

  private func recordExists(id: UUID) -> Bool {
    let fileManager = FileManager.default
    return fileManager.fileExists(atPath: deliveredRecordURL(for: id).path)
      || fileManager.fileExists(atPath: recordURL(for: id).path)
  }

  private func loadExistingRecordCleaningOrphanLock(
    id: UUID,
    requestUnlink: @Sendable () -> Void
  ) throws -> DictationRecord {
    do {
      let record = try loadExistingRecord(id: id)
      if record.state == .delivered {
        requestUnlink()
      }
      return record
    } catch DictationStoreError.recordNotFound {
      requestUnlink()
      throw DictationStoreError.recordNotFound(id)
    }
  }

  private func loadExistingRecord(id: UUID) throws -> DictationRecord {
    let deliveredURL = deliveredRecordURL(for: id)
    if FileManager.default.fileExists(atPath: deliveredURL.path) {
      do {
        return try decodeRecordFile(at: deliveredURL, id: id)
      } catch DictationStoreError.recordNotFound {
        // Fall through to check records/ and then throw recordNotFound if absent everywhere.
      }
    }

    let pendingURL = recordURL(for: id)
    if FileManager.default.fileExists(atPath: pendingURL.path) {
      do {
        return try decodeRecordFile(at: pendingURL, id: id)
      } catch DictationStoreError.recordNotFound {
        // Re-check delivered/ once in case finishDelivery moved it concurrently.
      }
    }

    if FileManager.default.fileExists(atPath: deliveredURL.path) {
      return try decodeRecordFile(at: deliveredURL, id: id)
    }

    throw DictationStoreError.recordNotFound(id)
  }

  private func decodeRecordFile(at url: URL, id: UUID) throws -> DictationRecord {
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
    if record.state == .delivered {
      try DurableFileIO.prepareDirectory(at: deliveredDirectoryURL)
      try DurableFileIO.writeJSONAtomically(
        record,
        to: deliveredRecordURL(for: record.id),
        stagingIn: recordsDirectoryURL,
        tempPrefix: ".\(record.id.uuidString)"
      )
      try? FileManager.default.removeItem(at: recordURL(for: record.id))
    } else {
      try DurableFileIO.writeJSONAtomically(
        record,
        to: recordURL(for: record.id),
        tempPrefix: ".\(record.id.uuidString)"
      )
    }
  }

  private func deliveredAudioSavedDate(
    for id: UUID,
    audioDirModDate: Date?,
    fallbackNow: Date
  ) -> Date {
    if let record = try? decodeRecordFile(at: deliveredRecordURL(for: id), id: id) {
      return record.completedAt ?? record.updatedAt
    }
    return audioDirModDate ?? fallbackNow
  }

  private static func directoryFileBytes(at directoryURL: URL) -> Int64 {
    let fileManager = FileManager.default
    guard
      let urls = try? fileManager.contentsOfDirectory(
        at: directoryURL,
        includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey],
        options: [.skipsHiddenFiles]
      )
    else {
      return 0
    }
    var total: Int64 = 0
    for url in urls {
      guard
        let values = try? url.resourceValues(forKeys: [
          .isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey,
        ]),
        values.isRegularFile == true
      else { continue }
      if let size = values.fileSize {
        total += Int64(size)
      } else if let allocated = values.totalFileAllocatedSize {
        total += Int64(allocated)
      }
    }
    return total
  }

  @discardableResult
  private static func removeDirectoryIfPresent(at url: URL) throws -> Bool {
    guard FileManager.default.fileExists(atPath: url.path) else {
      return false
    }
    do {
      try FileManager.default.removeItem(at: url)
      return true
    } catch let error as CocoaError where error.code == .fileNoSuchFile {
      return false
    } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == ENOENT {
      return false
    }
  }

  @discardableResult
  private static func removeFileIfPresent(at url: URL) throws -> Bool {
    guard FileManager.default.fileExists(atPath: url.path) else {
      return false
    }
    do {
      try FileManager.default.removeItem(at: url)
      return true
    } catch let error as CocoaError where error.code == .fileNoSuchFile {
      return false
    } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == ENOENT {
      return false
    }
  }

  private static func sortedNewestFirst(_ records: [DictationRecord]) -> [DictationRecord] {
    records.sorted { lhs, rhs in
      if lhs.createdAt != rhs.createdAt {
        return lhs.createdAt > rhs.createdAt
      }
      return lhs.id.uuidString < rhs.id.uuidString
    }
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
