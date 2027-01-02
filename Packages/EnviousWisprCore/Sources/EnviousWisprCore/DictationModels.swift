import Foundation

public enum DictationActorKind: String, Codable, Sendable, CaseIterable, Hashable {
  case app
  case keyboard
}

public struct DictationOwner: Codable, Sendable, Equatable, Hashable {
  public let kind: DictationActorKind
  public let instanceID: String

  public init(kind: DictationActorKind, instanceID: String = UUID().uuidString) {
    self.kind = kind
    self.instanceID = instanceID
  }

  public init(kind: DictationActorKind, instanceID: UUID) {
    self.kind = kind
    self.instanceID = instanceID.uuidString
  }
}

public struct DictationClaim: Codable, Sendable, Equatable, Hashable {
  public let recordID: UUID
  public let owner: DictationOwner
  public let claimNumber: Int

  public init(recordID: UUID, owner: DictationOwner, claimNumber: Int) {
    self.recordID = recordID
    self.owner = owner
    self.claimNumber = claimNumber
  }
}

public enum DictationState: String, Codable, Sendable, CaseIterable, Hashable {
  case recording
  case captured
  case ready
  case delivering
  case delivered
  case failed
}

public struct DictationRecord: Codable, Sendable, Equatable, Identifiable {
  public static let currentSchemaVersion: Int = 1

  public let schemaVersion: Int
  public let id: UUID
  public let createdAt: Date
  public var updatedAt: Date
  public var heartbeatAt: Date
  public var owner: DictationOwner
  public var claimNumber: Int
  public var state: DictationState
  public var language: String
  public var rawText: String?
  public var finalText: String?
  public var failureReason: String?
  public var audioByteCount: Int
  /// The app copied these words to the clipboard, so they are somewhere else as well.
  public var isOnClipboard: Bool?
  /// Edges where at least one voice snippet expanded into this dictation.
  public var snippets: SnippetPresence?
  /// When capture first reached `.ready` or `.delivered`; written once and preserved across retries.
  public var completedAt: Date?
  /// Original actor kind that created this dictation, preserved across later claims.
  public var sourceKind: DictationActorKind?
  /// Whether delivered audio was opted in to stay on this iPhone when delivery finished.
  public var retainsDeliveredAudio: Bool?

  public init(
    schemaVersion: Int = DictationRecord.currentSchemaVersion,
    id: UUID,
    createdAt: Date,
    updatedAt: Date,
    heartbeatAt: Date,
    owner: DictationOwner,
    claimNumber: Int,
    state: DictationState,
    language: String,
    rawText: String? = nil,
    finalText: String? = nil,
    failureReason: String? = nil,
    audioByteCount: Int = 0,
    isOnClipboard: Bool? = nil,
    snippets: SnippetPresence? = nil,
    completedAt: Date? = nil,
    sourceKind: DictationActorKind? = nil,
    retainsDeliveredAudio: Bool? = nil
  ) {
    self.schemaVersion = schemaVersion
    self.id = id
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.heartbeatAt = heartbeatAt
    self.owner = owner
    self.claimNumber = claimNumber
    self.state = state
    self.language = language
    self.rawText = rawText
    self.finalText = finalText
    self.failureReason = failureReason
    self.audioByteCount = audioByteCount
    self.isOnClipboard = isOnClipboard
    self.snippets = snippets
    self.completedAt = completedAt
    self.sourceKind = sourceKind
    self.retainsDeliveredAudio = retainsDeliveredAudio
  }
}

public enum DictationStoreError: Error, Sendable, Equatable {
  case recordNotFound(UUID)
  case staleClaim(recordID: UUID, expectedClaim: Int, actualClaim: Int)
  case ownerMismatch(recordID: UUID)
  case activeRecordLockedByAnotherOwner(recordID: UUID, currentState: DictationState)
  case deliveryRecoveryRequiresExplicitForce(recordID: UUID)
  case invalidStateTransition(recordID: UUID, from: DictationState, operation: String)
  case invalidAudioData(byteCount: Int)
  case busy(recordID: UUID)
}
