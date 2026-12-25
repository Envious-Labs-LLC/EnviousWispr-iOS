import EnviousWisprCore
import Foundation
import Testing

@Suite("DictationStore Crash, Heartbeat, and Delivery Recovery")
struct DictationStoreRecoveryTests {
  @Test("Unfinalized .tmp audio pieces are ignored while committed pieces stay intact")
  func unfinalizedTmpAudioPiecesAreIgnored() throws {
    try withTemporaryStoreDirectory { rootURL in
      let store = DictationStore(rootURL: rootURL)
      let owner = DictationOwner(kind: .app, instanceID: "app-1")
      let claim = try store.begin(owner: owner, language: "en")

      let committed = makeEvenPCM(byte: 0x2A, byteCount: 24)
      try store.appendAudio(committed, claim: claim)

      let audioDir =
        rootURL
        .appendingPathComponent("audio", isDirectory: true)
        .appendingPathComponent(claim.recordID.uuidString, isDirectory: true)
      let orphanTmp = audioDir.appendingPathComponent(".piece.aborted.tmp")
      let namedTmp = audioDir.appendingPathComponent("00000002.pcm.tmp")
      try Data([0xFF, 0xEE, 0xDD]).write(to: orphanTmp)
      try Data([0xAA, 0xBB]).write(to: namedTmp)

      let pieces = try store.audioPieceURLs(id: claim.recordID)
      #expect(pieces.map(\.lastPathComponent) == ["00000001.pcm"])
      #expect(try store.audio(id: claim.recordID) == committed)
    }
  }

  @Test(
    "Active recording/captured/delivering locks reject < staleAfter and allow >= staleAfter takeover"
  )
  func activeHeartbeatProtectionAndStaleTakeover() throws {
    for targetState in [DictationState.recording, .captured] {
      try withTemporaryStoreDirectory { rootURL in
        let clock = TestClock()
        let store = DictationStore(rootURL: rootURL, staleAfter: 10, now: { clock.now })
        let owner1 = DictationOwner(kind: .app, instanceID: "app-1")
        let owner2 = DictationOwner(kind: .app, instanceID: "app-2")

        let claim1 = try store.begin(owner: owner1, language: "en")
        if targetState == .captured {
          clock.advance(by: 1)
          try store.finishCapture(claim: claim1)
        }

        // Advance 9s (< 10s staleAfter) -> rejected.
        clock.advance(by: 9)
        expectStoreError(
          .activeRecordLockedByAnotherOwner(recordID: claim1.recordID, currentState: targetState)
        ) {
          _ = try store.claim(id: claim1.recordID, owner: owner2)
        }

        // Heartbeat resets staleness window.
        try store.heartbeat(claim: claim1)
        clock.advance(by: 9)
        expectStoreError(
          .activeRecordLockedByAnotherOwner(recordID: claim1.recordID, currentState: targetState)
        ) {
          _ = try store.claim(id: claim1.recordID, owner: owner2)
        }

        // Advance past staleAfter -> takeover succeeds with incremented claimNumber.
        clock.advance(by: 1)
        let claim2 = try store.claim(id: claim1.recordID, owner: owner2)
        #expect(claim2.claimNumber == 2)
        #expect(claim2.owner == owner2)

        let updated = try #require(try store.record(id: claim1.recordID))
        #expect(updated.claimNumber == 2)
        #expect(updated.owner == owner2)
        #expect(updated.state == targetState)
      }
    }
  }

  @Test("Ready and failed records are claimable immediately without waiting for staleAfter")
  func readyAndFailedClaimableImmediately() throws {
    for terminalishState in [DictationState.ready, .failed] {
      try withTemporaryStoreDirectory { rootURL in
        let clock = TestClock()
        let store = DictationStore(rootURL: rootURL, staleAfter: 10, now: { clock.now })
        let appOwner = DictationOwner(kind: .app, instanceID: "app-1")
        let kbOwner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

        let claim1 = try store.begin(owner: appOwner, language: "en")
        try store.appendAudio(makeEvenPCM(byte: 0x12, byteCount: 16), claim: claim1)

        if terminalishState == .ready {
          try store.finishCapture(claim: claim1)
          try store.saveText(raw: "raw", final: "final", claim: claim1)
        } else {
          try store.fail(reason: "asr timeout", claim: claim1)
        }

        // 0 seconds elapsed since last update/heartbeat.
        let claim2 = try store.claim(id: claim1.recordID, owner: kbOwner)
        #expect(claim2.claimNumber == 2)
        #expect(claim2.owner == kbOwner)
        #expect(try store.record(id: claim1.recordID)?.state == terminalishState)
      }
    }
  }

  @Test("Restarted keyboard with new instanceID is rejected when using old claim")
  func restartedKeyboardWithNewInstanceIDRejectedOnOldClaim() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, staleAfter: 10, now: { clock.now })
      let kbInstance1 = DictationOwner(kind: .keyboard, instanceID: UUID())
      let kbInstance2 = DictationOwner(kind: .keyboard, instanceID: UUID())
      #expect(kbInstance1.instanceID != kbInstance2.instanceID)

      let oldClaim = try store.begin(owner: kbInstance1, language: "en")
      try store.finishCapture(claim: oldClaim)
      try store.saveText(raw: "r", final: "f", claim: oldClaim)

      let forgedFromNewProcess = DictationClaim(
        recordID: oldClaim.recordID,
        owner: kbInstance2,
        claimNumber: oldClaim.claimNumber
      )
      expectStoreError(.ownerMismatch(recordID: oldClaim.recordID)) {
        try store.beginDelivery(claim: forgedFromNewProcess)
      }

      // Re-claiming as kbInstance2 issues claimNumber 2; oldClaim is now stale.
      let newClaim = try store.claim(id: oldClaim.recordID, owner: kbInstance2)
      #expect(newClaim.claimNumber == 2)
      expectStoreError(
        .staleClaim(recordID: oldClaim.recordID, expectedClaim: 2, actualClaim: 1)
      ) {
        try store.beginDelivery(claim: oldClaim)
      }

      try store.beginDelivery(claim: newClaim)
      try store.finishDelivery(claim: newClaim)
      #expect(try store.record(id: oldClaim.recordID)?.state == .delivered)
    }
  }

  @Test("Mid-delivery recovery requires explicit force and preserves .delivering state")
  func midDeliveryRecoveryRequiresExplicitForce() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, staleAfter: 10, now: { clock.now })
      let kb1 = DictationOwner(kind: .keyboard, instanceID: "kb-1")
      let kb2 = DictationOwner(kind: .keyboard, instanceID: "kb-2")

      let claim1 = try store.begin(owner: kb1, language: "en")
      try store.finishCapture(claim: claim1)
      try store.saveText(raw: "raw", final: "final", claim: claim1)
      try store.beginDelivery(claim: claim1)

      // < staleAfter: active lock error even with forceUserDeliveryRecovery = true.
      clock.advance(by: 5)
      expectStoreError(
        .activeRecordLockedByAnotherOwner(recordID: claim1.recordID, currentState: .delivering)
      ) {
        _ = try store.claim(id: claim1.recordID, owner: kb2, forceUserDeliveryRecovery: false)
      }
      expectStoreError(
        .activeRecordLockedByAnotherOwner(recordID: claim1.recordID, currentState: .delivering)
      ) {
        _ = try store.claim(id: claim1.recordID, owner: kb2, forceUserDeliveryRecovery: true)
      }

      // >= staleAfter without force -> deliveryRecoveryRequiresExplicitForce.
      clock.advance(by: 5)
      expectStoreError(.deliveryRecoveryRequiresExplicitForce(recordID: claim1.recordID)) {
        _ = try store.claim(id: claim1.recordID, owner: kb2, forceUserDeliveryRecovery: false)
      }

      // >= staleAfter WITH force -> succeeds and preserves .delivering (never resets to .ready).
      let forcedClaim = try store.claim(
        id: claim1.recordID,
        owner: kb2,
        forceUserDeliveryRecovery: true
      )
      #expect(forcedClaim.claimNumber == 2)
      #expect(forcedClaim.owner == kb2)
      #expect(try store.record(id: claim1.recordID)?.state == .delivering)

      try store.finishDelivery(claim: forcedClaim)
      #expect(try store.record(id: claim1.recordID)?.state == .delivered)
    }
  }

  @Test("forceUserDeliveryRecovery: true is rejected on all non-delivering states")
  func forceUserDeliveryRecoveryRejectedOnNonDeliveringStates() throws {
    let nonDeliveringStates: [DictationState] = [
      .recording, .captured, .ready, .failed, .delivered,
    ]

    for state in nonDeliveringStates {
      try withTemporaryStoreDirectory { rootURL in
        let clock = TestClock()
        let store = DictationStore(rootURL: rootURL, staleAfter: 10, now: { clock.now })
        let owner1 = DictationOwner(kind: .app, instanceID: "app-1")
        let owner2 = DictationOwner(kind: .keyboard, instanceID: "kb-2")

        let claim = try store.begin(owner: owner1, language: "en")
        switch state {
        case .recording:
          break
        case .captured:
          try store.finishCapture(claim: claim)
        case .ready:
          try store.finishCapture(claim: claim)
          try store.saveText(raw: "r", final: "f", claim: claim)
        case .failed:
          try store.fail(reason: "err", claim: claim)
        case .delivered:
          try store.finishCapture(claim: claim)
          try store.saveText(raw: "r", final: "f", claim: claim)
          try store.finishDelivery(claim: claim)
        case .delivering:
          Issue.record("Unexpected .delivering state in non-delivering test")
        }

        clock.advance(by: 20)
        expectStoreError(
          .invalidStateTransition(
            recordID: claim.recordID,
            from: state,
            operation: "claim(forceUserDeliveryRecovery: true)"
          )
        ) {
          _ = try store.claim(
            id: claim.recordID,
            owner: owner2,
            forceUserDeliveryRecovery: true
          )
        }
      }
    }
  }

  @Test("Copy/Dismiss on .ready finishes delivery directly and deletes audio immediately")
  func finishDeliveryDirectlyFromReady() throws {
    try withTemporaryStoreDirectory { rootURL in
      let store = DictationStore(rootURL: rootURL)
      let owner = DictationOwner(kind: .app, instanceID: "app-1")
      let claim = try store.begin(owner: owner, language: "en")

      try store.appendAudio(makeEvenPCM(byte: 0x3C, byteCount: 32), claim: claim)
      try store.finishCapture(claim: claim)
      try store.saveText(raw: "raw", final: "copied text", claim: claim)

      try store.finishDelivery(claim: claim)

      let record = try #require(try store.record(id: claim.recordID))
      #expect(record.state == .delivered)
      #expect(record.finalText == "copied text")
      #expect(try store.audioPieceURLs(id: claim.recordID).isEmpty)
      #expect(try store.audio(id: claim.recordID).isEmpty)
    }
  }

  @Test(
    "fail retains audio; purgeExpired removes failed audio >= retentionInterval and orphan .tmp files"
  )
  func failRetainsAudioAndPurgeExpiredCleansExpiredAndOrphans() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let retention: TimeInterval = 7 * 86_400
      let staleAfter: TimeInterval = 10
      let store = DictationStore(
        rootURL: rootURL,
        staleAfter: staleAfter,
        retentionInterval: retention,
        now: { clock.now }
      )
      let owner = DictationOwner(kind: .app, instanceID: "app-1")

      let oldFailed = try store.begin(owner: owner, language: "en")
      let oldAudio = makeEvenPCM(byte: 0x77, byteCount: 16)
      try store.appendAudio(oldAudio, claim: oldFailed)
      try store.fail(reason: "network down", claim: oldFailed)

      // Failed record keeps audio immediately after failure.
      #expect(try store.audio(id: oldFailed.recordID) == oldAudio)

      // Advance 6 days, create a second failed record so it is < 7 days old at day 7.
      clock.advance(by: 6 * 86_400)
      let recentFailed = try store.begin(owner: owner, language: "en")
      let recentAudio = makeEvenPCM(byte: 0x88, byteCount: 16)
      try store.appendAudio(recentAudio, claim: recentFailed)
      try store.fail(reason: "model busy", claim: recentFailed)

      // Place orphan .tmp files in records/ and audio/<recentFailed>/ with past mtime.
      let orphanRecordTmp =
        rootURL
        .appendingPathComponent("records", isDirectory: true)
        .appendingPathComponent(".orphan.tmp")
      let orphanAudioTmp =
        rootURL
        .appendingPathComponent("audio", isDirectory: true)
        .appendingPathComponent(recentFailed.recordID.uuidString, isDirectory: true)
        .appendingPathComponent(".piece.orphan.tmp")
      try Data("stale".utf8).write(to: orphanRecordTmp)
      try Data([0x01, 0x02]).write(to: orphanAudioTmp)
      let staleFileDate = clock.now.addingTimeInterval(86_400 - staleAfter - 5)
      try FileManager.default.setAttributes(
        [.modificationDate: staleFileDate], ofItemAtPath: orphanRecordTmp.path)
      try FileManager.default.setAttributes(
        [.modificationDate: staleFileDate], ofItemAtPath: orphanAudioTmp.path)

      // Advance +1 day: oldFailed is exactly 7 days old, recentFailed is 1 day old.
      clock.advance(by: 86_400)
      let cleaned = try store.purgeExpired()
      #expect(cleaned == 3)

      // Old failed record (JSON, lock file, and audio directory) completely removed at 7 days.
      #expect(try store.record(id: oldFailed.recordID) == nil)
      let oldRecordJSON =
        rootURL
        .appendingPathComponent("records", isDirectory: true)
        .appendingPathComponent("\(oldFailed.recordID.uuidString).json")
      let oldRecordLock =
        rootURL
        .appendingPathComponent("records", isDirectory: true)
        .appendingPathComponent("\(oldFailed.recordID.uuidString).lock")
      let oldAudioDir =
        rootURL
        .appendingPathComponent("audio", isDirectory: true)
        .appendingPathComponent(oldFailed.recordID.uuidString, isDirectory: true)
      #expect(FileManager.default.fileExists(atPath: oldRecordJSON.path) == false)
      #expect(FileManager.default.fileExists(atPath: oldRecordLock.path) == false)
      #expect(FileManager.default.fileExists(atPath: oldAudioDir.path) == false)

      // Recent failed audio (< 7 days) preserved.
      #expect(try store.record(id: recentFailed.recordID)?.state == .failed)
      #expect(try store.audio(id: recentFailed.recordID) == recentAudio)

      // Orphan .tmp files removed.
      #expect(FileManager.default.fileExists(atPath: orphanRecordTmp.path) == false)
      #expect(FileManager.default.fileExists(atPath: orphanAudioTmp.path) == false)
    }
  }

  @Test(
    "purgeExpired removes zero-audio expired .failed records while keeping aged .ready and .delivered records"
  )
  func purgeExpiredRemovesZeroAudioFailedWhileKeepingReadyAndDelivered() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let retention: TimeInterval = 7 * 86_400
      let store = DictationStore(
        rootURL: rootURL,
        staleAfter: 10,
        retentionInterval: retention,
        now: { clock.now }
      )
      let owner = DictationOwner(kind: .app, instanceID: "app-1")

      // 0-audio .failed record
      let zeroAudioFailed = try store.begin(owner: owner, language: "en")
      try store.fail(reason: "mic permission denied", claim: zeroAudioFailed)

      // Aged .ready record (with audio)
      let agedReady = try store.begin(owner: owner, language: "en")
      let readyAudio = makeEvenPCM(byte: 0x19, byteCount: 16)
      try store.appendAudio(readyAudio, claim: agedReady)
      try store.finishCapture(claim: agedReady)
      try store.saveText(raw: "aged raw", final: "Aged ready.", claim: agedReady)

      // Aged .delivered record
      let agedDelivered = try store.begin(owner: owner, language: "en")
      try store.finishCapture(claim: agedDelivered)
      try store.saveText(raw: "aged deliv", final: "Aged delivered.", claim: agedDelivered)
      try store.finishDelivery(claim: agedDelivered)

      clock.advance(by: retention + 1)

      let cleaned = try store.purgeExpired()
      #expect(cleaned == 1)

      #expect(try store.record(id: zeroAudioFailed.recordID) == nil)
      let failedJSON =
        rootURL
        .appendingPathComponent("records", isDirectory: true)
        .appendingPathComponent("\(zeroAudioFailed.recordID.uuidString).json")
      let failedLock =
        rootURL
        .appendingPathComponent("records", isDirectory: true)
        .appendingPathComponent("\(zeroAudioFailed.recordID.uuidString).lock")
      #expect(FileManager.default.fileExists(atPath: failedJSON.path) == false)
      #expect(FileManager.default.fileExists(atPath: failedLock.path) == false)

      #expect(try store.record(id: agedReady.recordID)?.state == .ready)
      #expect(try store.audio(id: agedReady.recordID) == readyAudio)
      #expect(try store.record(id: agedDelivered.recordID)?.state == .delivered)
    }
  }
}
