import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("LearningSettingsStore")
struct LearningSettingsStoreTests {
  private func withFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
  }

  @Test("learning starts on when nothing was chosen or the file is damaged")
  func missingOrDamagedFileReadsAsOn() throws {
    let initial = LearningSettings()
    #expect(initial.isOn == true)
    try withFolder { folder in
      let store = LearningSettingsStore(rootURL: folder)
      #expect(store.read() == LearningSettings(isOn: true))
      try Data("{ not json".utf8)
        .write(to: folder.appendingPathComponent("learning-settings.json"))
      #expect(store.read() == LearningSettings(isOn: true))
    }
  }

  @Test("missing or invalid isOn field defaults to on")
  func missingOrInvalidFieldDefaultsToOn() throws {
    try withFolder { folder in
      let file = folder.appendingPathComponent("learning-settings.json")
      let store = LearningSettingsStore(rootURL: folder)

      try Data(#"{}"#.utf8).write(to: file)
      #expect(store.read().isOn == true)

      try Data(#"{"isOn":"no"}"#.utf8).write(to: file)
      #expect(store.read().isOn == true)

      try Data(#"{"isOn":0}"#.utf8).write(to: file)
      #expect(store.read().isOn == true)
    }
  }

  @Test("turning learning off and back on persists round-trip")
  func roundTripPersistence() throws {
    try withFolder { folder in
      let store = LearningSettingsStore(rootURL: folder)
      try store.write(LearningSettings(isOn: false))
      #expect(store.read() == LearningSettings(isOn: false))

      try store.write(LearningSettings(isOn: true))
      #expect(store.read() == LearningSettings(isOn: true))
    }
  }

  @Test("blank app group identifier returns nil")
  func blankAppGroupReturnsNil() {
    #expect(LearningSettingsStore(appGroup: "   ") == nil)
  }
}
