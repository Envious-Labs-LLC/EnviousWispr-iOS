import EnviousWisprCore
import Foundation
import Testing

@Suite("DictationStore Regression Tests")
struct DictationStoreRegressionTests {
  @Test(
    "Rejected appendAudio on delivered or stale-claimed record does not leak empty audio directory")
  func rejectedAppendAudioDoesNotLeakAudioDirectory() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, staleAfter: 10, now: { clock.now })
      let owner1 = DictationOwner(kind: .app, instanceID: "app-1")
      let owner2 = DictationOwner(kind: .keyboard, instanceID: "kb-2")

      // Case 1: Delivered record (audio directory was already removed by finishDelivery).
      let deliveredClaim = try store.begin(owner: owner1, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x11, byteCount: 16), claim: deliveredClaim)
      try store.finishCapture(claim: deliveredClaim)
      try store.saveText(raw: "raw", final: "final", claim: deliveredClaim)
      try store.finishDelivery(claim: deliveredClaim)

      let deliveredAudioDir =
        rootURL
        .appendingPathComponent("audio", isDirectory: true)
        .appendingPathComponent(deliveredClaim.recordID.uuidString, isDirectory: true)
      #expect(FileManager.default.fileExists(atPath: deliveredAudioDir.path) == false)

      expectStoreError(
        .invalidStateTransition(
          recordID: deliveredClaim.recordID,
          from: .delivered,
          operation: "appendAudio"
        )
      ) {
        try store.appendAudio(makeEvenPCM(byte: 0x22, byteCount: 8), claim: deliveredClaim)
      }
      #expect(FileManager.default.fileExists(atPath: deliveredAudioDir.path) == false)

      // Case 2: Recording with no audio yet, taken over by owner2; stale appendAudio from owner1.
      let recordingClaim = try store.begin(owner: owner1, language: "en")
      clock.advance(by: 11)
      _ = try store.claim(id: recordingClaim.recordID, owner: owner2)

      let recordingAudioDir =
        rootURL
        .appendingPathComponent("audio", isDirectory: true)
        .appendingPathComponent(recordingClaim.recordID.uuidString, isDirectory: true)
      #expect(FileManager.default.fileExists(atPath: recordingAudioDir.path) == false)

      expectStoreError(
        .staleClaim(recordID: recordingClaim.recordID, expectedClaim: 2, actualClaim: 1)
      ) {
        try store.appendAudio(makeEvenPCM(byte: 0x33, byteCount: 8), claim: recordingClaim)
      }
      #expect(FileManager.default.fileExists(atPath: recordingAudioDir.path) == false)
    }
  }

  @Test("Missing or canceled record calls and purgeExpired do not leak orphan .lock files")
  func missingOrCanceledRecordDoesNotLeakLockFiles() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, staleAfter: 10, now: { clock.now })
      let owner = DictationOwner(kind: .app, instanceID: "app-1")

      let claim = try store.begin(owner: owner, language: "en")
      try store.cancel(claim: claim)

      let canceledLockURL =
        rootURL
        .appendingPathComponent("records", isDirectory: true)
        .appendingPathComponent("\(claim.recordID.uuidString).lock")
      #expect(FileManager.default.fileExists(atPath: canceledLockURL.path) == false)

      // Simulate a concurrent/late operation arriving after cancel deleted the record and lock file.
      expectStoreError(.recordNotFound(claim.recordID)) {
        try store.heartbeat(claim: claim)
      }
      let missingID = UUID()
      expectStoreError(.recordNotFound(missingID)) {
        _ = try store.claim(id: missingID, owner: owner)
      }

      clock.advance(by: 11)
      _ = try store.purgeExpired()

      let missingLockURL =
        rootURL
        .appendingPathComponent("records", isDirectory: true)
        .appendingPathComponent("\(missingID.uuidString).lock")
      #expect(FileManager.default.fileExists(atPath: canceledLockURL.path) == false)
      #expect(FileManager.default.fileExists(atPath: missingLockURL.path) == false)
    }
  }

  @Test("purgeExpired removes orphaned audio directory left behind on a .delivered record")
  func purgeExpiredRemovesOrphanedDeliveredAudioDirectory() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, staleAfter: 10, now: { clock.now })
      let owner = DictationOwner(kind: .app, instanceID: "app-1")

      // Create a delivered record and simulate a crash before finishDelivery removed audio/<id>/.
      let deliveredClaim = try store.begin(owner: owner, language: "en")
      try store.finishCapture(claim: deliveredClaim)
      try store.saveText(raw: "raw", final: "final", claim: deliveredClaim)
      try store.finishDelivery(claim: deliveredClaim)

      let orphanedAudioDir =
        rootURL
        .appendingPathComponent("audio", isDirectory: true)
        .appendingPathComponent(deliveredClaim.recordID.uuidString, isDirectory: true)
      try FileManager.default.createDirectory(
        at: orphanedAudioDir, withIntermediateDirectories: true)
      try makeEvenPCM(byte: 0xAA, byteCount: 16).write(
        to: orphanedAudioDir.appendingPathComponent("00000001.pcm")
      )
      #expect(FileManager.default.fileExists(atPath: orphanedAudioDir.path))

      // Control: a .ready record's audio must NOT be removed by purgeExpired.
      let readyClaim = try store.begin(owner: owner, language: "en")
      let readyAudio = makeEvenPCM(byte: 0xBB, byteCount: 16)
      try store.appendAudio(readyAudio, claim: readyClaim)
      try store.finishCapture(claim: readyClaim)
      try store.saveText(raw: "r2", final: "f2", claim: readyClaim)

      clock.advance(by: 11)
      let cleaned = try store.purgeExpired()
      #expect(cleaned >= 1)
      #expect(FileManager.default.fileExists(atPath: orphanedAudioDir.path) == false)
      #expect(try store.record(id: deliveredClaim.recordID)?.state == .delivered)
      #expect(try store.audio(id: readyClaim.recordID) == readyAudio)
    }
  }

  @Test(
    "Corrupt record JSON does not brick records() for valid siblings while record(id:) surfaces error"
  )
  func corruptRecordJSONDoesNotBrickRecordsListing() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, now: { clock.now })
      let owner = DictationOwner(kind: .app, instanceID: "app-1")

      let validClaimA = try store.begin(owner: owner, language: "en")
      clock.advance(by: 1)
      let validClaimB = try store.begin(owner: owner, language: "es")

      let corruptID = UUID()
      let corruptURL =
        rootURL
        .appendingPathComponent("records", isDirectory: true)
        .appendingPathComponent("\(corruptID.uuidString).json")
      try Data("{corrupt-json".utf8).write(to: corruptURL)

      let listed = try store.records()
      #expect(listed.map(\.id) == [validClaimB.recordID, validClaimA.recordID])

      var threwDecodeError = false
      do {
        _ = try store.record(id: corruptID)
      } catch is DecodingError {
        threwDecodeError = true
      } catch {
        Issue.record("Expected DecodingError for corrupt JSON, got \(error)")
      }
      #expect(threwDecodeError)
    }
  }

  @Test("Bounded flock timeout throws DictationStoreError.busy within deadline when lock is held")
  func lockTimeoutThrowsBusyWithinShortDeadline() throws {
    try withTemporaryStoreDirectory { rootURL in
      let store = DictationStore(rootURL: rootURL, lockTimeout: 0.05)
      let owner = DictationOwner(kind: .app, instanceID: "app-1")
      let claim = try store.begin(owner: owner, language: "en")

      let lockURL =
        rootURL
        .appendingPathComponent("records", isDirectory: true)
        .appendingPathComponent("\(claim.recordID.uuidString).lock")

      let fd = lockURL.path.withCString { path in
        Foundation.open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
      }
      try #require(fd >= 0)
      defer { close(fd) }

      try #require(flock(fd, LOCK_EX) == 0)
      var unlocked = false
      defer {
        if !unlocked {
          _ = flock(fd, LOCK_UN)
        }
      }

      let start = ProcessInfo.processInfo.systemUptime
      expectStoreError(.busy(recordID: claim.recordID)) {
        try store.heartbeat(claim: claim)
      }
      let elapsed = ProcessInfo.processInfo.systemUptime - start
      #expect(elapsed < 0.5)

      #expect(flock(fd, LOCK_UN) == 0)
      unlocked = true

      try store.heartbeat(claim: claim)
    }
  }

  @Test(
    "Expiring activity callback aborts immediately and mid-flock-wait with DictationStoreError.busy"
  )
  func expiringActivityAbortsWithBusy() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let seedStore = DictationStore(rootURL: rootURL, now: { clock.now })
      let owner = DictationOwner(kind: .app, instanceID: "app-1")
      let claim = try seedStore.begin(owner: owner, language: "en")
      let initialRecord = try #require(try seedStore.record(id: claim.recordID))

      // Case 1: System invokes handler(true) before work begins -> aborts immediately with .busy.
      let immediateExpiredStore = DictationStore(
        rootURL: rootURL,
        lockTimeout: 5.0,
        expiringActivityRunner: { _, handler in
          handler(true)
        },
        now: { clock.now }
      )
      let immediateStart = ProcessInfo.processInfo.systemUptime
      clock.advance(by: 5)
      expectStoreError(.busy(recordID: claim.recordID)) {
        try immediateExpiredStore.heartbeat(claim: claim)
      }
      #expect(ProcessInfo.processInfo.systemUptime - immediateStart < 0.5)
      #expect(try seedStore.record(id: claim.recordID) == initialRecord)

      // Case 2: System grants activity (handler(false)), then expires (handler(true)) while flock is held.
      let lockURL =
        rootURL
        .appendingPathComponent("records", isDirectory: true)
        .appendingPathComponent("\(claim.recordID.uuidString).lock")
      let fd = lockURL.path.withCString { path in
        Foundation.open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
      }
      try #require(fd >= 0)
      defer { close(fd) }

      try #require(flock(fd, LOCK_EX) == 0)
      var unlocked = false
      defer {
        if !unlocked {
          _ = flock(fd, LOCK_UN)
        }
      }

      let midWaitExpiredStore = DictationStore(
        rootURL: rootURL,
        lockTimeout: 5.0,
        expiringActivityRunner: { _, handler in
          DispatchQueue.global(qos: .userInitiated).async {
            handler(false)
          }
          // test-fixture-timer: simulates iOS expiring the background assertion while waiting on flock.
          DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + .milliseconds(25))
          {
            handler(true)
          }
        },
        now: { clock.now }
      )

      let midWaitStart = ProcessInfo.processInfo.systemUptime
      expectStoreError(.busy(recordID: claim.recordID)) {
        try midWaitExpiredStore.heartbeat(claim: claim)
      }
      let midWaitElapsed = ProcessInfo.processInfo.systemUptime - midWaitStart
      #expect(midWaitElapsed < 1.0)
      #expect(try seedStore.record(id: claim.recordID) == initialRecord)

      #expect(flock(fd, LOCK_UN) == 0)
      unlocked = true
    }
  }

  @Test("DictationRecord decodes legacy JSON with snippets nil and round-trips snippets")
  func dictationRecordSnippetsSerialization() throws {
    let legacyJSON = """
      {
        "schemaVersion": 1,
        "id": "11111111-2222-3333-4444-555555555555",
        "createdAt": 800000000,
        "updatedAt": 800000000,
        "heartbeatAt": 800000000,
        "owner": { "kind": "keyboard", "instanceID": "kb-1" },
        "claimNumber": 1,
        "state": "delivered",
        "language": "en_US",
        "rawText": "hello",
        "finalText": "Hello.",
        "audioByteCount": 0
      }
      """
    let decoded = try JSONDecoder().decode(DictationRecord.self, from: Data(legacyJSON.utf8))
    #expect(decoded.snippets == nil)

    let edge = SnippetPresence(any: true, atStart: true, atEnd: false)
    try withTemporaryStoreDirectory { rootURL in
      let store = DictationStore(rootURL: rootURL, staleAfter: 10)
      let owner = DictationOwner(kind: .keyboard, instanceID: "kb-1")
      let c1 = try store.begin(owner: owner, language: "en_US")
      try store.finishCapture(claim: c1)
      try store.saveText(raw: "r", final: "f", claim: c1, snippets: edge)
      #expect(try store.record(id: c1.recordID)?.snippets == edge)

      let c2 = try store.begin(owner: owner, language: "en_US")
      try store.finishCapture(claim: c2)
      try store.finishDelivery(claim: c2, raw: "r2", final: "f2", snippets: edge)
      #expect(try store.record(id: c2.recordID)?.snippets == edge)
    }
  }
}
