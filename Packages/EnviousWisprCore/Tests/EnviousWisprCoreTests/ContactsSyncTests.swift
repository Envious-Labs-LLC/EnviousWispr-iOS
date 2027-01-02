import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("ContactsSync")
struct ContactsSyncTests {
  private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("contacts-sync-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
  }

  @Test("settings default to off when missing or damaged and round-trip enabled state")
  func settingsDefaultsAndRoundTrip() throws {
    #expect(ContactsSyncSettings().isEnabled == false)
    #expect(ContactsSyncSettingsStore(appGroup: "   ") == nil)

    try withTemporaryDirectory { folder in
      let store = ContactsSyncSettingsStore(rootURL: folder)
      #expect(store.read() == ContactsSyncSettings(isEnabled: false))

      let fileURL = folder.appendingPathComponent("contacts-sync-settings.json")
      try Data("{ not json".utf8).write(to: fileURL)
      #expect(store.read().isEnabled == false)

      try Data(#"{}"#.utf8).write(to: fileURL)
      #expect(store.read().isEnabled == false)

      try Data(#"{"isEnabled":"yes"}"#.utf8).write(to: fileURL)
      #expect(store.read().isEnabled == false)

      let enabled = try store.setEnabled(true)
      #expect(enabled == ContactsSyncSettings(isEnabled: true))
      #expect(store.read() == ContactsSyncSettings(isEnabled: true))

      let disabled = try store.setEnabled(false)
      #expect(disabled == ContactsSyncSettings(isEnabled: false))
      #expect(store.read() == ContactsSyncSettings(isEnabled: false))
    }
  }

  @Test("state store persists only opaque contact and word IDs with 0700/0600 permissions")
  func stateStorePrivacyPermissionsAndDeduplication() throws {
    try withTemporaryDirectory { folder in
      let appSupportDir = folder.appendingPathComponent("EnviousWispr", isDirectory: true)
      let store = ContactsSyncStateStore(rootURL: appSupportDir)

      let initial = try store.read()
      #expect(initial == ContactsSyncState())

      let wordID1 = UUID()
      let wordID2 = UUID()
      let firstDate = Date(timeIntervalSince1970: 1_770_000_000)

      let afterFirst = try store.recordSync(
        contactIDs: ["contact-alpha", "contact-beta", ""],
        wordIDs: [wordID1],
        syncedAt: firstDate
      )
      #expect(afterFirst.version == ContactsSyncState.currentVersion)
      #expect(afterFirst.lastSyncedAt == firstDate)
      #expect(afterFirst.syncedContactIDs == ["contact-alpha", "contact-beta"])
      #expect(afterFirst.syncedWordIDs == [wordID1])

      let secondDate = firstDate.addingTimeInterval(60)
      let afterSecond = try store.recordSync(
        contactIDs: ["contact-beta", "contact-gamma"],
        wordIDs: [wordID1, wordID2],
        syncedAt: secondDate
      )
      #expect(afterSecond.lastSyncedAt == secondDate)
      #expect(afterSecond.syncedContactIDs == ["contact-alpha", "contact-beta", "contact-gamma"])
      #expect(afterSecond.syncedWordIDs == [wordID1, wordID2])

      let dirAttrs = try FileManager.default.attributesOfItem(atPath: appSupportDir.path)
      let dirPerms = (dirAttrs[.posixPermissions] as? NSNumber)?.intValue
      #expect(dirPerms == 0o700)

      let fileAttrs = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
      let filePerms = (fileAttrs[.posixPermissions] as? NSNumber)?.intValue
      #expect(filePerms == 0o600)

      // Verify persisted JSON contains only metadata keys and never contact name strings.
      let rawData = try Data(contentsOf: store.fileURL)
      let jsonObject = try #require(
        JSONSerialization.jsonObject(with: rawData) as? [String: Any]
      )
      #expect(
        Set(jsonObject.keys)
          == Set([
            "version", "lastSyncedAt", "syncedContactIDs", "syncedWordIDs",
          ])
      )
      let rawString = try #require(String(data: rawData, encoding: .utf8))
      #expect(!rawString.contains("Siobhan"))
      #expect(!rawString.contains("O'Connor"))

      try store.clear()
      #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
      #expect(try store.read() == ContactsSyncState())
    }
  }

  @Test("state store throws corruptedFile on invalid JSON or unsupported version")
  func stateStoreCorruptedHandling() throws {
    try withTemporaryDirectory { folder in
      let store = ContactsSyncStateStore(rootURL: folder)
      try DurableFileIO.prepareDirectory(at: folder)

      try Data("{ bad json".utf8).write(to: store.fileURL)
      #expect(throws: ContactsSyncStateError.corruptedFile) {
        _ = try store.read()
      }

      try Data(#"{"version":99,"syncedContactIDs":[],"syncedWordIDs":[]}"#.utf8)
        .write(to: store.fileURL)
      #expect(throws: ContactsSyncStateError.corruptedFile) {
        _ = try store.read()
      }
    }
  }

  @Test("importRecordsReturningIDs returns exact created UUIDs and skips duplicates")
  func importRecordsReturningIDsAndSelectiveRemoval() throws {
    try withTemporaryDirectory { folder in
      let dictionary = CustomDictionaryStore(rootURL: folder)

      let emptyOutcome = try dictionary.importRecordsReturningIDs([])
      #expect(emptyOutcome.added == 0)
      #expect(emptyOutcome.skippedExisting == 0)
      #expect(emptyOutcome.createdWordIDs.isEmpty)
      #expect(!FileManager.default.fileExists(atPath: dictionary.fileURL.path))

      let manualRecord = try dictionary.add(word: "EnviousWispr", aliases: ["envious whisper"])
      let editedRecord = try dictionary.add(word: "Saurabh")
      _ = try dictionary.update(
        id: editedRecord.id,
        word: "Saurabh",
        aliases: ["saw rub"]
      )

      let batch: [CustomWordsTransferEntry] = [
        CustomWordsTransferEntry(word: "Siobhan"),
        CustomWordsTransferEntry(word: "enviouswispr"),  // case-insensitive duplicate
        CustomWordsTransferEntry(word: "Niamh"),
        CustomWordsTransferEntry(word: "   "),  // invalid empty entry
      ]
      let outcome = try dictionary.importRecordsReturningIDs(batch)
      #expect(outcome.added == 2)
      #expect(outcome.skippedExisting == 1)
      #expect(outcome.createdWordIDs.count == 2)

      let records = try dictionary.readRecords()
      let syncedRecords = records.filter { outcome.createdWordIDs.contains($0.id) }
      #expect(Set(syncedRecords.map(\.word)) == Set(["Siobhan", "Niamh"]))

      // Removing synced word UUIDs leaves manual and user-edited words untouched.
      let removedCount = try dictionary.removeMany(ids: Set(outcome.createdWordIDs))
      #expect(removedCount == 2)

      let remaining = try dictionary.readRecords()
      #expect(Set(remaining.map(\.id)) == Set([manualRecord.id, editedRecord.id]))
      #expect(remaining.first { $0.id == editedRecord.id }?.aliases == ["saw rub"])
    }
  }

  @Test("incremental sync deduplicates contact IDs, skips existing words, and survives removal")
  func incrementalSyncWorkflow() throws {
    try withTemporaryDirectory { folder in
      let dictionary = CustomDictionaryStore(rootURL: folder)
      let stateStore = ContactsSyncStateStore(rootURL: folder)
      let settingsStore = ContactsSyncSettingsStore(rootURL: folder)

      let manualWord = try dictionary.add(word: "CustomTerm")
      _ = try settingsStore.setEnabled(true)

      let firstFetch: [(id: String, name: ContactNameRecord)] = [
        ("c-1", ContactNameRecord(givenName: "Siobhan", familyName: "O'Connor")),
        // Ordinary words are skipped by ContactNameExtractor.
        ("c-2", ContactNameRecord(givenName: "John", familyName: "Smith")),
      ]

      // Pass 1: sync c-1 and c-2.
      let state1 = try stateStore.read()
      let seen1 = Set(state1.syncedContactIDs)
      let unsynced1 = firstFetch.filter { !seen1.contains($0.id) }
      let extracted1 = ContactNameExtractor.extractWords(
        from: unsynced1.map(\.name),
        existing: try dictionary.readRecords()
      )
      let imported1 = try dictionary.importRecordsReturningIDs(extracted1.toAdd)
      try stateStore.recordSync(
        contactIDs: unsynced1.map(\.id),
        wordIDs: imported1.createdWordIDs
      )
      #expect(
        Set(try dictionary.readRecords().map(\.word)) == Set(["CustomTerm", "Siobhan", "O'Connor"]))

      // Pass 2 (idempotent repeat with same contacts): zero new contacts, zero dictionary writes.
      let state2 = try stateStore.read()
      let seen2 = Set(state2.syncedContactIDs)
      let unsynced2 = firstFetch.filter { !seen2.contains($0.id) }
      #expect(unsynced2.isEmpty)

      // Pass 3 (new contact added): only c-3 is extracted and imported.
      let secondFetch =
        firstFetch + [
          ("c-3", ContactNameRecord(givenName: "Aoife", familyName: "Siobhan", nickname: "Fifi"))
        ]
      let seen3 = Set(try stateStore.read().syncedContactIDs)
      let unsynced3 = secondFetch.filter { !seen3.contains($0.id) }
      #expect(unsynced3.map(\.id) == ["c-3"])
      let extracted3 = ContactNameExtractor.extractWords(
        from: unsynced3.map(\.name),
        existing: try dictionary.readRecords()
      )
      let imported3 = try dictionary.importRecordsReturningIDs(extracted3.toAdd)
      let finalState = try stateStore.recordSync(
        contactIDs: unsynced3.map(\.id),
        wordIDs: imported3.createdWordIDs
      )
      #expect(Set(finalState.syncedContactIDs) == Set(["c-1", "c-2", "c-3"]))
      #expect(
        Set(try dictionary.readRecords().map(\.word))
          == Set(["CustomTerm", "Siobhan", "O'Connor", "Aoife", "Fifi"])
      )

      // Remove synced names + turn off sync: only manual word stays.
      let removed = try ContactsSyncOperations.removeSyncedNames(
        settingsStore: settingsStore,
        stateStore: stateStore,
        dictionaryStore: dictionary
      )
      #expect(removed == 4)
      #expect(try dictionary.readRecords() == [manualWord])
      #expect(settingsStore.read().isEnabled == false)
      #expect(try stateStore.read() == ContactsSyncState())
    }
  }

  @Test("applyIncrementalSync rolls back created dictionary words when state write fails")
  func applyIncrementalSyncRollsBackCreatedWordsOnStateFailure() throws {
    try withTemporaryDirectory { folder in
      let dictionaryDir = folder.appendingPathComponent("Dictionary", isDirectory: true)
      let stateDir = folder.appendingPathComponent("AppSupport", isDirectory: true)
      try FileManager.default.createDirectory(at: dictionaryDir, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)

      let dictionary = CustomDictionaryStore(rootURL: dictionaryDir)
      let stateStore = ContactsSyncStateStore(rootURL: stateDir)
      let manualWord = try dictionary.add(word: "ManualTerm")

      // Pre-create the lock path as a directory so stateStore.read() returns empty state
      // (no file yet) while stateStore.recordSync(...) fails deterministically with EISDIR.
      let lockURL = stateStore.fileURL.deletingLastPathComponent()
        .appendingPathComponent("\(stateStore.fileURL.lastPathComponent).lock")
      try FileManager.default.createDirectory(at: lockURL, withIntermediateDirectories: true)

      #expect(throws: Error.self) {
        _ = try ContactsSyncOperations.applyIncrementalSync(
          contacts: [
            ContactsSyncInput(
              identifier: "c-rollback",
              nameRecord: ContactNameRecord(givenName: "Siobhan", familyName: "O'Connor")
            )
          ],
          dictionaryStore: dictionary,
          stateStore: stateStore
        )
      }

      // Newly inserted words must be rolled back; manual word must remain untouched.
      #expect(try dictionary.readRecords() == [manualWord])
      #expect(!FileManager.default.fileExists(atPath: stateStore.fileURL.path))
    }
  }

  @Test("removeSyncedNames persists isEnabled = false before reading or clearing state")
  func removeSyncedNamesDisablesSettingsFirstOnFailure() throws {
    try withTemporaryDirectory { folder in
      let dictionary = CustomDictionaryStore(rootURL: folder)
      let stateStore = ContactsSyncStateStore(rootURL: folder)
      let settingsStore = ContactsSyncSettingsStore(rootURL: folder)

      let manualWord = try dictionary.add(word: "ManualTerm")
      _ = try settingsStore.setEnabled(true)

      let syncResult = try ContactsSyncOperations.applyIncrementalSync(
        contacts: [
          ContactsSyncInput(
            identifier: "c-1",
            nameRecord: ContactNameRecord(givenName: "Siobhan", familyName: "O'Connor")
          )
        ],
        dictionaryStore: dictionary,
        stateStore: stateStore
      )
      #expect(syncResult.addedWords == 2)
      #expect(syncResult.newContactCount == 1)

      // Corrupt state file so removal fails after writing settings.
      try Data("{ corrupt".utf8).write(to: stateStore.fileURL)

      #expect(throws: ContactsSyncStateError.corruptedFile) {
        _ = try ContactsSyncOperations.removeSyncedNames(
          settingsStore: settingsStore,
          stateStore: stateStore,
          dictionaryStore: dictionary
        )
      }

      // Fail-closed invariant: opt-in setting is already disabled even though state read failed.
      #expect(settingsStore.read().isEnabled == false)
      #expect((try dictionary.readRecords()).contains(manualWord))
    }
  }

  @Test("removeSyncedNames preserves dictionary words and state when disabling settings fails")
  func removeSyncedNamesStopsIfSettingsWriteFails() throws {
    try withTemporaryDirectory { folder in
      let settingsDir = folder.appendingPathComponent("Settings", isDirectory: true)
      let dictDir = folder.appendingPathComponent("Dict", isDirectory: true)
      let stateDir = folder.appendingPathComponent("State", isDirectory: true)
      try FileManager.default.createDirectory(at: settingsDir, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: dictDir, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)

      let settingsStore = ContactsSyncSettingsStore(rootURL: settingsDir)
      let dictionary = CustomDictionaryStore(rootURL: dictDir)
      let stateStore = ContactsSyncStateStore(rootURL: stateDir)

      _ = try settingsStore.setEnabled(true)
      let syncResult = try ContactsSyncOperations.applyIncrementalSync(
        contacts: [
          ContactsSyncInput(
            identifier: "c-keep",
            nameRecord: ContactNameRecord(givenName: "Siobhan", familyName: "O'Connor")
          )
        ],
        dictionaryStore: dictionary,
        stateStore: stateStore
      )
      #expect(syncResult.addedWords == 2)

      // Block settings lock file so disabling isEnabled fails deterministically.
      let settingsLockURL = settingsDir.appendingPathComponent("contacts-sync-settings.json.lock")
      try FileManager.default.removeItem(at: settingsLockURL)
      try FileManager.default.createDirectory(
        at: settingsLockURL, withIntermediateDirectories: true)

      #expect(throws: Error.self) {
        _ = try ContactsSyncOperations.removeSyncedNames(
          settingsStore: settingsStore,
          stateStore: stateStore,
          dictionaryStore: dictionary
        )
      }

      #expect(settingsStore.read().isEnabled == true)
      #expect(Set(try dictionary.readRecords().map(\.word)) == Set(["Siobhan", "O'Connor"]))
      #expect((try stateStore.read()).syncedWordIDs.count == 2)
    }
  }
}
