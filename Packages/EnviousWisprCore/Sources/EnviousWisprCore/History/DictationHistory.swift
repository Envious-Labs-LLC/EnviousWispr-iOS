import Foundation

public enum DictationHistoryFilter: String, Equatable, CaseIterable, Sendable {
  case all
  case delivered
  case recoverable
  case failed
}

public enum DictationHistoryStatus: String, Equatable, CaseIterable, Sendable {
  case active
  case interrupted
  case readyToInsert
  case deliveryUncertain
  case delivered
  case failed
}

public enum DictationHistoryError: Error, Equatable, Sendable {
  case noSavedAudio(UUID)
  case noRawText(UUID)
  case invalidState(recordID: UUID, state: DictationState)
}

public struct DictationHistoryItem: Identifiable, Equatable, Sendable {
  public let id: UUID
  public let record: DictationRecord
  public let status: DictationHistoryStatus
  public let hasSavedAudio: Bool
  public let audioExpiresAt: Date?

  public init(
    record: DictationRecord,
    status: DictationHistoryStatus,
    hasSavedAudio: Bool,
    audioExpiresAt: Date? = nil
  ) {
    self.id = record.id
    self.record = record
    self.status = status
    self.hasSavedAudio = hasSavedAudio
    self.audioExpiresAt = audioExpiresAt
  }

  public var displayText: String {
    record.finalText ?? record.rawText ?? ""
  }

  public var canRetryTranscription: Bool {
    hasSavedAudio && (status == .failed || status == .interrupted || status == .readyToInsert)
  }

  public var canReprocessText: Bool {
    !(record.rawText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && (record.state == .ready || record.state == .delivered)
  }
}

public final class DictationHistory: Sendable {
  public let store: DictationStore
  public let owner: DictationOwner

  public init(
    store: DictationStore,
    owner: DictationOwner = DictationOwner(kind: .app)
  ) {
    self.store = store
    self.owner = owner
  }

  public convenience init?(
    appGroup: String,
    owner: DictationOwner = DictationOwner(kind: .app)
  ) {
    let trimmedGroup = appGroup.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedGroup.isEmpty,
      let containerURL = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: trimmedGroup
      )
    else {
      return nil
    }
    let rootURL = containerURL.appendingPathComponent("Dictations", isDirectory: true)
    self.init(store: DictationStore(rootURL: rootURL), owner: owner)
  }

  public func items(
    filter: DictationHistoryFilter = .all,
    search: String = "",
    includeActive: Bool = false,
    now: Date? = nil
  ) throws -> [DictationHistoryItem] {
    let currentNow = now ?? store.currentDate
    let trimmedSearch = search.trimmingCharacters(in: .whitespacesAndNewlines)
    let records = try store.records()

    var results: [DictationHistoryItem] = []
    results.reserveCapacity(records.count)

    for record in records {
      guard let item = try buildItem(for: record, now: currentNow) else {
        continue
      }

      switch filter {
      case .all:
        guard includeActive || item.status != .active else { continue }
      case .delivered:
        guard item.status == .delivered else { continue }
      case .recoverable:
        guard
          item.status == .readyToInsert
            || item.status == .interrupted
            || item.status == .deliveryUncertain
            || item.status == .failed
        else {
          continue
        }
      case .failed:
        guard item.status == .failed else { continue }
      }

      if !trimmedSearch.isEmpty && !matchesSearch(item.record, query: trimmedSearch) {
        continue
      }

      results.append(item)
    }

    return results
  }

  public func item(id: UUID, now: Date? = nil) throws -> DictationHistoryItem? {
    guard let record = try store.record(id: id) else {
      return nil
    }
    let currentNow = now ?? store.currentDate
    return try buildItem(for: record, now: currentNow)
  }

  public func beginAudioRetry(
    id: UUID
  ) throws -> (claim: DictationClaim, audio: Data, language: String) {
    guard let initialRecord = try store.record(id: id) else {
      throw DictationStoreError.recordNotFound(id)
    }

    switch initialRecord.state {
    case .delivering, .delivered:
      throw DictationHistoryError.invalidState(recordID: id, state: initialRecord.state)
    case .failed, .ready:
      let pieces = try store.audioPieceURLs(id: id)
      guard !pieces.isEmpty else {
        throw DictationHistoryError.noSavedAudio(id)
      }
    case .recording, .captured:
      if store.currentDate.timeIntervalSince(initialRecord.heartbeatAt) >= store.staleAfter {
        let pieces = try store.audioPieceURLs(id: id)
        guard !pieces.isEmpty else {
          throw DictationHistoryError.noSavedAudio(id)
        }
      }
    }

    let claim = try store.claim(id: id, owner: owner)

    guard let claimedRecord = try store.record(id: id) else {
      throw DictationStoreError.recordNotFound(id)
    }
    guard claimedRecord.state != .delivering && claimedRecord.state != .delivered else {
      throw DictationHistoryError.invalidState(recordID: id, state: claimedRecord.state)
    }

    let audio = try store.audio(id: id)
    guard !audio.isEmpty else {
      throw DictationHistoryError.noSavedAudio(id)
    }
    return (claim: claim, audio: audio, language: claimedRecord.language)
  }

  public func reclean(id: UUID, cleanup: TextCleanup) throws -> DictationRecord {
    guard let preRecord = try store.record(id: id) else {
      throw DictationStoreError.recordNotFound(id)
    }
    guard preRecord.state == .ready || preRecord.state == .delivered else {
      throw DictationHistoryError.invalidState(recordID: id, state: preRecord.state)
    }
    guard let raw = preRecord.rawText,
      !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      throw DictationHistoryError.noRawText(id)
    }

    let claim = try store.claim(id: id, owner: owner)
    guard let claimedRecord = try store.record(id: id) else {
      throw DictationStoreError.recordNotFound(id)
    }
    guard claimedRecord.state == .ready || claimedRecord.state == .delivered else {
      throw DictationHistoryError.invalidState(recordID: id, state: claimedRecord.state)
    }
    guard let claimedRaw = claimedRecord.rawText,
      !claimedRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      throw DictationHistoryError.noRawText(id)
    }

    let cleaned = cleanup.clean(claimedRaw)
    try store.updateFinalText(cleaned, claim: claim)

    guard let updated = try store.record(id: id) else {
      throw DictationStoreError.recordNotFound(id)
    }
    return updated
  }

  public func repolish(
    id: UUID,
    client: CloudPolishClient,
    configuration: CloudPolishConfiguration,
    cleanup: TextCleanup? = nil
  ) async throws -> (record: DictationRecord, polishResult: CloudPolishResult) {
    guard let initialRecord = try store.record(id: id) else {
      throw DictationStoreError.recordNotFound(id)
    }
    guard initialRecord.state == .ready || initialRecord.state == .delivered else {
      throw DictationHistoryError.invalidState(recordID: id, state: initialRecord.state)
    }
    guard let initialRaw = initialRecord.rawText,
      !initialRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      throw DictationHistoryError.noRawText(id)
    }

    let baseText = cleanup?.clean(initialRaw) ?? initialRaw
    let polishResult = await client.polish(baseText, configuration: configuration)

    guard polishResult.didPolish || cleanup != nil else {
      let currentRecord = try store.record(id: id) ?? initialRecord
      return (record: currentRecord, polishResult: polishResult)
    }

    let claim = try store.claim(id: id, owner: owner)
    guard let claimedRecord = try store.record(id: id) else {
      throw DictationStoreError.recordNotFound(id)
    }
    guard claimedRecord.state == .ready || claimedRecord.state == .delivered else {
      throw DictationHistoryError.invalidState(recordID: id, state: claimedRecord.state)
    }

    try store.updateFinalText(polishResult.text, claim: claim)
    guard let updated = try store.record(id: id) else {
      throw DictationStoreError.recordNotFound(id)
    }
    return (record: updated, polishResult: polishResult)
  }

  public func markDelivered(claim: DictationClaim) throws {
    try store.finishDelivery(claim: claim)
  }

  public func markDelivered(claim: DictationClaim, raw: String, final: String) throws {
    try store.finishDelivery(claim: claim, raw: raw, final: final)
  }

  public func delete(id: UUID, forceActiveDeliveryDeletion: Bool = false) throws {
    let claim = try store.claim(
      id: id,
      owner: owner,
      forceUserDeliveryRecovery: forceActiveDeliveryDeletion
    )
    try store.cancel(claim: claim)
  }

  @discardableResult
  public func clearDelivered() throws -> Int {
    let records = try store.records()
    var deletedCount = 0

    for record in records where record.state == .delivered {
      do {
        let claim = try store.claim(id: record.id, owner: owner)
        try store.cancel(claim: claim)
        deletedCount += 1
      } catch DictationStoreError.recordNotFound {
        continue
      } catch DictationStoreError.activeRecordLockedByAnotherOwner,
        DictationStoreError.deliveryRecoveryRequiresExplicitForce
      {
        continue
      }
    }

    return deletedCount
  }

  @discardableResult
  public func purgeExpired(now: Date? = nil) throws -> Int {
    try store.purgeExpired(now: now)
  }

  // MARK: - Private Helpers

  private func buildItem(
    for record: DictationRecord,
    now currentNow: Date
  ) throws -> DictationHistoryItem? {
    let pieces: [URL]
    do {
      pieces = try store.audioPieceURLs(id: record.id)
    } catch DictationStoreError.recordNotFound {
      return nil
    }

    let hasSavedAudio = !pieces.isEmpty
    let status = status(for: record, now: currentNow)
    let audioExpiresAt: Date? =
      (record.state == .failed && hasSavedAudio)
      ? record.updatedAt.addingTimeInterval(store.retentionInterval)
      : nil

    return DictationHistoryItem(
      record: record,
      status: status,
      hasSavedAudio: hasSavedAudio,
      audioExpiresAt: audioExpiresAt
    )
  }

  private func status(
    for record: DictationRecord,
    now currentNow: Date
  ) -> DictationHistoryStatus {
    switch record.state {
    case .recording, .captured:
      return currentNow.timeIntervalSince(record.heartbeatAt) >= store.staleAfter
        ? .interrupted : .active
    case .ready:
      return .readyToInsert
    case .delivering:
      return .deliveryUncertain
    case .delivered:
      return .delivered
    case .failed:
      return .failed
    }
  }

  private func matchesSearch(_ record: DictationRecord, query: String) -> Bool {
    if let finalText = record.finalText, finalText.localizedStandardContains(query) {
      return true
    }
    if let rawText = record.rawText, rawText.localizedStandardContains(query) {
      return true
    }
    if let failureReason = record.failureReason, failureReason.localizedStandardContains(query) {
      return true
    }
    return false
  }
}
