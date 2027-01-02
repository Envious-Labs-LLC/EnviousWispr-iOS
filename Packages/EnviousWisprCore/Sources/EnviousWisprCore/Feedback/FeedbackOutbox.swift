import Foundation

public struct FeedbackOutboxRecord: Codable, Equatable, Sendable, Identifiable {
  public let id: UUID
  public let payload: FeedbackSubmissionPayload
  public let enqueuedAt: Date
  public var attemptCount: Int
  public var nextAttemptAt: Date

  public init(
    payload: FeedbackSubmissionPayload,
    enqueuedAt: Date = Date(),
    attemptCount: Int = 0,
    nextAttemptAt: Date? = nil
  ) {
    self.id = payload.id
    self.payload = payload
    self.enqueuedAt = enqueuedAt
    self.attemptCount = max(0, attemptCount)
    self.nextAttemptAt = nextAttemptAt ?? enqueuedAt
  }
}

public enum FeedbackDeliveryDecision: Equatable, Sendable {
  case delivered
  case dropPermanently
  case retry(delay: TimeInterval)
}

/// App-private durable outbox and draft store for voluntary feedback.
/// Never writes to the shared App Group container so reply emails and drafts stay invisible to extensions.
public final class FeedbackOutbox: Sendable {
  public static let maxRecords = 20
  public static let maxAge: TimeInterval = 7 * 24 * 60 * 60
  public static let baseRetryDelay: TimeInterval = 30
  public static let maxRetryDelay: TimeInterval = 3_600

  public let rootURL: URL

  public init(rootURL: URL) {
    self.rootURL = rootURL
  }

  /// Resolves `<App Container>/Library/Application Support/FeedbackOutbox`.
  public static func appPrivate(fileManager: FileManager = .default) -> FeedbackOutbox? {
    guard
      let appSupport = fileManager.urls(
        for: .applicationSupportDirectory,
        in: .userDomainMask
      ).first
    else {
      return nil
    }
    return FeedbackOutbox(
      rootURL: appSupport.appendingPathComponent("FeedbackOutbox", isDirectory: true)
    )
  }

  private var draftURL: URL {
    rootURL.appendingPathComponent("draft.json")
  }

  private var queueURL: URL {
    rootURL.appendingPathComponent("queue.json")
  }

  private var lockURL: URL {
    rootURL.appendingPathComponent("feedback-outbox.lock")
  }

  public func loadDraft() throws -> FeedbackDraft? {
    guard FileManager.default.fileExists(atPath: draftURL.path) else {
      return nil
    }
    return try DurableFileIO.withExclusiveLock(
      lockURL: lockURL, activityReason: "FeedbackOutbox.loadDraft"
    ) {
      [draftURL] in
      guard FileManager.default.fileExists(atPath: draftURL.path) else {
        return nil
      }
      let data = try Data(contentsOf: draftURL)
      if data.isEmpty {
        try? FileManager.default.removeItem(at: draftURL)
        return nil
      }
      do {
        return try Self.makeDecoder().decode(FeedbackDraft.self, from: data)
      } catch is DecodingError {
        try? FileManager.default.removeItem(at: draftURL)
        return nil
      }
    }
  }

  public func saveDraft(_ draft: FeedbackDraft) throws {
    if let keyPrefix = FeedbackValidation.detectBlockedAPIKeyPrefix(in: draft.message)
      ?? FeedbackValidation.detectBlockedAPIKeyPrefix(in: draft.replyEmail)
    {
      throw FeedbackValidationError.containsPossibleAPIKey(prefix: keyPrefix)
    }
    try prepareRootDirectory()
    try DurableFileIO.withExclusiveLock(
      lockURL: lockURL, activityReason: "FeedbackOutbox.saveDraft"
    ) {
      [rootURL, draftURL] in
      try DurableFileIO.prepareDirectory(at: rootURL, excludeFromBackup: true)
      let data = try Self.makeEncoder().encode(draft)
      try DurableFileIO.writeAtomically(
        data: data,
        to: draftURL,
        tempPrefix: "feedback-draft",
        fullSync: true
      )
      Self.markExcludedFromBackupBestEffort(draftURL)
    }
  }

  public func clearDraft() throws {
    guard FileManager.default.fileExists(atPath: rootURL.path) else { return }
    try DurableFileIO.withExclusiveLock(
      lockURL: lockURL,
      activityReason: "FeedbackOutbox.clearDraft"
    ) { [draftURL] in
      if FileManager.default.fileExists(atPath: draftURL.path) {
        try FileManager.default.removeItem(at: draftURL)
      }
    }
  }

  public func records(now: Date = Date()) throws -> [FeedbackOutboxRecord] {
    guard FileManager.default.fileExists(atPath: queueURL.path) else { return [] }
    return try DurableFileIO.withExclusiveLock(
      lockURL: lockURL,
      activityReason: "FeedbackOutbox.records"
    ) { [rootURL, queueURL] in
      let loaded = try Self.readQueue(at: queueURL)
      let active = Self.pruneExpired(loaded, now: now)
      if active.count != loaded.count {
        try Self.writeQueue(active, to: queueURL, rootURL: rootURL)
      }
      return active
    }
  }

  public func dueRecords(now: Date = Date()) throws -> [FeedbackOutboxRecord] {
    try records(now: now).filter { $0.nextAttemptAt <= now }
  }

  @discardableResult
  public func enqueue(
    _ payload: FeedbackSubmissionPayload,
    now: Date = Date()
  ) throws -> FeedbackOutboxRecord {
    try prepareRootDirectory()
    return try DurableFileIO.withExclusiveLock(
      lockURL: lockURL,
      activityReason: "FeedbackOutbox.enqueue"
    ) { [rootURL, queueURL] in
      try DurableFileIO.prepareDirectory(at: rootURL, excludeFromBackup: true)
      var queue = Self.pruneExpired(try Self.readQueue(at: queueURL), now: now)
      queue.removeAll { $0.id == payload.id }
      if queue.count >= Self.maxRecords {
        queue.removeFirst(queue.count - (Self.maxRecords - 1))
      }
      let record = FeedbackOutboxRecord(payload: payload, enqueuedAt: now, attemptCount: 0)
      queue.append(record)
      try Self.writeQueue(queue, to: queueURL, rootURL: rootURL)
      return record
    }
  }

  public func settle(
    id: UUID,
    decision: FeedbackDeliveryDecision,
    now: Date = Date()
  ) throws {
    guard FileManager.default.fileExists(atPath: queueURL.path) else { return }
    try DurableFileIO.withExclusiveLock(
      lockURL: lockURL,
      activityReason: "FeedbackOutbox.settle"
    ) { [rootURL, queueURL] in
      var queue = Self.pruneExpired(try Self.readQueue(at: queueURL), now: now)
      guard let index = queue.firstIndex(where: { $0.id == id }) else {
        if !queue.isEmpty || FileManager.default.fileExists(atPath: queueURL.path) {
          try Self.writeQueue(queue, to: queueURL, rootURL: rootURL)
        }
        return
      }

      switch decision {
      case .delivered, .dropPermanently:
        queue.remove(at: index)
      case .retry(let delay):
        var updated = queue[index]
        updated.attemptCount += 1
        let boundedDelay = max(1, min(delay, 86_400))
        updated.nextAttemptAt = now.addingTimeInterval(boundedDelay)
        queue[index] = updated
      }

      try Self.writeQueue(queue, to: queueURL, rootURL: rootURL)
    }
  }

  public func purgeAll() throws {
    guard FileManager.default.fileExists(atPath: rootURL.path) else { return }
    try DurableFileIO.withExclusiveLock(
      lockURL: lockURL,
      activityReason: "FeedbackOutbox.purgeAll"
    ) { [draftURL, queueURL] in
      for url in [draftURL, queueURL] where FileManager.default.fileExists(atPath: url.path) {
        try FileManager.default.removeItem(at: url)
      }
    }
  }

  public static func exponentialBackoffDelay(attemptCount: Int) -> TimeInterval {
    let clampedAttempt = max(0, min(attemptCount, 10))
    return min(maxRetryDelay, baseRetryDelay * pow(2.0, Double(clampedAttempt)))
  }

  private func prepareRootDirectory() throws {
    try DurableFileIO.prepareDirectory(at: rootURL, excludeFromBackup: true)
    Self.markExcludedFromBackupBestEffort(rootURL)
  }

  private static func pruneExpired(
    _ records: [FeedbackOutboxRecord],
    now: Date
  ) -> [FeedbackOutboxRecord] {
    records.filter { record in
      now.timeIntervalSince(record.enqueuedAt) <= maxAge
    }
  }

  private static func readQueue(at queueURL: URL) throws -> [FeedbackOutboxRecord] {
    guard FileManager.default.fileExists(atPath: queueURL.path) else {
      return []
    }
    let data = try Data(contentsOf: queueURL)
    if data.isEmpty {
      try? FileManager.default.removeItem(at: queueURL)
      return []
    }
    do {
      return try makeDecoder().decode([FeedbackOutboxRecord].self, from: data)
    } catch is DecodingError {
      try? FileManager.default.removeItem(at: queueURL)
      return []
    }
  }

  private static func writeQueue(
    _ records: [FeedbackOutboxRecord],
    to queueURL: URL,
    rootURL: URL
  ) throws {
    try DurableFileIO.prepareDirectory(at: rootURL, excludeFromBackup: true)
    let data = try makeEncoder().encode(records)
    try DurableFileIO.writeAtomically(
      data: data,
      to: queueURL,
      tempPrefix: "feedback-queue",
      fullSync: true
    )
    markExcludedFromBackupBestEffort(queueURL)
  }

  private static func markExcludedFromBackupBestEffort(_ url: URL) {
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    var mutableURL = url
    try? mutableURL.setResourceValues(values)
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
