import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("DictationHistory")
struct DictationHistoryTests {
  private func makeClient(
    backend: InMemoryKeychainBackend = InMemoryKeychainBackend()
  ) -> (CloudPolishClient, InMemoryKeychainBackend) {
    let keyStore = KeychainAPIKeyStore(
      service: "com.enviouswispr.ios.api-keys.test",
      accessGroup: "TEAMID.com.enviouswispr.ios.shared",
      backend: backend
    )
    let client = CloudPolishClient(
      keyStore: keyStore,
      session: StubURLProtocol.makeIsolatedSession()
    )
    return (client, backend)
  }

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

  private func expectHistoryErrorAsync(
    _ expected: DictationHistoryError,
    sourceLocation: SourceLocation = #_sourceLocation,
    operation: () async throws -> Void
  ) async {
    do {
      try await operation()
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
    "items(filter:search:includeActive:now:) classifies statuses, filters, searches diacritic-insensitively, and computes audioExpiresAt"
  )
  func itemsFilteringSearchAndAudioExpiry() throws {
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

      // 6. Delivered
      clock.advance(by: 1)
      let deliveredClaim = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x04, byteCount: 16), claim: deliveredClaim)
      try store.finishCapture(claim: deliveredClaim)
      try store.saveText(raw: "raw alpha bravo", final: "Final Alpha Bravo.", claim: deliveredClaim)
      try store.finishDelivery(claim: deliveredClaim)

      // 7. Active fresh recording (< 10s)
      clock.advance(by: 1)
      let activeClaim = try store.begin(owner: kbOwner, language: "en")

      let checkNow = clock.now

      // .all excludes active by default
      let allDefault = try history.items(filter: .all, includeActive: false, now: checkNow)
      #expect(
        allDefault.map(\.id) == [
          deliveredClaim.recordID,
          deliveringClaim.recordID,
          readyClaim.recordID,
          failedNoAudioClaim.recordID,
          failedWithAudioClaim.recordID,
          interruptedClaim.recordID,
        ]
      )
      #expect(
        allDefault.map(\.status) == [
          .delivered,
          .deliveryUncertain,
          .readyToInsert,
          .failed,
          .failed,
          .interrupted,
        ]
      )

      // .all with includeActive: true surfaces the active recording
      let allWithActive = try history.items(filter: .all, includeActive: true, now: checkNow)
      #expect(allWithActive.first?.id == activeClaim.recordID)
      #expect(allWithActive.first?.status == .active)

      // .delivered
      let deliveredItems = try history.items(filter: .delivered, now: checkNow)
      #expect(deliveredItems.map(\.id) == [deliveredClaim.recordID])
      #expect(deliveredItems.first?.hasSavedAudio == false)
      #expect(deliveredItems.first?.audioExpiresAt == nil)
      #expect(deliveredItems.first?.canRetryTranscription == false)
      #expect(deliveredItems.first?.canReprocessText == true)

      // .recoverable includes readyToInsert, interrupted, deliveryUncertain, failed
      let recoverable = try history.items(filter: .recoverable, now: checkNow)
      #expect(
        recoverable.map(\.id) == [
          deliveringClaim.recordID,
          readyClaim.recordID,
          failedNoAudioClaim.recordID,
          failedWithAudioClaim.recordID,
          interruptedClaim.recordID,
        ]
      )

      // .failed and audioExpiresAt only on .failed with saved audio
      let failedItems = try history.items(filter: .failed, now: checkNow)
      #expect(
        failedItems.map(\.id) == [failedNoAudioClaim.recordID, failedWithAudioClaim.recordID])

      let failedNoAudio = try #require(
        failedItems.first { $0.id == failedNoAudioClaim.recordID }
      )
      #expect(failedNoAudio.hasSavedAudio == false)
      #expect(failedNoAudio.audioExpiresAt == nil)
      #expect(failedNoAudio.canRetryTranscription == false)

      let failedWithAudio = try #require(
        failedItems.first { $0.id == failedWithAudioClaim.recordID }
      )
      #expect(failedWithAudio.hasSavedAudio == true)
      #expect(failedWithAudio.audioExpiresAt == failedWithAudioAt.addingTimeInterval(retention))
      #expect(failedWithAudio.canRetryTranscription == true)

      let readyItem = try #require(try history.item(id: readyClaim.recordID, now: checkNow))
      #expect(readyItem.hasSavedAudio == true)
      #expect(readyItem.audioExpiresAt == nil)
      #expect(readyItem.canRetryTranscription == true)
      #expect(readyItem.canReprocessText == true)
      #expect(readyItem.displayText == "Meeting at Café.")

      // Search matches case/diacritic-insensitively across finalText, rawText, and failureReason.
      let cafeSearch = try history.items(filter: .all, search: "  cafe  ", now: checkNow)
      #expect(cafeSearch.map(\.id) == [readyClaim.recordID])

      let rawSearch = try history.items(filter: .all, search: "alpha bravo", now: checkNow)
      #expect(rawSearch.map(\.id) == [deliveredClaim.recordID])

      let reasonSearch = try history.items(filter: .all, search: "timeout", now: checkNow)
      #expect(reasonSearch.map(\.id) == [failedWithAudioClaim.recordID])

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
    "beginAudioRetry on stale .recording transitions to .captured so saveText and markDelivered succeed"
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

      // Path B: stale .recording -> beginAudioRetry -> markDelivered(claim:raw:final:)
      let claimB = try store.begin(owner: kbOwner, language: "en-US")
      let audioB = makeEvenPCM(byte: 0x22, byteCount: 32)
      try store.appendAudio(audioB, claim: claimB)
      clock.advance(by: 12)

      let retryB = try history.beginAudioRetry(id: claimB.recordID)
      #expect(retryB.audio == audioB)
      #expect(try store.record(id: claimB.recordID)?.state == .captured)

      try history.markDelivered(claim: retryB.claim, raw: "direct raw", final: "Direct final.")
      let deliveredB = try #require(try store.record(id: claimB.recordID))
      #expect(deliveredB.state == .delivered)
      #expect(deliveredB.rawText == "direct raw")
      #expect(deliveredB.finalText == "Direct final.")
      let piecesB = try store.audioPieceURLs(id: claimB.recordID)
      #expect(piecesB.isEmpty)
    }
  }

  @Test(
    "reclean updates finalText while preserving .ready vs .delivered state and guards invalid states"
  )
  func recleanPreservesStateAndValidatesInputs() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, staleAfter: 10, now: { clock.now })
      let history = DictationHistory(store: store, owner: DictationOwner(kind: .app))
      let kbOwner = DictationOwner(kind: .keyboard, instanceID: "kb-1")
      let cleanup = TextCleanup(
        dictionary: [CustomWordEntry(word: "SwiftUI")],
        options: TextCleanupOptions(language: "en")
      )

      // 1. .ready preserves .ready
      let readyClaim = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: readyClaim)
      try store.saveText(raw: "um I use swiftui", final: "um I use swiftui", claim: readyClaim)
      let recleanedReady = try history.reclean(id: readyClaim.recordID, cleanup: cleanup)
      #expect(recleanedReady.state == .ready)
      #expect(recleanedReady.finalText == "I use SwiftUI")

      // 2. .delivered preserves .delivered
      let deliveredClaim = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: deliveredClaim)
      try store.saveText(raw: "uh open swiftui", final: "uh open swiftui", claim: deliveredClaim)
      try store.finishDelivery(claim: deliveredClaim)
      let recleanedDelivered = try history.reclean(id: deliveredClaim.recordID, cleanup: cleanup)
      #expect(recleanedDelivered.state == .delivered)
      #expect(recleanedDelivered.finalText == "open SwiftUI")

      // 3. .failed throws .invalidState
      let failedClaim = try store.begin(owner: kbOwner, language: "en")
      try store.fail(reason: "boom", claim: failedClaim)
      expectHistoryError(.invalidState(recordID: failedClaim.recordID, state: .failed)) {
        _ = try history.reclean(id: failedClaim.recordID, cleanup: cleanup)
      }

      // 4. Stale .recording throws .invalidState
      let recordingClaim = try store.begin(owner: kbOwner, language: "en")
      clock.advance(by: 12)
      expectHistoryError(.invalidState(recordID: recordingClaim.recordID, state: .recording)) {
        _ = try history.reclean(id: recordingClaim.recordID, cleanup: cleanup)
      }

      // 5. Missing/whitespace rawText throws .noRawText
      let emptyRawClaim = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: emptyRawClaim)
      try store.saveText(raw: "   ", final: "something", claim: emptyRawClaim)
      expectHistoryError(.noRawText(emptyRawClaim.recordID)) {
        _ = try history.reclean(id: emptyRawClaim.recordID, cleanup: cleanup)
      }
    }
  }

  @Test(
    "repolish updates finalText without holding flock across await and preserves finalText on fallback"
  )
  func repolishSuccessFallbackAndNoLockAcrossAwait() async throws {
    try await withTemporaryStoreDirectoryAsync { rootURL in
      let clock = TestClock()
      let store = DictationStore(
        rootURL: rootURL, staleAfter: 10, lockTimeout: 0.2, now: { clock.now })
      let history = DictationHistory(
        store: store,
        owner: DictationOwner(kind: .app, instanceID: "history-app")
      )
      let kbOwner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

      let readyClaim = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: readyClaim)
      try store.saveText(
        raw: "um ship the release notes", final: "Existing final text.", claim: readyClaim)

      let deliveredClaim = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: deliveredClaim)
      try store.saveText(raw: "send the update", final: "Old delivered.", claim: deliveredClaim)
      try store.finishDelivery(claim: deliveredClaim)

      let apiKey = "repolish-stub-\(UUID().uuidString)"
      let (client, backend) = makeClient()
      backend.seed(key: apiKey, for: .openAI)
      defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

      let config = CloudPolishConfiguration(
        provider: .openAI,
        model: "gpt-4o-mini",
        timeout: 5.0
      )

      // 1. Slow stub proves NO flock is held while awaiting client.polish(...).
      let startedSignal = AsyncSignal()
      let releaseSemaphore = DispatchSemaphore(value: 0)
      StubURLProtocol.registerRoute(
        apiKey: apiKey,
        handler: { _ in
          startedSignal.signal()
          // deadline-fallback: unblocked as soon as non-blocking flock probe finishes.
          _ = releaseSemaphore.wait(timeout: .now() + 3.0)
          let body =
            #"{"choices":[{"finish_reason":"stop","message":{"content":"Ship the release notes."}}]}"#
          return .http(statusCode: 200, data: Data(body.utf8))
        }
      )

      let repolishTask = Task {
        try await history.repolish(id: readyClaim.recordID, client: client, configuration: config)
      }

      // deadline-fallback: bounds wait for stub HTTP handler entry.
      #expect(await startedSignal.wait(timeoutSeconds: 2.0))

      // Verify non-blocking flock succeeds immediately on records/<id>.lock while repolish is awaiting.
      let lockURL =
        rootURL
        .appendingPathComponent("records", isDirectory: true)
        .appendingPathComponent("\(readyClaim.recordID.uuidString).lock")
      let fd = lockURL.path.withCString { path in
        Foundation.open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
      }
      try #require(fd >= 0)
      defer { close(fd) }
      let flockResult = flock(fd, LOCK_EX | LOCK_NB)
      #expect(flockResult == 0, "DictationStore lock must NOT be held across await client.polish")
      if flockResult == 0 {
        _ = flock(fd, LOCK_UN)
      }
      #expect(try store.record(id: readyClaim.recordID)?.finalText == "Existing final text.")

      releaseSemaphore.signal()
      let (readyUpdated, readyPolishResult) = try await repolishTask.value
      #expect(readyPolishResult.didPolish == true)
      #expect(readyUpdated.state == .ready)
      #expect(readyUpdated.finalText == "Ship the release notes.")

      // 2. Fallback preserves existing finalText when cleanup == nil.
      StubURLProtocol.registerRoute(apiKey: apiKey) { _ in
        .http(statusCode: 500, data: Data("{}".utf8))
      }
      let (fallbackRecord, fallbackResult) = try await history.repolish(
        id: readyClaim.recordID,
        client: client,
        configuration: config
      )
      #expect(fallbackResult.didPolish == false)
      #expect(fallbackRecord.finalText == "Ship the release notes.")

      // 3. repolish on .delivered with cleanup updates text and preserves .delivered.
      StubURLProtocol.registerRoute(apiKey: apiKey) { _ in
        let body =
          #"{"choices":[{"finish_reason":"stop","message":{"content":"Send the update."}}]}"#
        return .http(statusCode: 200, data: Data(body.utf8))
      }
      let cleanup = TextCleanup(options: TextCleanupOptions(language: "en"))
      let (deliveredUpdated, deliveredResult) = try await history.repolish(
        id: deliveredClaim.recordID,
        client: client,
        configuration: config,
        cleanup: cleanup
      )
      #expect(deliveredResult.didPolish == true)
      #expect(deliveredUpdated.state == .delivered)
      #expect(deliveredUpdated.finalText == "Send the update.")

      // 4. Failed state throws .invalidState without calling network.
      let failedClaim = try store.begin(owner: kbOwner, language: "en")
      try store.fail(reason: "err", claim: failedClaim)
      await expectHistoryErrorAsync(.invalidState(recordID: failedClaim.recordID, state: .failed)) {
        _ = try await history.repolish(
          id: failedClaim.recordID,
          client: client,
          configuration: config
        )
      }
    }
  }

  @Test(
    "repolish rejects concurrent modification with recordChanged without clobbering newer text"
  )
  func repolishRejectsConcurrentRecordModification() async throws {
    try await withTemporaryStoreDirectoryAsync { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, staleAfter: 10, now: { clock.now })
      let history = DictationHistory(
        store: store,
        owner: DictationOwner(kind: .app, instanceID: "history-app")
      )
      let kbOwner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

      let claim = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x31, byteCount: 24), claim: claim)
      try store.finishCapture(claim: claim)
      try store.saveText(raw: "initial raw", final: "Initial final.", claim: claim)

      let apiKey = "repolish-conflict-\(UUID().uuidString)"
      let (client, backend) = makeClient()
      backend.seed(key: apiKey, for: .openAI)
      defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

      let startedSignal = AsyncSignal()
      let releaseSemaphore = DispatchSemaphore(value: 0)
      StubURLProtocol.registerRoute(
        apiKey: apiKey,
        handler: { _ in
          startedSignal.signal()
          // deadline-fallback: released immediately after concurrent store update finishes.
          _ = releaseSemaphore.wait(timeout: .now() + 3.0)
          let body =
            #"{"choices":[{"finish_reason":"stop","message":{"content":"Stale polished output."}}]}"#
          return .http(statusCode: 200, data: Data(body.utf8))
        }
      )

      let config = CloudPolishConfiguration(provider: .openAI, model: "gpt-4o-mini", timeout: 5.0)
      let repolishTask = Task {
        try await history.repolish(id: claim.recordID, client: client, configuration: config)
      }

      // deadline-fallback: bounds wait for stub HTTP handler entry.
      #expect(await startedSignal.wait(timeoutSeconds: 2.0))

      // Mutate record concurrently via beginAudioRetry + saveText while await client.polish is in flight.
      let retry = try history.beginAudioRetry(id: claim.recordID)
      clock.advance(by: 2)
      try store.saveText(raw: "newer raw", final: "Newer final.", claim: retry.claim)

      releaseSemaphore.signal()
      await expectHistoryErrorAsync(.recordChanged(claim.recordID)) {
        _ = try await repolishTask.value
      }

      let stored = try #require(try store.record(id: claim.recordID))
      #expect(stored.rawText == "newer raw")
      #expect(stored.finalText == "Newer final.")
    }
  }

  @Test(
    "repolish throws recordNotFound when record is deleted in flight on both polish success and fallback paths"
  )
  func repolishThrowsRecordNotFoundWhenDeletedInFlight() async throws {
    for statusCode in [200, 500] {
      try await withTemporaryStoreDirectoryAsync { rootURL in
        let store = DictationStore(rootURL: rootURL)
        let history = DictationHistory(store: store, owner: DictationOwner(kind: .app))
        let kbOwner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

        let claim = try store.begin(owner: kbOwner, language: "en")
        try store.finishCapture(claim: claim)
        try store.saveText(raw: "delete me", final: "Delete me.", claim: claim)

        let apiKey = "repolish-delete-\(statusCode)-\(UUID().uuidString)"
        let (client, backend) = makeClient()
        backend.seed(key: apiKey, for: .openAI)
        defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

        let startedSignal = AsyncSignal()
        let releaseSemaphore = DispatchSemaphore(value: 0)
        StubURLProtocol.registerRoute(
          apiKey: apiKey,
          handler: { _ in
            startedSignal.signal()
            // deadline-fallback: released immediately after record deletion completes.
            _ = releaseSemaphore.wait(timeout: .now() + 3.0)
            if statusCode == 200 {
              let body =
                #"{"choices":[{"finish_reason":"stop","message":{"content":"Should not save."}}]}"#
              return .http(statusCode: 200, data: Data(body.utf8))
            }
            return .http(statusCode: statusCode, data: Data("{}".utf8))
          }
        )

        let config = CloudPolishConfiguration(
          provider: .openAI, model: "gpt-4o-mini", timeout: 5.0
        )
        let repolishTask = Task {
          try await history.repolish(id: claim.recordID, client: client, configuration: config)
        }

        // deadline-fallback: bounds wait for stub HTTP handler entry.
        #expect(await startedSignal.wait(timeoutSeconds: 2.0))
        try history.delete(id: claim.recordID)
        releaseSemaphore.signal()

        do {
          _ = try await repolishTask.value
          Issue.record("Expected DictationStoreError.recordNotFound for statusCode \(statusCode)")
        } catch let error as DictationStoreError {
          #expect(error == .recordNotFound(claim.recordID))
        } catch {
          Issue.record("Expected DictationStoreError.recordNotFound, got \(error)")
        }
      }
    }
  }

  @Test(
    "repolish does not overwrite finalText when cancelled even when cleanup is provided"
  )
  func repolishPreservesFinalTextWhenCancelledWithCleanup() async throws {
    try await withTemporaryStoreDirectoryAsync { rootURL in
      let store = DictationStore(rootURL: rootURL)
      let history = DictationHistory(store: store, owner: DictationOwner(kind: .app))
      let kbOwner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

      let claim = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: claim)
      try store.saveText(raw: "um keep original", final: "Original final.", claim: claim)

      let apiKey = "repolish-cancel-\(UUID().uuidString)"
      let (client, backend) = makeClient()
      backend.seed(key: apiKey, for: .openAI)
      defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

      let startedSignal = AsyncSignal()
      let cancelledSignal = AsyncSignal()
      StubURLProtocol.registerRoute(
        apiKey: apiKey,
        onStart: { startedSignal.signal() },
        onCancel: { cancelledSignal.signal() },
        handler: { _ in .hangUntilCancelled }
      )

      let config = CloudPolishConfiguration(provider: .openAI, model: "gpt-4o-mini", timeout: 10.0)
      let cleanup = TextCleanup(options: TextCleanupOptions(language: "en"))
      let task = Task {
        try await history.repolish(
          id: claim.recordID,
          client: client,
          configuration: config,
          cleanup: cleanup
        )
      }

      // deadline-fallback: bounds wait for stub HTTP request start.
      #expect(await startedSignal.wait(timeoutSeconds: 2.0))
      task.cancel()
      // deadline-fallback: bounds wait for URLSession task cancellation callback.
      #expect(await cancelledSignal.wait(timeoutSeconds: 2.0))

      let (record, polishResult) = try await task.value
      #expect(polishResult.didPolish == false)
      #expect(polishResult.fallbackReason == .cancelled)
      #expect(record.finalText == "Original final.")
      #expect(try store.record(id: claim.recordID)?.finalText == "Original final.")
    }
  }

  @Test("markDelivered transitions .ready and .captured directly to .delivered and deletes audio")
  func markDeliveredTransitionsFromReadyAndCaptured() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, now: { clock.now })
      let history = DictationHistory(store: store)
      let kbOwner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

      // 1. markDelivered(claim:) directly from .ready
      let readyClaim = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x05, byteCount: 16), claim: readyClaim)
      try store.finishCapture(claim: readyClaim)
      try store.saveText(raw: "ready raw", final: "Ready final.", claim: readyClaim)
      try history.markDelivered(claim: readyClaim)

      let readyItem = try #require(try history.item(id: readyClaim.recordID))
      #expect(readyItem.status == .delivered)
      #expect(readyItem.hasSavedAudio == false)
      #expect(readyItem.canReprocessText == true)
      #expect(readyItem.displayText == "Ready final.")

      // 2. markDelivered(claim:raw:final:) directly from .captured
      let capturedClaim = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x06, byteCount: 16), claim: capturedClaim)
      try store.finishCapture(claim: capturedClaim)
      try history.markDelivered(
        claim: capturedClaim,
        raw: "captured raw",
        final: "Captured final."
      )

      let capturedItem = try #require(try history.item(id: capturedClaim.recordID))
      #expect(capturedItem.status == .delivered)
      #expect(capturedItem.hasSavedAudio == false)
      #expect(capturedItem.canReprocessText == true)
      #expect(capturedItem.record.rawText == "captured raw")
      #expect(capturedItem.displayText == "Captured final.")
    }
  }

  @Test(
    "delete protects active recordings and .delivering unless forced; clearDelivered and purgeExpired clean selectively"
  )
  func deleteClearDeliveredAndPurgeExpired() throws {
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

      // Expired failed record (>= 7 days old)
      let expiredFailedClaim = try store.begin(owner: kbOwner, language: "en")
      try store.appendAudio(makeEvenPCM(byte: 0x10, byteCount: 16), claim: expiredFailedClaim)
      try store.fail(reason: "old failure", claim: expiredFailedClaim)

      clock.advance(by: retention + 1)

      // Fresh failed record
      let recentFailedClaim = try store.begin(owner: kbOwner, language: "en")
      let recentAudio = makeEvenPCM(byte: 0x20, byteCount: 16)
      try store.appendAudio(recentAudio, claim: recentFailedClaim)
      try store.fail(reason: "recent failure", claim: recentFailedClaim)

      // Delivered records
      let delivered1 = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: delivered1)
      try store.saveText(raw: "d1", final: "D1", claim: delivered1)
      try store.finishDelivery(claim: delivered1)

      let delivered2 = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: delivered2)
      try store.saveText(raw: "d2", final: "D2", claim: delivered2)
      try store.finishDelivery(claim: delivered2)

      // Ready record
      let readyClaim = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: readyClaim)
      try store.saveText(raw: "ready", final: "Ready", claim: readyClaim)

      // Delivering record (initially fresh, then stale >= staleAfter)
      let deliveringClaim = try store.begin(owner: kbOwner, language: "en")
      try store.finishCapture(claim: deliveringClaim)
      try store.saveText(raw: "deliv", final: "Deliv", claim: deliveringClaim)
      try store.beginDelivery(claim: deliveringClaim)

      // Fresh .delivering cannot be deleted even with forceActiveDeliveryDeletion: true.
      expectStoreError(
        .activeRecordLockedByAnotherOwner(
          recordID: deliveringClaim.recordID,
          currentState: .delivering
        )
      ) {
        try history.delete(id: deliveringClaim.recordID, forceActiveDeliveryDeletion: true)
      }

      // Advance past staleAfter so .delivering is stale, then begin a fresh active recording.
      clock.advance(by: 11)
      let activeClaim = try store.begin(owner: kbOwner, language: "en")

      // Active recording cannot be deleted.
      expectStoreError(
        .activeRecordLockedByAnotherOwner(recordID: activeClaim.recordID, currentState: .recording)
      ) {
        try history.delete(id: activeClaim.recordID)
      }
      #expect(try store.record(id: activeClaim.recordID) != nil)

      // Stale .delivering requires forceActiveDeliveryDeletion: true.
      expectStoreError(.deliveryRecoveryRequiresExplicitForce(recordID: deliveringClaim.recordID)) {
        try history.delete(id: deliveringClaim.recordID)
      }
      #expect(try store.record(id: deliveringClaim.recordID) != nil)

      try history.delete(id: deliveringClaim.recordID, forceActiveDeliveryDeletion: true)
      #expect(try store.record(id: deliveringClaim.recordID) == nil)

      // purgeExpired removes expired failed audio while preserving recent failed audio.
      let purged = try history.purgeExpired(now: clock.now)
      #expect(purged >= 1)
      #expect(try store.audioPieceURLs(id: expiredFailedClaim.recordID).isEmpty)
      #expect(try store.audio(id: recentFailedClaim.recordID) == recentAudio)

      // clearDelivered removes only .delivered records.
      let clearedCount = try history.clearDelivered()
      #expect(clearedCount == 2)
      #expect(try store.record(id: delivered1.recordID) == nil)
      #expect(try store.record(id: delivered2.recordID) == nil)
      #expect(try store.record(id: readyClaim.recordID) != nil)
      #expect(try store.record(id: recentFailedClaim.recordID) != nil)
      #expect(try store.record(id: activeClaim.recordID) != nil)

      // Delivered / failed / ready / stale recording delete cleanly via delete(id:).
      try history.delete(id: recentFailedClaim.recordID)
      #expect(try store.record(id: recentFailedClaim.recordID) == nil)
    }
  }
}
