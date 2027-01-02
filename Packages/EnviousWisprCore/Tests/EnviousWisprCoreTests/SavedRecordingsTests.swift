import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("SavedRecordings")
struct SavedRecordingsTests {
  @Test("settings default to disabled, 7 days, and 256 MB even when missing or damaged")
  func settingsDefaultsAndResilience() throws {
    let initial = SavedRecordingsSettings()
    #expect(initial.isEnabled == false)
    #expect(initial.retention == .sevenDays)
    #expect(initial.storageCap == .mb256)
    #expect(SavedRecordingsSettingsStore(appGroup: "   ") == nil)

    try withTemporaryStoreDirectory { folder in
      let store = SavedRecordingsSettingsStore(rootURL: folder)
      #expect(store.read() == SavedRecordingsSettings())

      let file = folder.appendingPathComponent("saved-recordings.json")
      try Data("{ bad json".utf8).write(to: file)
      #expect(store.read() == SavedRecordingsSettings())

      try Data(#"{"isEnabled":true,"retention":999,"storageCap":42}"#.utf8).write(to: file)
      let decoded = store.read()
      #expect(decoded.isEnabled == true)
      #expect(decoded.retention == .sevenDays)
      #expect(decoded.storageCap == .mb256)
    }
  }

  @Test("settings store round-trips every retention and cap preset")
  func settingsRoundTrip() throws {
    try withTemporaryStoreDirectory { folder in
      let store = SavedRecordingsSettingsStore(rootURL: folder)
      for retention in SavedRecordingRetention.allCases {
        for cap in SavedRecordingStorageCap.allCases {
          let written = try store.save(
            isEnabled: true,
            retention: retention,
            storageCap: cap
          )
          #expect(written.isEnabled == true)
          #expect(written.retention == retention)
          #expect(written.storageCap == cap)
          #expect(store.read() == written)
          #expect(store.policy == written.policy)
        }
      }
      #expect(SavedRecordingRetention.oneDay.interval == TimeInterval(86_400))
      #expect(SavedRecordingRetention.sevenDays.interval == TimeInterval(7 * 86_400))
      #expect(SavedRecordingRetention.thirtyDays.interval == TimeInterval(30 * 86_400))
      #expect(SavedRecordingRetention.untilDeleted.interval == nil)
      #expect(SavedRecordingStorageCap.mb100.bytes == 100 * 1024 * 1024)
      #expect(SavedRecordingStorageCap.mb256.bytes == 256 * 1024 * 1024)
      #expect(SavedRecordingStorageCap.mb512.bytes == 512 * 1024 * 1024)
    }
  }

  @Test("default off policy deletes audio on delivery; opt-in retains audio and computes expiry")
  func defaultOffDeletesAndOptInRetains() throws {
    try withTemporaryStoreDirectory { folder in
      let settingsStore = SavedRecordingsSettingsStore(rootURL: folder)
      let clock = TestClock()
      let store = DictationStore(
        rootURL: folder.appendingPathComponent("Dictations", isDirectory: true),
        staleAfter: 10,
        now: { clock.now },
        savedRecordingsPolicyProvider: { settingsStore.policy }
      )
      let history = DictationHistory(store: store, owner: DictationOwner(kind: .app))
      let owner = DictationOwner(kind: .keyboard, instanceID: "kb-1")

      // 1. Default OFF: audio deleted on delivery.
      let offClaim = try store.begin(owner: owner, language: "en-US")
      try store.appendAudio(makeEvenPCM(byte: 0x01, byteCount: 64), claim: offClaim)
      try store.finishCapture(claim: offClaim)
      try store.saveText(raw: "off raw", final: "Off final.", claim: offClaim)
      try store.finishDelivery(claim: offClaim)

      let offItem = try #require(try history.item(id: offClaim.recordID, now: clock.now))
      #expect(offItem.status == .delivered)
      #expect(offItem.hasSavedAudio == false)
      #expect(offItem.audioExpiresAt == nil)
      #expect(store.savedAudioUsage() == 0)

      // 2. Opt-in 7 days: audio retained across finishDelivery, playable, and shows audioExpiresAt.
      try settingsStore.save(isEnabled: true, retention: .sevenDays, storageCap: .mb256)
      clock.advance(by: 10)
      let onClaim = try store.begin(owner: owner, language: "en-US")
      let pcm = makeEvenPCM(byte: 0x02, byteCount: 128)
      try store.appendAudio(pcm, claim: onClaim)
      try store.finishCapture(claim: onClaim)
      try store.saveText(raw: "on raw", final: "On final.", claim: onClaim)
      let completedAt = clock.now
      try store.finishDelivery(claim: onClaim)

      let onItem = try #require(try history.item(id: onClaim.recordID, now: clock.now))
      #expect(onItem.status == .delivered)
      #expect(onItem.hasSavedAudio == true)
      #expect(onItem.audioExpiresAt == completedAt.addingTimeInterval(7 * 86_400))
      #expect(try store.audio(id: onClaim.recordID) == pcm)
      #expect(store.savedAudioUsage() == Int64(pcm.count))

      // 3. Until I delete: hasSavedAudio == true and audioExpiresAt == nil.
      try settingsStore.save(retention: .untilDeleted)
      let untilDeletedItem = try #require(try history.item(id: onClaim.recordID, now: clock.now))
      #expect(untilDeletedItem.hasSavedAudio == true)
      #expect(untilDeletedItem.audioExpiresAt == nil)
    }
  }

  @Test(
    "toggling off with keep-until-expire preserves existing clips while stopping new audio retention"
  )
  func toggleOffPreservesExistingClipsUntilExpired() throws {
    try withTemporaryStoreDirectory { folder in
      let settingsStore = SavedRecordingsSettingsStore(rootURL: folder)
      try settingsStore.save(isEnabled: true, retention: .sevenDays, storageCap: .mb256)
      let clock = TestClock()
      let store = DictationStore(
        rootURL: folder.appendingPathComponent("Dictations", isDirectory: true),
        staleAfter: 10,
        now: { clock.now },
        savedRecordingsPolicyProvider: { settingsStore.policy }
      )
      let history = DictationHistory(store: store, owner: DictationOwner(kind: .app))
      let owner = DictationOwner(kind: .app, instanceID: "app-1")

      // Record A delivered while enabled.
      let claimA = try store.begin(owner: owner, language: "en-US")
      let pcmA = makeEvenPCM(byte: 0x0A, byteCount: 200)
      try store.appendAudio(pcmA, claim: claimA)
      try store.finishCapture(claim: claimA)
      try store.finishDelivery(claim: claimA, raw: "alpha", final: "Alpha.")

      // Toggle OFF while keeping stored retention/cap ("Keep until they expire").
      try settingsStore.save(isEnabled: false)

      // New delivery B while OFF deletes B's audio immediately.
      clock.advance(by: 60)
      let claimB = try store.begin(owner: owner, language: "en-US")
      try store.appendAudio(makeEvenPCM(byte: 0x0B, byteCount: 200), claim: claimB)
      try store.finishCapture(claim: claimB)
      try store.finishDelivery(claim: claimB, raw: "bravo", final: "Bravo.")
      #expect(try store.audioPieceURLs(id: claimB.recordID).isEmpty)

      // Purge before 7 days: A's audio remains playable!
      clock.advance(by: 86_400)
      #expect(try store.purgeExpired(now: clock.now) == 0)
      let itemA = try #require(try history.item(id: claimA.recordID, now: clock.now))
      #expect(itemA.hasSavedAudio == true)
      #expect(try store.audio(id: claimA.recordID) == pcmA)
      #expect(store.savedAudioUsage() == Int64(pcmA.count))

      // Purge at 7 days: A's audio is deleted, while A's text stays in History.
      clock.advance(by: 6 * 86_400)
      #expect(try store.purgeExpired(now: clock.now) == 1)
      let expiredA = try #require(try history.item(id: claimA.recordID, now: clock.now))
      #expect(expiredA.hasSavedAudio == false)
      #expect(expiredA.displayText == "Alpha.")
      #expect(store.savedAudioUsage() == 0)
    }
  }

  @Test(
    "cap-based FIFO eviction removes oldest delivered audio first without deleting text or pending/failed audio"
  )
  func capEvictionAndPendingAudioProtection() throws {
    try withTemporaryStoreDirectory { folder in
      let clock = TestClock()
      let store = DictationStore(
        rootURL: folder.appendingPathComponent("Dictations", isDirectory: true),
        staleAfter: 10,
        retentionInterval: 7 * 86_400,
        now: { clock.now },
        savedRecordingsPolicyProvider: {
          SavedRecordingsPolicy(isEnabled: true, retentionInterval: nil, maxBytes: 450)
        }
      )
      let owner = DictationOwner(kind: .keyboard, instanceID: "kb-cap")

      // Failed record with 300 bytes of audio must NOT be evicted or counted toward delivered cap.
      let failedClaim = try store.begin(owner: owner, language: "en-US")
      let failedPCM = makeEvenPCM(byte: 0xEE, byteCount: 300)
      try store.appendAudio(failedPCM, claim: failedClaim)
      try store.fail(reason: "offline", claim: failedClaim)

      // 3 delivered recordings of 200 bytes each (600 bytes total > 450 byte cap).
      clock.advance(by: 10)
      let d1 = try store.begin(owner: owner, language: "en-US")
      try store.appendAudio(makeEvenPCM(byte: 0x11, byteCount: 200), claim: d1)
      try store.finishCapture(claim: d1)
      try store.finishDelivery(claim: d1, raw: "one", final: "One.")

      clock.advance(by: 10)
      let d2 = try store.begin(owner: owner, language: "en-US")
      let pcm2 = makeEvenPCM(byte: 0x22, byteCount: 200)
      try store.appendAudio(pcm2, claim: d2)
      try store.finishCapture(claim: d2)
      try store.finishDelivery(claim: d2, raw: "two", final: "Two.")

      clock.advance(by: 10)
      let d3 = try store.begin(owner: owner, language: "en-US")
      let pcm3 = makeEvenPCM(byte: 0x33, byteCount: 200)
      try store.appendAudio(pcm3, claim: d3)
      try store.finishCapture(claim: d3)
      try store.finishDelivery(claim: d3, raw: "three", final: "Three.")

      #expect(store.savedAudioUsage() == 600)

      let purged = try store.purgeExpired(now: clock.now)
      #expect(purged == 1)
      #expect(store.savedAudioUsage() == 400)

      // Oldest delivered (d1) lost its audio, kept its transcript.
      #expect(try store.audioPieceURLs(id: d1.recordID).isEmpty)
      #expect(try store.record(id: d1.recordID)?.finalText == "One.")

      // Newer delivered (d2, d3) kept audio.
      #expect(try store.audio(id: d2.recordID) == pcm2)
      #expect(try store.audio(id: d3.recordID) == pcm3)

      // Failed record kept its audio untouched.
      #expect(try store.audio(id: failedClaim.recordID) == failedPCM)
    }
  }

  @Test("deleteDeliveredAudio(id:) and deleteAllDeliveredAudio() preserve text and pending audio")
  func explicitAudioDeletionPreservesTextAndPendingAudio() throws {
    try withTemporaryStoreDirectory { folder in
      let store = DictationStore(
        rootURL: folder.appendingPathComponent("Dictations", isDirectory: true),
        staleAfter: 10,
        savedRecordingsPolicyProvider: {
          SavedRecordingsPolicy(
            isEnabled: true, retentionInterval: 7 * 86_400, maxBytes: 100 * 1024 * 1024)
        }
      )
      let owner = DictationOwner(kind: .app)

      let failedClaim = try store.begin(owner: owner, language: "en-US")
      let failedPCM = makeEvenPCM(byte: 0xAA, byteCount: 100)
      try store.appendAudio(failedPCM, claim: failedClaim)
      try store.fail(reason: "network", claim: failedClaim)

      let d1 = try store.begin(owner: owner, language: "en-US")
      try store.appendAudio(makeEvenPCM(byte: 0x01, byteCount: 120), claim: d1)
      try store.finishCapture(claim: d1)
      try store.finishDelivery(claim: d1, raw: "first", final: "First.")

      let d2 = try store.begin(owner: owner, language: "en-US")
      try store.appendAudio(makeEvenPCM(byte: 0x02, byteCount: 180), claim: d2)
      try store.finishCapture(claim: d2)
      try store.finishDelivery(claim: d2, raw: "second", final: "Second.")

      #expect(store.savedAudioUsage() == 300)

      // Reject deleting audio on a failed/pending record via deleteDeliveredAudio.
      expectStoreError(
        .invalidStateTransition(
          recordID: failedClaim.recordID,
          from: .failed,
          operation: "deleteDeliveredAudio"
        )
      ) {
        try store.deleteDeliveredAudio(id: failedClaim.recordID)
      }

      // Single delivered audio deletion removes d1 audio only.
      try store.deleteDeliveredAudio(id: d1.recordID)
      #expect(try store.audioPieceURLs(id: d1.recordID).isEmpty)
      #expect(try store.record(id: d1.recordID)?.finalText == "First.")
      #expect(store.savedAudioUsage() == 180)

      // Bulk delivered audio deletion removes d2 audio and preserves d2 text and failed audio.
      let deletedCount = try store.deleteAllDeliveredAudio()
      #expect(deletedCount == 1)
      #expect(try store.audioPieceURLs(id: d2.recordID).isEmpty)
      #expect(try store.record(id: d2.recordID)?.finalText == "Second.")
      #expect(store.savedAudioUsage() == 0)
      #expect(try store.audio(id: failedClaim.recordID) == failedPCM)
    }
  }

  @Test("purgeExpired never enumerates delivered/ when saved recordings policy is enabled")
  func deliveredFolderIsolationWithEnabledPolicy() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(
        rootURL: rootURL,
        staleAfter: 10,
        retentionInterval: 7 * 86_400,
        now: { clock.now },
        savedRecordingsPolicyProvider: {
          SavedRecordingsPolicy(
            isEnabled: true,
            retentionInterval: 7 * 86_400,
            maxBytes: 256 * 1024 * 1024
          )
        }
      )
      let owner = DictationOwner(kind: .app)
      let deliveredClaim = try store.begin(owner: owner, language: "en-US")
      try store.finishCapture(claim: deliveredClaim)
      try store.finishDelivery(claim: deliveredClaim, raw: "done", final: "Done.")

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

      clock.advance(by: 30)
      #expect(store.savedAudioUsage() == 0)
      #expect(try store.purgeExpired() == 0)
    }
  }
}
