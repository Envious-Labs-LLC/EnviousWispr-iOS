import Foundation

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
    hasSavedAudio && (status == .failed || status == .interrupted)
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
    guard let store = DictationStore(appGroup: appGroup) else {
      return nil
    }
    self.init(store: store, owner: owner)
  }

  public func items(now: Date? = nil) throws -> [DictationHistoryItem] {
    let currentNow = now ?? store.currentDate
    let records = try store.allRecords()

    var results: [DictationHistoryItem] = []
    results.reserveCapacity(records.count)

    for record in records {
      guard let item = try buildItem(for: record, now: currentNow) else {
        continue
      }
      guard item.status != .active else {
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

  public func latestDelivered(
    includingClipboardReady: Bool = false
  ) throws -> DictationHistoryItem? {
    let currentNow = store.currentDate
    let records = try store.allRecords()
    for record in records
    where record.state == .delivered
      || (includingClipboardReady && record.state == .ready && record.isOnClipboard == true)
    {
      let text = (record.finalText ?? record.rawText ?? "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty else { continue }
      if let item = try buildItem(for: record, now: currentNow) {
        return item
      }
    }
    return nil
  }

  public func beginAudioRetry(
    id: UUID
  ) throws -> (claim: DictationClaim, audio: Data, language: String) {
    guard let initialRecord = try store.record(id: id) else {
      throw DictationStoreError.recordNotFound(id)
    }

    switch initialRecord.state {
    case .ready, .delivering, .delivered:
      throw DictationHistoryError.invalidState(recordID: id, state: initialRecord.state)
    case .failed:
      let pieces = try store.audioPieceURLs(id: id)
      guard !pieces.isEmpty else {
        throw DictationHistoryError.noSavedAudio(id)
      }
    case .recording, .captured:
      if store.isAbandoned(initialRecord) {
        let pieces = try store.audioPieceURLs(id: id)
        guard !pieces.isEmpty else {
          throw DictationHistoryError.noSavedAudio(id)
        }
      }
    }

    let claim = try store.claim(id: id, owner: owner, onlyWithoutWords: true)

    guard let claimedRecord = try store.record(id: id) else {
      throw DictationStoreError.recordNotFound(id)
    }

    let audio = try store.audio(id: id)
    guard !audio.isEmpty else {
      throw DictationHistoryError.noSavedAudio(id)
    }
    if claimedRecord.state == .recording {
      try store.finishCapture(claim: claim)
    }
    return (claim: claim, audio: audio, language: claimedRecord.language)
  }

  public func delete(id: UUID, forceActiveDeliveryDeletion: Bool = false) throws {
    try store.deleteRecord(id: id, forceActiveDeliveryDeletion: forceActiveDeliveryDeletion)
  }

  @discardableResult
  public func deleteAll(now: Date? = nil) throws -> Int {
    try store.deleteAllNonActive(now: now)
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
    let status = status(for: record, now: currentNow)
    let pieces: [URL]
    do {
      pieces = try store.audioPieceURLs(id: record.id)
    } catch DictationStoreError.recordNotFound {
      return nil
    }

    if record.state == .delivered {
      let policy = store.savedRecordingsPolicy
      let allowsSavedAudio = policy.isEnabled || policy.maxBytes > 0
      let hasSavedAudio = allowsSavedAudio && !pieces.isEmpty
      let audioExpiresAt: Date? =
        if hasSavedAudio, let interval = policy.retentionInterval {
          (record.completedAt ?? record.updatedAt).addingTimeInterval(interval)
        } else {
          nil
        }
      return DictationHistoryItem(
        record: record,
        status: status,
        hasSavedAudio: hasSavedAudio,
        audioExpiresAt: audioExpiresAt
      )
    }

    let hasSavedAudio = !pieces.isEmpty
    let audioExpiresAt =
      hasSavedAudio ? store.expirationDate(for: record, at: currentNow) : nil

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
      return store.isAbandoned(record, at: currentNow) ? .interrupted : .active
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
}
