import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("AppearanceSettingsStore")
struct AppearanceSettingsStoreTests {
  private func withFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
  }

  @Test("appearance follows system when nothing was chosen or the file is damaged")
  func missingOrDamagedFileReadsAsSystem() throws {
    let initial = AppearanceSettings()
    #expect(initial.preference == .system)
    try withFolder { folder in
      let store = AppearanceSettingsStore(rootURL: folder)
      #expect(store.read() == AppearanceSettings(preference: .system))
      try Data("{ not json".utf8)
        .write(to: folder.appendingPathComponent("appearance-settings.json"))
      #expect(store.read() == AppearanceSettings(preference: .system))
    }
  }

  @Test("unknown, missing, or invalid preference values default to system")
  func unknownOrMissingPreferenceDefaultsToSystem() throws {
    try withFolder { folder in
      let file = folder.appendingPathComponent("appearance-settings.json")
      let store = AppearanceSettingsStore(rootURL: folder)

      try Data(#"{}"#.utf8).write(to: file)
      #expect(store.read().preference == .system)

      try Data(#"{"preference":"sepia"}"#.utf8).write(to: file)
      #expect(store.read().preference == .system)

      try Data(#"{"preference":42}"#.utf8).write(to: file)
      #expect(store.read().preference == .system)
    }
  }

  @Test("each written preference is read back")
  func writtenPreferencesRoundTrip() throws {
    try withFolder { folder in
      let store = AppearanceSettingsStore(rootURL: folder)
      for preference in AppearancePreference.allCases {
        try store.write(AppearanceSettings(preference: preference))
        #expect(store.read() == AppearanceSettings(preference: preference))
      }
    }
  }
}
