import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("CleanupSettingsStore")
struct CleanupSettingsStoreTests {
  private func withFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
  }

  @Test("shipped defaults when nothing was chosen or the file is damaged")
  func missingOrDamagedFileReadsDefaults() throws {
    try withFolder { folder in
      let store = CleanupSettingsStore(rootURL: folder)
      let defaults = store.read()
      #expect(defaults.isOn == true)
      #expect(defaults.spokenEmoji == true)
      #expect(defaults.spokenPunctuation == false)
      #expect(defaults.casualMode == false)

      try Data("{ not json".utf8)
        .write(to: folder.appendingPathComponent("cleanup-settings.json"))
      #expect(store.read() == CleanupSettings())
    }
  }

  @Test("legacy v1 cleanup-settings.json without writing options decodes seamlessly")
  func legacyFileUpgradesWithShippedDefaults() throws {
    try withFolder { folder in
      let file = folder.appendingPathComponent("cleanup-settings.json")
      let store = CleanupSettingsStore(rootURL: folder)

      try Data(#"{"isOn":true}"#.utf8).write(to: file)
      #expect(
        store.read()
          == CleanupSettings(
            isOn: true, spokenEmoji: true, spokenPunctuation: false, casualMode: false))

      try Data(#"{"isOn":false}"#.utf8).write(to: file)
      #expect(
        store.read()
          == CleanupSettings(
            isOn: false, spokenEmoji: true, spokenPunctuation: false, casualMode: false))
    }
  }

  @Test("what is written is read back, and saving one switch leaves others intact")
  func writtenChoiceAndPartialSave() throws {
    try withFolder { folder in
      let store = CleanupSettingsStore(rootURL: folder)
      var chosen = CleanupSettings()
      chosen.isOn = false
      chosen.spokenEmoji = false
      chosen.spokenPunctuation = true
      chosen.casualMode = true
      try store.write(chosen)
      #expect(store.read() == chosen)

      let updated = try store.save(true, to: \.isOn)
      #expect(updated.isOn == true)
      #expect(updated.spokenEmoji == false)
      #expect(updated.spokenPunctuation == true)
      #expect(updated.casualMode == true)
      #expect(store.read() == updated)
    }
  }
}
