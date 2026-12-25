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

  @Test("cleanup is on when nothing was chosen or the file is damaged")
  func missingOrDamagedFileReadsAsOn() throws {
    try withFolder { folder in
      let store = CleanupSettingsStore(rootURL: folder)
      #expect(store.read().isOn)
      try Data("{ not json".utf8)
        .write(to: folder.appendingPathComponent("cleanup-settings.json"))
      #expect(store.read().isOn)
    }
  }

  @Test("what is written is read back")
  func writtenChoiceIsReadBack() throws {
    try withFolder { folder in
      var chosen = CleanupSettings()
      chosen.isOn = false
      try CleanupSettingsStore(rootURL: folder).write(chosen)
      #expect(CleanupSettingsStore(rootURL: folder).read() == chosen)
    }
  }
}
