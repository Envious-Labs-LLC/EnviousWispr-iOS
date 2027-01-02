import Foundation
import Testing

@testable import EnviousWisprCore

/// An iPhone backup takes the folder the app and the keyboard share. What is marked to be left out is
/// the exception, and a mark on a folder covers all that is in it. Apple calls the mark guidance, not
/// a promise, so this proves our marks and not what a restore brings back. What the app's pages say
/// about backups rests on it. The choices kept in preferences go with a backup, as iOS decides. The AI
/// key is not a file: it is in the Keychain and stays with this iPhone (`KeychainAPIKeyStoreTests`).
@Suite("Backup")
struct BackupTests {
  @Test("texts, waiting words, dictionary and settings go in a backup, recordings are marked out")
  func onlyRecordingsAreMarkedToBeLeftOut() throws {
    try withTemporaryStoreDirectory { shared in
      let dictations = DictationStore(rootURL: shared.appendingPathComponent("Dictations"))
      let app = DictationOwner(kind: .app)
      // Words that wait to be inserted, their recording still beside them
      let waiting = try dictations.begin(owner: app, language: "en-US")
      try dictations.appendAudio(makeEvenPCM(byte: 1, byteCount: 320), claim: waiting)
      try dictations.finishCapture(claim: waiting)
      try dictations.saveText(raw: "heard", final: "written", claim: waiting)
      // A dictation in the history
      let delivered = try dictations.begin(owner: app, language: "en-US")
      try dictations.finishCapture(claim: delivered)
      try dictations.finishDelivery(claim: delivered, raw: "heard", final: "written")

      let folder = shared.appendingPathComponent("Dictionary")
      let dictionary = CustomDictionaryStore(rootURL: folder)
      // A dictionary that could not be read is kept aside, then a new one begins
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try Data("{ not json".utf8).write(to: folder.appendingPathComponent("custom-words.json"))
      let keptAside = try #require(try dictionary.quarantineCorruptedFile())
      _ = try dictionary.add(word: "Zephyrly")

      try TypingSettingsStore(rootURL: shared).write(TypingSettings())

      let recordings = try dictations.audioPieceURLs(id: waiting.recordID)
      #expect(!recordings.isEmpty)
      for recording in recordings {
        #expect(try !isInBackup(recording, sharing: shared), "\(recording.lastPathComponent)")
      }
      for path in [
        "Dictations/records/\(waiting.recordID.uuidString).json",
        "Dictations/delivered/\(delivered.recordID.uuidString).json",
        "Dictionary/custom-words.json",
        "Dictionary/\(keptAside.lastPathComponent)",
        "typing-settings.json",
      ] {
        let file = shared.appendingPathComponent(path)
        #expect(try isInBackup(file, sharing: shared), "\(path)")
      }
    }
  }

  @Test(
    "retained delivered dictation recordings stay marked out of backups while delivered text stays eligible"
  )
  func retainedDeliveredRecordingsAreExcludedFromBackup() throws {
    try withTemporaryStoreDirectory { shared in
      let settingsStore = SavedRecordingsSettingsStore(rootURL: shared)
      try settingsStore.write(
        SavedRecordingsSettings(
          isEnabled: true,
          retention: .sevenDays,
          storageCap: .mb256
        )
      )
      let dictations = DictationStore(
        rootURL: shared.appendingPathComponent("Dictations"),
        savedRecordingsPolicyProvider: { settingsStore.policy }
      )
      let app = DictationOwner(kind: .app)
      let delivered = try dictations.begin(owner: app, language: "en-US")
      try dictations.appendAudio(makeEvenPCM(byte: 7, byteCount: 640), claim: delivered)
      try dictations.finishCapture(claim: delivered)
      try dictations.finishDelivery(claim: delivered, raw: "heard", final: "written")

      let recordings = try dictations.audioPieceURLs(id: delivered.recordID)
      #expect(!recordings.isEmpty)
      for recording in recordings {
        #expect(try !isInBackup(recording, sharing: shared), "\(recording.lastPathComponent)")
      }

      let deliveredJSON = shared.appendingPathComponent(
        "Dictations/delivered/\(delivered.recordID.uuidString).json")
      #expect(try isInBackup(deliveredJSON, sharing: shared))
    }
  }

  /// No mark on the file or on any folder above it, up to and with the shared folder.
  private func isInBackup(_ file: URL, sharing shared: URL) throws -> Bool {
    var url = URL(fileURLWithPath: file.path)
    while url.path.count >= shared.path.count {
      // A new URL each time, because a URL remembers what it read before.
      let values = try URL(fileURLWithPath: url.path).resourceValues(
        forKeys: [.isExcludedFromBackupKey])
      if values.isExcludedFromBackup == true { return false }
      url.deleteLastPathComponent()
    }
    return true
  }
}
