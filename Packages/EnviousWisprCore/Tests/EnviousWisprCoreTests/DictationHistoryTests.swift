import EnviousWisprCore
import Foundation
import Testing

@Suite("DictationHistory")
struct DictationHistoryTests {
  private func expectHistoryError(
    _ expected: DictationHistoryError,
    sourceLocation: SourceLocation = #_sourceLocation,
    operation: () throws -> Void
  ) {
    do {
      try operation()
      Issue.record(
        "Expected DictationHistoryError.\(expected), but operation succeeded",
        sourceLocation: sourceLocation
      )
    } catch let actual as DictationHistoryError {
      #expect(actual == expected, sourceLocation: sourceLocation)
    } catch {
      Issue.record(
        "Expected DictationHistoryError.\(expected), got \(error)",
        sourceLocation: sourceLocation
      )
    }
  }

  @Test("init?(appGroup:) returns nil for empty identifier")
  func failableAppGroupInitializer() {
    #expect(DictationHistory(appGroup: "") == nil)
  }

  @Test(
    "items(now:) lists delivered and pending records newest first, excludes .active, and computes status and audio expiry"
  )
  func itemsListsBothFoldersExcludesActiveAndComputesStatus() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let retention: TimeInterval = 7 * 86_400
      let store = DictationStore(
        rootURL: rootURL,
        staleAfter: 10,
        retentionInterval: retention,
        now: { clock.now }
      )
      let history = DictationHistory(
        store: store,
        owner: DictationOwner(kind: .app, instanceID: "history-app")
      )
      let kbOwner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

      // 1. Interrupted recording (stale >= 10s) with audio
      let interruptedClaim = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x01, byteCount: 16), claim: interruptedClaim)
      clock.advance(by: 12)

      // 2. Failed with saved audio
      let failedWithAudioClaim = try store.begin(owner: kbOwner, language: "es")
      try store.appendAudio(makeEvenPCM(byte: 0x02, byteCount: 24), claim: failedWithAudioClaim)
      clock.advance(by: 1)
      try store.fail(reason: "Network Timeout", claim: failedWithAudioClaim)
      let failedWithAudioAt = clock.now

      // 3. Failed without saved audio
      clock.advance(by: 1)
      let failedNoAudioClaim = try store.begin(owner: kbOwner, language: "en")
      try store.fail(reason: "Mic unavailable", claim: failedNoAudioClaim)

      // 4. Ready to insert (still has saved audio until delivered)
      clock.advance(by: 1)
      let readyClaim = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x03, byteCount: 20), claim: readyClaim)
      try store.finishCapture(claim: readyClaim)
      try store.saveText(raw: "meeting at cafe", final: "Meeting at Café.", claim: readyClaim)

      // 5. Delivery uncertain (.delivering)
      clock.advance(by: 1)
      let deliveringClaim = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: deliveringClaim)
      try store.saveText(raw: "delivering raw", final: "Delivering final", claim: deliveringClaim)
      try store.beginDelivery(claim: deliveringClaim)

      // 6. Delivered (stored in delivered/<id>.json)
      clock.advance(by: 1)
      let deliveredClaim = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x04, byteCount: 16), claim: deliveredClaim)
      try store.finishCapture(claim: deliveredClaim)
      try store.saveText(raw: "raw alpha bravo", final: "Final Alpha Bravo.", claim: deliveredClaim)
      try store.finishDelivery(claim: deliveredClaim)

      // 7. Active fresh recording (< 10s) - excluded from items(now:)
      clock.advance(by: 1)
      let activeClaim = try store.begin(owner: kbOwner, language: "en")

      let checkNow = clock.now
      let items = try history.items(now: checkNow)
      #expect(
        items.map(\.id) == [
          deliveredClaim.recordID,
          deliveringClaim.recordID,
          readyClaim.recordID,
          failedNoAudioClaim.recordID,
          failedWithAudioClaim.recordID,
          interruptedClaim.recordID,
        ]
      )
      #expect(
        items.map(\.status) == [
          .delivered,
          .deliveryUncertain,
          .readyToInsert,
          .failed,
          .failed,
          .interrupted,
        ]
      )

      let deliveredItem = try #require(items.first { $0.id == deliveredClaim.recordID })
      #expect(deliveredItem.hasSavedAudio == false)
      #expect(deliveredItem.audioExpiresAt == nil)
      #expect(deliveredItem.displayText == "Final Alpha Bravo.")
      #expect(deliveredItem.canRetryTranscription == false)
      #expect(deliveredItem.canReprocessText == true)

      let readyItem = try #require(items.first { $0.id == readyClaim.recordID })
      #expect(readyItem.hasSavedAudio == true)
      #expect(readyItem.audioExpiresAt == nil)
      #expect(readyItem.displayText == "Meeting at Café.")
      #expect(readyItem.canRetryTranscription == false)
      #expect(readyItem.canReprocessText == true)

      let failedWithAudio = try #require(items.first { $0.id == failedWithAudioClaim.recordID })
      #expect(failedWithAudio.hasSavedAudio == true)
      #expect(failedWithAudio.audioExpiresAt == failedWithAudioAt.addingTimeInterval(retention))
      #expect(failedWithAudio.canRetryTranscription == true)
      #expect(failedWithAudio.canReprocessText == false)

      let failedNoAudio = try #require(items.first { $0.id == failedNoAudioClaim.recordID })
      #expect(failedNoAudio.hasSavedAudio == false)
      #expect(failedNoAudio.audioExpiresAt == nil)
      #expect(failedNoAudio.canRetryTranscription == false)

      let interruptedItem = try #require(items.first { $0.id == interruptedClaim.recordID })
      #expect(interruptedItem.hasSavedAudio == true)
      #expect(interruptedItem.canRetryTranscription == true)

      let activeItem = try #require(try history.item(id: activeClaim.recordID, now: checkNow))
      #expect(activeItem.status == .active)
      #expect(try history.item(id: UUID(), now: checkNow) == nil)
    }
  }

  @Test("beginAudioRetry claims audio when present and rejects missing audio without bumping claim")
  func beginAudioRetryBehavior() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, staleAfter: 10, now: { clock.now })
      let historyOwner = DictationOwner(kind: .app, instanceID: "history-app")
      let history = DictationHistory(store: store, owner: historyOwner)
      let kbOwner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

      // Unknown ID throws recordNotFound.
      let missingID = UUID()
      expectStoreError(.recordNotFound(missingID)) {
        _ = try history.beginAudioRetry(id: missingID)
      }

      // Failed record WITH audio succeeds.
      let failedWithAudioClaim = try store.begin(owner: kbOwner, language: "fr-FR")
      let audioBytes = makeEvenPCM(byte: 0x3A, byteCount: 64)
      try store.appendAudio(audioBytes, claim: failedWithAudioClaim)
      try store.fail(reason: "offline", claim: failedWithAudioClaim)

      let retry = try history.beginAudioRetry(id: failedWithAudioClaim.recordID)
      #expect(retry.claim.owner == historyOwner)
      #expect(retry.claim.claimNumber == 2)
      #expect(retry.audio == audioBytes)
      #expect(retry.language == "fr-FR")

      // Failed record WITHOUT audio throws .noSavedAudio without bumping claimNumber.
      let failedNoAudioClaim = try store.begin(owner: kbOwner, language: "en")
      try store.fail(reason: "empty mic", claim: failedNoAudioClaim)

      expectHistoryError(.noSavedAudio(failedNoAudioClaim.recordID)) {
        _ = try history.beginAudioRetry(id: failedNoAudioClaim.recordID)
      }
      let untouched = try #require(try store.record(id: failedNoAudioClaim.recordID))
      #expect(untouched.claimNumber == 1)

      // Delivered record throws .invalidState.
      let deliveredClaim = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: deliveredClaim)
      try store.saveText(raw: "r", final: "f", claim: deliveredClaim)
      try store.finishDelivery(claim: deliveredClaim)

      expectHistoryError(.invalidState(recordID: deliveredClaim.recordID, state: .delivered)) {
        _ = try history.beginAudioRetry(id: deliveredClaim.recordID)
      }

      // A record with words throws .invalidState, and stays with whoever offers them.
      let readyClaim = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x4A, byteCount: 16), claim: readyClaim)
      try store.finishCapture(claim: readyClaim)
      try store.saveText(raw: "r", final: "f", claim: readyClaim)
      expectHistoryError(.invalidState(recordID: readyClaim.recordID, state: .ready)) {
        _ = try history.beginAudioRetry(id: readyClaim.recordID)
      }
      try store.finishDelivery(claim: readyClaim)

      // Fresh active recording throws .activeRecordLockedByAnotherOwner.
      let activeClaim = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x4B, byteCount: 16), claim: activeClaim)
      expectStoreError(
        .activeRecordLockedByAnotherOwner(recordID: activeClaim.recordID, currentState: .recording)
      ) {
        _ = try history.beginAudioRetry(id: activeClaim.recordID)
      }
    }
  }

  @Test(
    "beginAudioRetry on stale .recording transitions to .captured so saveText and finishDelivery succeed"
  )
  func beginAudioRetryOnStaleRecordingTransitionsToCaptured() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, staleAfter: 10, now: { clock.now })
      let history = DictationHistory(
        store: store,
        owner: DictationOwner(kind: .app, instanceID: "history-app")
      )
      let kbOwner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

      // Path A: stale .recording -> beginAudioRetry -> saveText
      let claimA = try store.begin(owner: kbOwner, language: "en-US")
      let audioA = makeEvenPCM(byte: 0x21, byteCount: 32)
      try store.appendAudio(audioA, claim: claimA)
      clock.advance(by: 12)

      let retryA = try history.beginAudioRetry(id: claimA.recordID)
      #expect(retryA.audio == audioA)
      #expect(try store.record(id: claimA.recordID)?.state == .captured)

      try store.saveText(raw: "retried raw", final: "Retried final.", claim: retryA.claim)
      let savedA = try #require(try store.record(id: claimA.recordID))
      #expect(savedA.state == .ready)
      #expect(savedA.finalText == "Retried final.")

      // Path B: stale .recording -> beginAudioRetry -> finishDelivery(claim:raw:final:)
      let claimB = try store.begin(owner: kbOwner, language: "en-US")
      let audioB = makeEvenPCM(byte: 0x22, byteCount: 32)
      try store.appendAudio(audioB, claim: claimB)
      clock.advance(by: 12)

      let retryB = try history.beginAudioRetry(id: claimB.recordID)
      #expect(retryB.audio == audioB)
      #expect(try store.record(id: claimB.recordID)?.state == .captured)

      try store.finishDelivery(claim: retryB.claim, raw: "direct raw", final: "Direct final.")
      let deliveredB = try #require(try store.record(id: claimB.recordID))
      #expect(deliveredB.state == .delivered)
      #expect(deliveredB.rawText == "direct raw")
      #expect(deliveredB.finalText == "Direct final.")
      let piecesB = try store.audioPieceURLs(id: claimB.recordID)
      #expect(piecesB.isEmpty)
    }
  }

  @Test("purgeExpired removes expired .failed records while keeping recent .failed and .delivered")
  func purgeExpiredViaHistory() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let retention: TimeInterval = 7 * 86_400
      let store = DictationStore(
        rootURL: rootURL,
        staleAfter: 10,
        retentionInterval: retention,
        now: { clock.now }
      )
      let history = DictationHistory(store: store, owner: DictationOwner(kind: .app))
      let kbOwner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

      let expiredFailed = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x10, byteCount: 16), claim: expiredFailed)
      try store.fail(reason: "old failure", claim: expiredFailed)

      let agedDelivered = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: agedDelivered)
      try store.saveText(raw: "old deliv", final: "Old delivered.", claim: agedDelivered)
      try store.finishDelivery(claim: agedDelivered)

      clock.advance(by: retention + 1)

      let recentFailed = try store.begin(owner: kbOwner, language: "en")
      let recentAudio = makeEvenPCM(byte: 0x20, byteCount: 16)
      try store.appendAudio(recentAudio, claim: recentFailed)
      try store.fail(reason: "recent failure", claim: recentFailed)

      let purged = try history.purgeExpired(now: clock.now)
      #expect(purged == 1)
      #expect(try store.record(id: expiredFailed.recordID) == nil)
      #expect(try store.record(id: agedDelivered.recordID)?.state == .delivered)
      #expect(try store.record(id: recentFailed.recordID)?.state == .failed)
      #expect(try store.audio(id: recentFailed.recordID) == recentAudio)
    }
  }

  // MARK: - Delivered Folder Isolation, Recovery, Re-polish, and Fast Deletion

  @Test("store.records() and store.purgeExpired() never enumerate or open delivered/")
  func deliveredFolderIsolationProof() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(
        rootURL: rootURL,
        staleAfter: 10,
        retentionInterval: 7 * 86_400,
        now: { clock.now }
      )
      let owner = DictationOwner(kind: .app, instanceID: "app-1")

      let deliveredClaim = try store.begin(owner: owner, language: "en")
      try store.finishCapture(claim: deliveredClaim)
      try store.saveText(raw: "done", final: "Done.", claim: deliveredClaim)
      try store.finishDelivery(claim: deliveredClaim)

      let readyClaim = try store.begin(owner: owner, language: "en")
      try store.finishCapture(claim: readyClaim)
      try store.saveText(raw: "pending", final: "Pending.", claim: readyClaim)

      let deliveredDir = rootURL.appendingPathComponent("delivered", isDirectory: true)
      let deliveredJSON = deliveredDir.appendingPathComponent(
        "\(deliveredClaim.recordID.uuidString).json")

      try FileManager.default.setAttributes(
        [.posixPermissions: 0o000], ofItemAtPath: deliveredJSON.path)
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o111], ofItemAtPath: deliveredDir.path)
      defer {
        try? FileManager.default.setAttributes(
          [.posixPermissions: 0o700], ofItemAtPath: deliveredDir.path)
        try? FileManager.default.setAttributes(
          [.posixPermissions: 0o600], ofItemAtPath: deliveredJSON.path)
      }

      let activePending = try store.records()
      #expect(activePending.map(\.id) == [readyClaim.recordID])

      clock.advance(by: 30)
      #expect(try store.purgeExpired() == 0)
    }
  }

  @Test(
    "Mid-crash duplicate in both records/ and delivered/ resolves cleanly to .delivered and purges leftover"
  )
  func midCrashDuplicateRecovery() throws {
    try withTemporaryStoreDirectory { rootURL in
      let store = DictationStore(rootURL: rootURL)
      let history = DictationHistory(store: store, owner: DictationOwner(kind: .app))
      let owner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

      let claim = try store.begin(owner: owner, language: "en")
      let pcm = makeEvenPCM(byte: 0x2A, byteCount: 16)
      try store.appendAudio(pcm, claim: claim)
      try store.finishCapture(claim: claim)
      try store.saveText(raw: "crash dup", final: "Crash dup.", claim: claim)

      let pendingJSON =
        rootURL
        .appendingPathComponent("records", isDirectory: true)
        .appendingPathComponent("\(claim.recordID.uuidString).json")
      let savedPendingBytes = try Data(contentsOf: pendingJSON)

      // Move cleanly into delivered/, then re-create leftover records/<id>.json + audio/<id>/ to simulate mid-move crash.
      try store.finishDelivery(claim: claim)
      try savedPendingBytes.write(to: pendingJSON, options: .atomic)
      let leftoverAudioDir =
        rootURL
        .appendingPathComponent("audio", isDirectory: true)
        .appendingPathComponent(claim.recordID.uuidString, isDirectory: true)
      try FileManager.default.createDirectory(
        at: leftoverAudioDir, withIntermediateDirectories: true)
      try pcm.write(to: leftoverAudioDir.appendingPathComponent("00000001.pcm"), options: .atomic)

      #expect(try store.record(id: claim.recordID)?.state == .delivered)
      let pendingRecords = try store.records()
      #expect(pendingRecords.isEmpty)
      let all = try store.allRecords()
      #expect(all.map(\.id) == [claim.recordID])
      #expect(all.first?.state == .delivered)

      let items = try history.items()
      #expect(items.map(\.id) == [claim.recordID])
      #expect(items.first?.status == .delivered)
      #expect(items.first?.hasSavedAudio == false)

      let cleaned = try store.purgeExpired()
      #expect(cleaned >= 1)
      #expect(FileManager.default.fileExists(atPath: pendingJSON.path) == false)
      #expect(FileManager.default.fileExists(atPath: leftoverAudioDir.path) == false)
      #expect(try store.record(id: claim.recordID)?.state == .delivered)
    }
  }

  @Test(
    "Claim and updateFinalText on delivered record update delivered/<id>.json with zero leftover lock or tmp files"
  )
  func repolishFlowOnDeliveredRecordLeavesRecordsClean() throws {
    try withTemporaryStoreDirectory { rootURL in
      let store = DictationStore(rootURL: rootURL)
      let kbOwner = DictationOwner(kind: .keyboard, instanceID: "kb-1")
      let appOwner = DictationOwner(kind: .app, instanceID: "app-repolish")

      let startClaim = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: startClaim)
      try store.saveText(raw: "um polish this", final: "polish this", claim: startClaim)
      try store.finishDelivery(claim: startClaim)

      let appClaim = try store.claim(id: startClaim.recordID, owner: appOwner)
      try store.updateFinalText("Polished", claim: appClaim)

      let updated = try #require(try store.record(id: startClaim.recordID))
      #expect(updated.state == .delivered)
      #expect(updated.finalText == "Polished")

      let pending = try store.records()
      #expect(pending.isEmpty)

      let recordsDir = rootURL.appendingPathComponent("records", isDirectory: true)
      let recordsDirContents = try FileManager.default.contentsOfDirectory(atPath: recordsDir.path)
      #expect(recordsDirContents.isEmpty)
    }
  }

  @Test("history.delete(id:) on delivered record succeeds without touching records/")
  func claimlessFastDeleteSingleDelivered() throws {
    try withTemporaryStoreDirectory { rootURL in
      let store = DictationStore(rootURL: rootURL)
      let history = DictationHistory(store: store, owner: DictationOwner(kind: .app))
      let owner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

      let claim = try store.begin(owner: owner, language: "en")
      try store.finishCapture(claim: claim)
      try store.saveText(raw: "del", final: "Del.", claim: claim)
      try store.finishDelivery(claim: claim)

      let recordsDir = rootURL.appendingPathComponent("records", isDirectory: true)
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o500], ofItemAtPath: recordsDir.path)
      defer {
        try? FileManager.default.setAttributes(
          [.posixPermissions: 0o700], ofItemAtPath: recordsDir.path)
      }

      try history.delete(id: claim.recordID)
      #expect(try store.record(id: claim.recordID) == nil)
      let remaining = try store.deliveredRecords()
      #expect(remaining.isEmpty)
    }
  }

  @Test("history.deleteAll() on delivered records succeeds without touching records/")
  func claimlessFastDeleteAllDelivered() throws {
    try withTemporaryStoreDirectory { rootURL in
      let store = DictationStore(rootURL: rootURL)
      let history = DictationHistory(store: store, owner: DictationOwner(kind: .app))
      let owner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

      for index in 1...3 {
        let claim = try store.begin(owner: owner, language: "en")
        try store.finishCapture(claim: claim)
        try store.saveText(raw: "r\(index)", final: "F\(index)", claim: claim)
        try store.finishDelivery(claim: claim)
      }

      let recordsDir = rootURL.appendingPathComponent("records", isDirectory: true)
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o500], ofItemAtPath: recordsDir.path)
      defer {
        try? FileManager.default.setAttributes(
          [.posixPermissions: 0o700], ofItemAtPath: recordsDir.path)
      }

      let deletedCount = try history.deleteAll()
      #expect(deletedCount == 3)
      let remaining = try store.deliveredRecords()
      #expect(remaining.isEmpty)
    }
  }

  @Test(
    "delete protects active recordings and .delivering unless forced; deleteAll deletes non-active matrix while keeping active and skipping busy"
  )
  func deleteGuardsAndDeleteAllMatrix() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, staleAfter: 10, now: { clock.now })
      let history = DictationHistory(store: store, owner: DictationOwner(kind: .app))
      let kbOwner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

      // Non-active records to delete:
      let delivered1 = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: delivered1)
      try store.saveText(raw: "d1", final: "D1", claim: delivered1)
      try store.finishDelivery(claim: delivered1)

      let delivered2 = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: delivered2)
      try store.saveText(raw: "d2", final: "D2", claim: delivered2)
      try store.finishDelivery(claim: delivered2)

      let readyClaim = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x31, byteCount: 16), claim: readyClaim)
      try store.finishCapture(claim: readyClaim)
      try store.saveText(raw: "ready", final: "Ready", claim: readyClaim)

      let failedClaim = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x32, byteCount: 16), claim: failedClaim)
      try store.fail(reason: "network down", claim: failedClaim)

      let staleRecordingClaim = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x33, byteCount: 16), claim: staleRecordingClaim)

      let staleDeliveringClaim = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: staleDeliveringClaim)
      try store.saveText(raw: "sd", final: "Stale deliv", claim: staleDeliveringClaim)
      try store.beginDelivery(claim: staleDeliveringClaim)

      // Advance past staleAfter so the two records above become stale, then create 3 fresh active records.
      clock.advance(by: 12)

      let activeRecordingAudio = makeEvenPCM(byte: 0x41, byteCount: 16)
      let activeRecording = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(activeRecordingAudio, claim: activeRecording)

      let activeCapturedAudio = makeEvenPCM(byte: 0x42, byteCount: 16)
      let activeCaptured = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(activeCapturedAudio, claim: activeCaptured)
      try store.finishCapture(claim: activeCaptured)

      let activeDeliveringAudio = makeEvenPCM(byte: 0x43, byteCount: 16)
      let activeDelivering = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(activeDeliveringAudio, claim: activeDelivering)
      try store.finishCapture(claim: activeDelivering)
      try store.saveText(raw: "ad", final: "Active deliv", claim: activeDelivering)
      try store.beginDelivery(claim: activeDelivering)

      // Single delete(id:) still protects active records and stale .delivering without force.
      expectStoreError(
        .activeRecordLockedByAnotherOwner(
          recordID: activeRecording.recordID, currentState: .recording)
      ) {
        try history.delete(id: activeRecording.recordID)
      }
      expectStoreError(
        .activeRecordLockedByAnotherOwner(
          recordID: activeDelivering.recordID, currentState: .delivering)
      ) {
        try history.delete(id: activeDelivering.recordID, forceActiveDeliveryDeletion: true)
      }
      expectStoreError(
        .deliveryRecoveryRequiresExplicitForce(recordID: staleDeliveringClaim.recordID)
      ) {
        try history.delete(id: staleDeliveringClaim.recordID)
      }

      // deleteAll removes all 6 non-active records and leaves all 3 active records + audio intact.
      let deletedCount = try history.deleteAll(now: clock.now)
      #expect(deletedCount == 6)

      for removedID in [
        delivered1.recordID,
        delivered2.recordID,
        readyClaim.recordID,
        failedClaim.recordID,
        staleRecordingClaim.recordID,
        staleDeliveringClaim.recordID,
      ] {
        #expect(try store.record(id: removedID) == nil)
        let audioDir =
          rootURL
          .appendingPathComponent("audio", isDirectory: true)
          .appendingPathComponent(removedID.uuidString, isDirectory: true)
        #expect(FileManager.default.fileExists(atPath: audioDir.path) == false)
        let lockFile =
          rootURL
          .appendingPathComponent("records", isDirectory: true)
          .appendingPathComponent("\(removedID.uuidString).lock")
        #expect(FileManager.default.fileExists(atPath: lockFile.path) == false)
      }

      #expect(try store.record(id: activeRecording.recordID)?.state == .recording)
      #expect(try store.audio(id: activeRecording.recordID) == activeRecordingAudio)
      #expect(try store.record(id: activeCaptured.recordID)?.state == .captured)
      #expect(try store.audio(id: activeCaptured.recordID) == activeCapturedAudio)
      #expect(try store.record(id: activeDelivering.recordID)?.state == .delivering)
      #expect(try store.audio(id: activeDelivering.recordID) == activeDeliveringAudio)
    }

    // Verify .busy locked record in records/ is skipped without failing deleteAll().
    try withTemporaryStoreDirectory { rootURL in
      let store = DictationStore(rootURL: rootURL, lockTimeout: 0.05)
      let history = DictationHistory(store: store, owner: DictationOwner(kind: .app))
      let owner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

      let lockedReady = try store.begin(owner: owner, language: "en")
      try store.finishCapture(claim: lockedReady)
      try store.saveText(raw: "busy", final: "Busy.", claim: lockedReady)

      let unlockedDelivered = try store.begin(owner: owner, language: "en")
      try store.finishCapture(claim: unlockedDelivered)
      try store.saveText(raw: "free", final: "Free.", claim: unlockedDelivered)
      try store.finishDelivery(claim: unlockedDelivered)

      let lockURL =
        rootURL
        .appendingPathComponent("records", isDirectory: true)
        .appendingPathComponent("\(lockedReady.recordID.uuidString).lock")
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

      let deletedWithBusy = try history.deleteAll()
      #expect(deletedWithBusy == 1)
      #expect(try store.record(id: unlockedDelivered.recordID) == nil)
      #expect(try store.record(id: lockedReady.recordID)?.state == .ready)

      #expect(flock(fd, LOCK_UN) == 0)
      unlocked = true
    }
  }

  @Test(
    "Concurrent allRecords() never drops or duplicates records moving from records/ to delivered/"
  )
  func concurrentAllRecordsDuringFinishDeliveryNeverDropsOrDuplicates() async throws {
    try await withTemporaryStoreDirectoryAsync { rootURL in
      let store = DictationStore(rootURL: rootURL, lockTimeout: 5.0)
      let owner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

      let claims: [DictationClaim] = try (0..<12).map { index in
        let claim = try store.begin(owner: owner, language: "en")
        try store.finishCapture(claim: claim)
        try store.saveText(raw: "raw-\(index)", final: "Final-\(index)", claim: claim)
        return claim
      }
      let expectedIDs = Set(claims.map(\.recordID))

      try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask {
          for claim in claims {
            try store.finishDelivery(claim: claim)
          }
        }
        for _ in 0..<2 {
          group.addTask {
            for _ in 0..<40 {
              let snapshot = try store.allRecords()
              #expect(snapshot.count == expectedIDs.count)
              #expect(Set(snapshot.map(\.id)) == expectedIDs)
            }
          }
        }
        try await group.waitForAll()
      }

      let pending = try store.records()
      #expect(pending.isEmpty)
      #expect(Set(try store.deliveredRecords().map(\.id)) == expectedIDs)
      #expect(Set(try store.allRecords().map(\.id)) == expectedIDs)
    }
  }

  @Test(
    "Legacy v1 delivered records stored in records/ still appear in history, migrate on update, and delete cleanly"
  )
  func legacyDeliveredRecordInRecordsStillAppearsAndDeletes() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, now: { clock.now })
      let history = DictationHistory(store: store, owner: DictationOwner(kind: .app))
      let kbOwner = DictationOwner(kind: .keyboard, instanceID: "kb-legacy")
      let recordsDir = rootURL.appendingPathComponent("records", isDirectory: true)
      let deliveredDir = rootURL.appendingPathComponent("delivered", isDirectory: true)

      func makeLegacyDeliveredRecord(raw: String, final: String) throws -> UUID {
        let claim = try store.begin(owner: kbOwner, language: "en")
        try store.finishCapture(claim: claim)
        try store.saveText(raw: raw, final: final, claim: claim)
        try store.finishDelivery(claim: claim)

        let deliveredFile = deliveredDir.appendingPathComponent("\(claim.recordID.uuidString).json")
        let legacyFile = recordsDir.appendingPathComponent("\(claim.recordID.uuidString).json")
        try FileManager.default.moveItem(at: deliveredFile, to: legacyFile)
        return claim.recordID
      }

      // 1. Legacy v1 .delivered record in records/<id>.json only (no delivered/<id>.json)
      let legacyID1 = try makeLegacyDeliveredRecord(raw: "legacy 1", final: "Legacy 1.")

      let pending1 = try store.records()
      #expect(pending1.isEmpty)
      #expect(try store.record(id: legacyID1)?.state == .delivered)
      #expect(try store.allRecords().map(\.id) == [legacyID1])

      let items1 = try history.items(now: clock.now)
      #expect(items1.map(\.id) == [legacyID1])
      #expect(items1.first?.status == .delivered)
      #expect(items1.first?.hasSavedAudio == false)

      // 2. Migrates cleanly into delivered/<id>.json when claimed and updated
      let appClaim = try store.claim(
        id: legacyID1, owner: DictationOwner(kind: .app, instanceID: "app-migrate"))
      try store.updateFinalText("Migrated", claim: appClaim)

      let migratedDeliveredFile = deliveredDir.appendingPathComponent(
        "\(legacyID1.uuidString).json")
      let legacyPendingFile = recordsDir.appendingPathComponent("\(legacyID1.uuidString).json")
      let legacyLockFile = recordsDir.appendingPathComponent("\(legacyID1.uuidString).lock")
      #expect(FileManager.default.fileExists(atPath: migratedDeliveredFile.path))
      #expect(FileManager.default.fileExists(atPath: legacyPendingFile.path) == false)
      #expect(FileManager.default.fileExists(atPath: legacyLockFile.path) == false)
      #expect(try store.record(id: legacyID1)?.finalText == "Migrated")
      let pendingAfterMigrate = try store.records()
      #expect(pendingAfterMigrate.isEmpty)
      #expect(try store.deliveredRecords().map(\.id) == [legacyID1])

      // 3. Second and third legacy .delivered records delete cleanly via delete(id:) and deleteAll()
      clock.advance(by: 1)
      let legacyID2 = try makeLegacyDeliveredRecord(raw: "legacy 2", final: "Legacy 2.")
      clock.advance(by: 1)
      let legacyID3 = try makeLegacyDeliveredRecord(raw: "legacy 3", final: "Legacy 3.")

      try history.delete(id: legacyID2)
      #expect(try store.record(id: legacyID2) == nil)
      #expect(
        FileManager.default.fileExists(
          atPath: recordsDir.appendingPathComponent("\(legacyID2.uuidString).json").path) == false)

      let deletedRemaining = try history.deleteAll(now: clock.now)
      #expect(deletedRemaining == 2)
      #expect(try store.record(id: legacyID1) == nil)
      #expect(try store.record(id: legacyID3) == nil)
      let allAfterDelete = try store.allRecords()
      #expect(allAfterDelete.isEmpty)
      let recordsLeft = try FileManager.default.contentsOfDirectory(atPath: recordsDir.path)
      let deliveredLeft = try FileManager.default.contentsOfDirectory(atPath: deliveredDir.path)
      #expect(recordsLeft.isEmpty)
      #expect(deliveredLeft.isEmpty)
    }
  }

  @Test(
    "latestDelivered() returns newest non-empty .delivered item, ignores other states, and never purges expired records"
  )
  func latestDeliveredFilteringAndNoPurge() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let retention: TimeInterval = 7 * 86_400
      let store = DictationStore(
        rootURL: rootURL,
        staleAfter: 10,
        retentionInterval: retention,
        now: { clock.now }
      )
      let history = DictationHistory(store: store, owner: DictationOwner(kind: .app))
      let kbOwner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

      // Empty store returns nil.
      #expect(try history.latestDelivered() == nil)

      // Expired failed record with audio must stay untouched (latestDelivered must not purge).
      let expiredFailed = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x05, byteCount: 16), claim: expiredFailed)
      try store.fail(reason: "offline", claim: expiredFailed)

      clock.advance(by: retention + 10)

      // Older delivered record.
      let olderDelivered = try store.begin(owner: kbOwner, language: "en-GB")
      try store.finishCapture(claim: olderDelivered)
      try store.saveText(
        raw: "Older raw words.", final: "Older final words.", claim: olderDelivered)
      try store.finishDelivery(claim: olderDelivered)

      // Newer delivered record with finalText.
      clock.advance(by: 1)
      let newerDelivered = try store.begin(owner: kbOwner, language: "en-US")
      try store.finishCapture(claim: newerDelivered)
      try store.saveText(raw: "newer raw", final: "Newest delivered words.", claim: newerDelivered)
      try store.finishDelivery(claim: newerDelivered)

      // Even newer delivered record with empty / whitespace-only displayText must be skipped.
      clock.advance(by: 1)
      let whitespaceDelivered = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: whitespaceDelivered)
      try store.saveText(raw: "ignored", final: "   \n ", claim: whitespaceDelivered)
      try store.finishDelivery(claim: whitespaceDelivered)

      // Even newer ready, delivering, failed, and active records must all be ignored.
      clock.advance(by: 1)
      let readyClaim = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: readyClaim)
      try store.saveText(raw: "ready", final: "Ready to insert.", claim: readyClaim)

      clock.advance(by: 1)
      let deliveringClaim = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: deliveringClaim)
      try store.saveText(raw: "delivering", final: "Delivering.", claim: deliveringClaim)
      try store.beginDelivery(claim: deliveringClaim)

      clock.advance(by: 1)
      let activeClaim = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x06, byteCount: 16), claim: activeClaim)

      let latest = try #require(try history.latestDelivered())
      #expect(latest.id == newerDelivered.recordID)
      #expect(latest.status == .delivered)
      #expect(latest.displayText == "Newest delivered words.")
      #expect(latest.hasSavedAudio == false)
      #expect(latest.audioExpiresAt == nil)

      // Verify expired .failed record was not purged by latestDelivered().
      #expect(try store.record(id: expiredFailed.recordID)?.state == .failed)

      // Clipboard-ready (.ready + isOnClipboard == true) is returned only when requested.
      clock.advance(by: 1)
      let readyNotOnClipboard = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: readyNotOnClipboard)
      try store.saveText(
        raw: "not copied", final: "Not copied.", claim: readyNotOnClipboard, isOnClipboard: false)

      #expect(
        try history.latestDelivered(includingClipboardReady: true)?.id == newerDelivered.recordID)

      clock.advance(by: 1)
      let readyOnClipboard = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: readyOnClipboard)
      try store.saveText(
        raw: "copied ready", final: "Copied ready.", claim: readyOnClipboard, isOnClipboard: true)

      // Blank clipboard-ready newer record must be skipped in favor of Copied ready.
      clock.advance(by: 1)
      let blankClipboardReady = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: blankClipboardReady)
      try store.saveText(
        raw: "   ", final: "  \n ", claim: blankClipboardReady, isOnClipboard: true)

      #expect(try history.latestDelivered()?.id == newerDelivered.recordID)
      let clipboardLatest = try #require(
        try history.latestDelivered(includingClipboardReady: true))
      #expect(clipboardLatest.id == readyOnClipboard.recordID)
      #expect(clipboardLatest.status == .readyToInsert)
      #expect(clipboardLatest.displayText == "Copied ready.")
    }
  }
}
