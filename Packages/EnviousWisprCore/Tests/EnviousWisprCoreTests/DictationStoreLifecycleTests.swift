import EnviousWisprCore
import Foundation
import Testing

@Suite("DictationStore Lifecycle, Claim Validation, and State Machine")
struct DictationStoreLifecycleTests {
  @Test(
    "Happy path: begin -> appendAudio -> finishCapture -> saveText -> beginDelivery -> finishDelivery"
  )
  func happyPathEndToEnd() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, now: { clock.now })
      let appOwner = DictationOwner(kind: .app, instanceID: "app-1")
      let kbOwner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

      let startClaim = try store.begin(owner: appOwner, language: "en-US")
      #expect(startClaim.claimNumber == 1)
      #expect(startClaim.owner == appOwner)

      let initial = try #require(try store.record(id: startClaim.recordID))
      #expect(initial.schemaVersion == DictationRecord.currentSchemaVersion)
      #expect(initial.state == .recording)
      #expect(initial.language == "en-US")
      #expect(initial.audioByteCount == 0)
      #expect(initial.rawText == nil)
      #expect(initial.finalText == nil)
      #expect(initial.failureReason == nil)
      #expect(initial.createdAt == clock.now)

      let chunk1 = makeEvenPCM(byte: 0x11, byteCount: 64)
      let chunk2 = makeEvenPCM(byte: 0x22, byteCount: 128)
      clock.advance(by: 1)
      try store.appendAudio(chunk1, claim: startClaim)
      clock.advance(by: 1)
      try store.appendAudio(chunk2, claim: startClaim)

      let pieceURLs = try store.audioPieceURLs(id: startClaim.recordID)
      #expect(pieceURLs.map(\.lastPathComponent) == ["00000001.pcm", "00000002.pcm"])
      #expect(try store.audio(id: startClaim.recordID) == chunk1 + chunk2)

      clock.advance(by: 1)
      try store.finishCapture(claim: startClaim)
      let captured = try #require(try store.record(id: startClaim.recordID))
      #expect(captured.state == .captured)
      #expect(captured.audioByteCount == chunk1.count + chunk2.count)

      clock.advance(by: 1)
      try store.saveText(raw: "hello world raw", final: "Hello, world!", claim: startClaim)
      let ready = try #require(try store.record(id: startClaim.recordID))
      #expect(ready.state == .ready)
      #expect(ready.rawText == "hello world raw")
      #expect(ready.finalText == "Hello, world!")

      let deliveryClaim = try store.claim(id: startClaim.recordID, owner: kbOwner)
      #expect(deliveryClaim.claimNumber == 2)
      #expect(deliveryClaim.owner == kbOwner)

      try store.beginDelivery(claim: deliveryClaim)
      let delivering = try #require(try store.record(id: startClaim.recordID))
      #expect(delivering.state == .delivering)

      try store.finishDelivery(claim: deliveryClaim)
      let delivered = try #require(try store.record(id: startClaim.recordID))
      #expect(delivered.state == .delivered)
      #expect(delivered.rawText == "hello world raw")
      #expect(delivered.finalText == "Hello, world!")
      #expect(try store.audioPieceURLs(id: startClaim.recordID).isEmpty)
      #expect(try store.audio(id: startClaim.recordID).isEmpty)

      let audioDir =
        rootURL
        .appendingPathComponent("audio", isDirectory: true)
        .appendingPathComponent(startClaim.recordID.uuidString, isDirectory: true)
      #expect(FileManager.default.fileExists(atPath: audioDir.path) == false)

      let pendingRecords = try store.records()
      #expect(pendingRecords.isEmpty)
      #expect(try store.deliveredRecords().map(\.id) == [startClaim.recordID])
      #expect(try store.allRecords().map(\.id) == [startClaim.recordID])

      let deliveredFile =
        rootURL
        .appendingPathComponent("delivered", isDirectory: true)
        .appendingPathComponent("\(startClaim.recordID.uuidString).json")
      let pendingRecordFile =
        rootURL
        .appendingPathComponent("records", isDirectory: true)
        .appendingPathComponent("\(startClaim.recordID.uuidString).json")
      let pendingLockFile =
        rootURL
        .appendingPathComponent("records", isDirectory: true)
        .appendingPathComponent("\(startClaim.recordID.uuidString).lock")
      #expect(FileManager.default.fileExists(atPath: deliveredFile.path))
      #expect(FileManager.default.fileExists(atPath: pendingRecordFile.path) == false)
      #expect(FileManager.default.fileExists(atPath: pendingLockFile.path) == false)
    }
  }

  private enum MutatingOperation: String, CaseIterable {
    case appendAudio
    case heartbeat
    case finishCapture
    case saveText
    case updateFinalText
    case beginDelivery
    case finishDelivery
    case finishDeliveryWithText
    case fail
    case cancel

    func invoke(on store: DictationStore, claim: DictationClaim) throws {
      switch self {
      case .appendAudio:
        try store.appendAudio(makeEvenPCM(byte: 0x33, byteCount: 8), claim: claim)
      case .heartbeat:
        try store.heartbeat(claim: claim)
      case .finishCapture:
        try store.finishCapture(claim: claim)
      case .saveText:
        try store.saveText(raw: "mutated raw", final: "mutated final", claim: claim)
      case .updateFinalText:
        try store.updateFinalText("mutated final", claim: claim)
      case .beginDelivery:
        try store.beginDelivery(claim: claim)
      case .finishDelivery:
        try store.finishDelivery(claim: claim)
      case .finishDeliveryWithText:
        try store.finishDelivery(claim: claim, raw: "mutated raw", final: "mutated final")
      case .fail:
        try store.fail(reason: "mutated error", claim: claim)
      case .cancel:
        try store.cancel(claim: claim)
      }
    }
  }

  @Test("Stale claim rejected across all 10 mutating calls without altering record")
  func staleClaimRejectedForEveryMutatingCall() throws {
    for operation in MutatingOperation.allCases {
      try withTemporaryStoreDirectory { rootURL in
        let clock = TestClock()
        let store = DictationStore(rootURL: rootURL, staleAfter: 10, now: { clock.now })
        let owner1 = DictationOwner(kind: .app, instanceID: "app-1")
        let owner2 = DictationOwner(kind: .keyboard, instanceID: "kb-2")

        let staleClaim = try store.begin(owner: owner1, language: "en")
        try store.appendAudio(makeEvenPCM(byte: 0x0A, byteCount: 16), claim: staleClaim)

        // Advance record to a state where `operation` would succeed if the claim were current,
        // so claim validation is verified directly rather than masked by state guards.
        switch operation {
        case .appendAudio, .heartbeat, .finishCapture, .fail, .cancel:
          break
        case .saveText, .finishDeliveryWithText:
          try store.finishCapture(claim: staleClaim)
        case .updateFinalText, .beginDelivery:
          try store.finishCapture(claim: staleClaim)
          try store.saveText(raw: "raw", final: "final", claim: staleClaim)
        case .finishDelivery:
          try store.finishCapture(claim: staleClaim)
          try store.saveText(raw: "raw", final: "final", claim: staleClaim)
          try store.beginDelivery(claim: staleClaim)
        }

        clock.advance(by: 11)
        let activeClaim = try store.claim(
          id: staleClaim.recordID,
          owner: owner2,
          forceUserDeliveryRecovery: operation == .finishDelivery
        )
        #expect(activeClaim.claimNumber == 2)

        let before = try #require(try store.record(id: staleClaim.recordID))
        let beforeAudio = try store.audio(id: staleClaim.recordID)

        expectStoreError(
          .staleClaim(recordID: staleClaim.recordID, expectedClaim: 2, actualClaim: 1)
        ) {
          try operation.invoke(on: store, claim: staleClaim)
        }

        let after = try #require(try store.record(id: staleClaim.recordID))
        #expect(after == before)
        #expect(try store.audio(id: staleClaim.recordID) == beforeAudio)
      }
    }
  }

  @Test("Owner mismatch (instanceID and actor kind) rejected across all 10 mutating calls")
  func ownerMismatchRejectedForEveryMutatingCall() throws {
    let wrongOwners = [
      DictationOwner(kind: .app, instanceID: "app-other"),
      DictationOwner(kind: .keyboard, instanceID: "app-1"),
    ]

    for wrongOwner in wrongOwners {
      for operation in MutatingOperation.allCases {
        try withTemporaryStoreDirectory { rootURL in
          let clock = TestClock()
          let store = DictationStore(rootURL: rootURL, staleAfter: 10, now: { clock.now })
          let owner1 = DictationOwner(kind: .app, instanceID: "app-1")

          let validClaim = try store.begin(owner: owner1, language: "en")
          try store.appendAudio(makeEvenPCM(byte: 0x0B, byteCount: 16), claim: validClaim)

          switch operation {
          case .appendAudio, .heartbeat, .finishCapture, .fail, .cancel:
            break
          case .saveText, .finishDeliveryWithText:
            try store.finishCapture(claim: validClaim)
          case .updateFinalText, .beginDelivery:
            try store.finishCapture(claim: validClaim)
            try store.saveText(raw: "raw", final: "final", claim: validClaim)
          case .finishDelivery:
            try store.finishCapture(claim: validClaim)
            try store.saveText(raw: "raw", final: "final", claim: validClaim)
            try store.beginDelivery(claim: validClaim)
          }

          let forgedClaim = DictationClaim(
            recordID: validClaim.recordID,
            owner: wrongOwner,
            claimNumber: validClaim.claimNumber
          )

          let before = try #require(try store.record(id: validClaim.recordID))
          let beforeAudio = try store.audio(id: validClaim.recordID)

          expectStoreError(.ownerMismatch(recordID: validClaim.recordID)) {
            try operation.invoke(on: store, claim: forgedClaim)
          }

          let after = try #require(try store.record(id: validClaim.recordID))
          #expect(after == before)
          #expect(try store.audio(id: validClaim.recordID) == beforeAudio)
        }
      }
    }
  }

  @Test("Odd byte count audio throws invalidAudioData without altering disk")
  func oddByteCountThrowsInvalidAudioData() throws {
    try withTemporaryStoreDirectory { rootURL in
      let store = DictationStore(rootURL: rootURL)
      let owner = DictationOwner(kind: .app, instanceID: "app-1")
      let claim = try store.begin(owner: owner, language: "en")

      let valid = makeEvenPCM(byte: 0x44, byteCount: 10)
      try store.appendAudio(valid, claim: claim)

      expectStoreError(.invalidAudioData(byteCount: 3)) {
        try store.appendAudio(Data([0x01, 0x02, 0x03]), claim: claim)
      }

      let record = try #require(try store.record(id: claim.recordID))
      #expect(record.audioByteCount == 10)
      #expect(
        try store.audioPieceURLs(id: claim.recordID).map(\.lastPathComponent) == ["00000001.pcm"])
      #expect(try store.audio(id: claim.recordID) == valid)
    }
  }

  @Test("updateFinalText on delivered updates text without resetting state to ready")
  func updateFinalTextPreservesDeliveredState() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, now: { clock.now })
      let owner = DictationOwner(kind: .app, instanceID: "app-1")
      let claim = try store.begin(owner: owner, language: "en")

      try store.finishCapture(claim: claim)
      try store.saveText(raw: "raw text", final: "initial final", claim: claim)
      try store.updateFinalText("edited while ready", claim: claim)
      #expect(try store.record(id: claim.recordID)?.state == .ready)
      #expect(try store.record(id: claim.recordID)?.finalText == "edited while ready")

      try store.beginDelivery(claim: claim)
      try store.finishDelivery(claim: claim)

      clock.advance(by: 5)
      try store.updateFinalText("post-delivery polish", claim: claim)

      let updated = try #require(try store.record(id: claim.recordID))
      #expect(updated.state == .delivered)
      #expect(updated.rawText == "raw text")
      #expect(updated.finalText == "post-delivery polish")
      #expect(updated.updatedAt == clock.now)
    }
  }

  @Test("cancel removes both record JSON and audio directory immediately")
  func cancelDeletesRecordAndAudioImmediately() throws {
    try withTemporaryStoreDirectory { rootURL in
      let store = DictationStore(rootURL: rootURL)
      let owner = DictationOwner(kind: .app, instanceID: "app-1")
      let claim = try store.begin(owner: owner, language: "en")

      try store.appendAudio(makeEvenPCM(byte: 0x55, byteCount: 32), claim: claim)
      #expect(try store.record(id: claim.recordID) != nil)

      let recordFile =
        rootURL
        .appendingPathComponent("records", isDirectory: true)
        .appendingPathComponent("\(claim.recordID.uuidString).json")
      let audioDir =
        rootURL
        .appendingPathComponent("audio", isDirectory: true)
        .appendingPathComponent(claim.recordID.uuidString, isDirectory: true)
      #expect(FileManager.default.fileExists(atPath: recordFile.path))
      #expect(FileManager.default.fileExists(atPath: audioDir.path))

      try store.cancel(claim: claim)

      #expect(try store.record(id: claim.recordID) == nil)
      #expect(try store.records().isEmpty)
      #expect(FileManager.default.fileExists(atPath: recordFile.path) == false)
      #expect(FileManager.default.fileExists(atPath: audioDir.path) == false)
      expectStoreError(.recordNotFound(claim.recordID)) {
        _ = try store.audioPieceURLs(id: claim.recordID)
      }
    }
  }

  @Test("A recording to transcribe is handed over only while it has no words")
  func claimOnlyWithoutWords() throws {
    try withTemporaryStoreDirectory { rootURL in
      let store = DictationStore(rootURL: rootURL)
      let app = DictationOwner(kind: .app, instanceID: "app-1")
      let keyboard = DictationOwner(kind: .keyboard, instanceID: "keyboard-1")
      let first = try store.begin(owner: app, language: "en")
      try store.finishCapture(claim: first)
      try store.fail(reason: "no words", claim: first)

      let second = try store.claim(id: first.recordID, owner: keyboard, onlyWithoutWords: true)
      try store.saveText(raw: "r", final: "f", claim: second)
      expectStoreError(
        .invalidStateTransition(
          recordID: first.recordID, from: .ready, operation: "claim(onlyWithoutWords: true)")
      ) {
        _ = try store.claim(id: first.recordID, owner: app, onlyWithoutWords: true)
      }
      try store.finishDelivery(claim: second)
    }
  }

  @Test("Invalid state transitions and unknown record IDs fail cleanly")
  func invalidStateTransitionsAndMissingRecords() throws {
    try withTemporaryStoreDirectory { rootURL in
      let store = DictationStore(rootURL: rootURL)
      let owner = DictationOwner(kind: .app, instanceID: "app-1")
      let missingID = UUID()
      let missingClaim = DictationClaim(recordID: missingID, owner: owner, claimNumber: 1)

      expectStoreError(.recordNotFound(missingID)) {
        try store.heartbeat(claim: missingClaim)
      }
      expectStoreError(.recordNotFound(missingID)) {
        _ = try store.claim(id: missingID, owner: owner)
      }

      let claim = try store.begin(owner: owner, language: "en")
      expectStoreError(
        .invalidStateTransition(recordID: claim.recordID, from: .recording, operation: "saveText")
      ) {
        try store.saveText(raw: "r", final: "f", claim: claim)
      }
      expectStoreError(
        .invalidStateTransition(
          recordID: claim.recordID, from: .recording, operation: "beginDelivery")
      ) {
        try store.beginDelivery(claim: claim)
      }
      expectStoreError(
        .invalidStateTransition(
          recordID: claim.recordID, from: .recording, operation: "finishDelivery")
      ) {
        try store.finishDelivery(claim: claim)
      }

      try store.finishCapture(claim: claim)
      expectStoreError(
        .invalidStateTransition(recordID: claim.recordID, from: .captured, operation: "appendAudio")
      ) {
        try store.appendAudio(makeEvenPCM(byte: 0x01, byteCount: 4), claim: claim)
      }

      try store.saveText(raw: "r", final: "f", claim: claim)
      expectStoreError(
        .invalidStateTransition(recordID: claim.recordID, from: .ready, operation: "heartbeat")
      ) {
        try store.heartbeat(claim: claim)
      }

      try store.finishDelivery(claim: claim)
      expectStoreError(
        .invalidStateTransition(recordID: claim.recordID, from: .delivered, operation: "fail")
      ) {
        try store.fail(reason: "too late", claim: claim)
      }
    }
  }

  @Test(
    "finishDelivery(claim:raw:final:) succeeds atomically from .captured, .failed, and .ready"
  )
  func finishDeliveryWithTextFromAllowedStates() throws {
    // 1. From .captured
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, now: { clock.now })
      let owner = DictationOwner(kind: .keyboard, instanceID: "kb-1")
      let claim = try store.begin(owner: owner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x1A, byteCount: 24), claim: claim)
      try store.finishCapture(claim: claim)

      clock.advance(by: 2)
      try store.finishDelivery(claim: claim, raw: "raw captured", final: "Final captured.")

      let record = try #require(try store.record(id: claim.recordID))
      #expect(record.state == .delivered)
      #expect(record.rawText == "raw captured")
      #expect(record.finalText == "Final captured.")
      #expect(record.failureReason == nil)
      #expect(record.updatedAt == clock.now)
      #expect(record.heartbeatAt == clock.now)
      #expect(try store.audioPieceURLs(id: claim.recordID).isEmpty)
    }

    // 2. From .failed (clears failureReason and deletes retained audio)
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, now: { clock.now })
      let owner = DictationOwner(kind: .keyboard, instanceID: "kb-2")
      let claim = try store.begin(owner: owner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x2B, byteCount: 24), claim: claim)
      try store.fail(reason: "temporary error", claim: claim)

      clock.advance(by: 3)
      try store.finishDelivery(claim: claim, raw: "retried raw", final: "Retried final.")

      let record = try #require(try store.record(id: claim.recordID))
      #expect(record.state == .delivered)
      #expect(record.rawText == "retried raw")
      #expect(record.finalText == "Retried final.")
      #expect(record.failureReason == nil)
      #expect(record.updatedAt == clock.now)
      #expect(try store.audioPieceURLs(id: claim.recordID).isEmpty)
    }

    // 3. From .ready (overwrites text atomically and deletes retained audio)
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, now: { clock.now })
      let owner = DictationOwner(kind: .app, instanceID: "app-1")
      let claim = try store.begin(owner: owner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x3C, byteCount: 24), claim: claim)
      try store.finishCapture(claim: claim)
      try store.saveText(raw: "old raw", final: "old final", claim: claim)

      clock.advance(by: 4)
      try store.finishDelivery(claim: claim, raw: "new raw", final: "New final.")

      let record = try #require(try store.record(id: claim.recordID))
      #expect(record.state == .delivered)
      #expect(record.rawText == "new raw")
      #expect(record.finalText == "New final.")
      #expect(record.failureReason == nil)
      #expect(try store.audioPieceURLs(id: claim.recordID).isEmpty)
    }
  }

  @Test(
    "finishDelivery(claim:raw:final:) rejects .recording, .delivering, and .delivered without mutating"
  )
  func finishDeliveryWithTextRejectsDisallowedStates() throws {
    // .recording
    try withTemporaryStoreDirectory { rootURL in
      let store = DictationStore(rootURL: rootURL)
      let owner = DictationOwner(kind: .keyboard, instanceID: "kb-1")
      let claim = try store.begin(owner: owner, language: "en")
      let audio = makeEvenPCM(byte: 0x4D, byteCount: 16)
      try store.appendAudio(audio, claim: claim)
      let before = try #require(try store.record(id: claim.recordID))

      expectStoreError(
        .invalidStateTransition(
          recordID: claim.recordID,
          from: .recording,
          operation: "finishDelivery(claim:raw:final:)"
        )
      ) {
        try store.finishDelivery(claim: claim, raw: "bad", final: "bad")
      }
      #expect(try store.record(id: claim.recordID) == before)
      #expect(try store.audio(id: claim.recordID) == audio)
    }

    // .delivering
    try withTemporaryStoreDirectory { rootURL in
      let store = DictationStore(rootURL: rootURL)
      let owner = DictationOwner(kind: .keyboard, instanceID: "kb-1")
      let claim = try store.begin(owner: owner, language: "en")
      let audio = makeEvenPCM(byte: 0x5E, byteCount: 16)
      try store.appendAudio(audio, claim: claim)
      try store.finishCapture(claim: claim)
      try store.saveText(raw: "raw", final: "final", claim: claim)
      try store.beginDelivery(claim: claim)
      let before = try #require(try store.record(id: claim.recordID))

      expectStoreError(
        .invalidStateTransition(
          recordID: claim.recordID,
          from: .delivering,
          operation: "finishDelivery(claim:raw:final:)"
        )
      ) {
        try store.finishDelivery(claim: claim, raw: "bad", final: "bad")
      }
      #expect(try store.record(id: claim.recordID) == before)
      #expect(try store.audio(id: claim.recordID) == audio)
    }

    // .delivered
    try withTemporaryStoreDirectory { rootURL in
      let store = DictationStore(rootURL: rootURL)
      let owner = DictationOwner(kind: .keyboard, instanceID: "kb-1")
      let claim = try store.begin(owner: owner, language: "en")
      try store.finishCapture(claim: claim)
      try store.saveText(raw: "raw", final: "final", claim: claim)
      try store.finishDelivery(claim: claim)
      let before = try #require(try store.record(id: claim.recordID))

      expectStoreError(
        .invalidStateTransition(
          recordID: claim.recordID,
          from: .delivered,
          operation: "finishDelivery(claim:raw:final:)"
        )
      ) {
        try store.finishDelivery(claim: claim, raw: "bad", final: "bad")
      }
      #expect(try store.record(id: claim.recordID) == before)
    }
  }
}
