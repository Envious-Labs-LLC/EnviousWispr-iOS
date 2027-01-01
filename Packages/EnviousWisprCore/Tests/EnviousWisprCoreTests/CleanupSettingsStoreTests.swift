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
      let store = CleanupSettingsStore(rootURL: folder)
      var chosen = CleanupSettings()
      chosen.isOn = false
      chosen.spokenPunctuation = true
      chosen.casualMode = true
      chosen.spokenEmoji = false
      try store.write(chosen)
      #expect(store.read() == chosen)
    }
  }

  @Test("legacy JSON without new fields keeps cleanup and spoken emoji on and new options off")
  func legacyJSONDecodesWithExpectedDefaults() throws {
    try withFolder { folder in
      let fileURL = folder.appendingPathComponent("cleanup-settings.json")
      try Data(#"{"isOn":false}"#.utf8).write(to: fileURL)
      let store = CleanupSettingsStore(rootURL: folder)
      let offLegacy = store.read()
      #expect(
        offLegacy
          == CleanupSettings(
            isOn: false, spokenPunctuation: false, casualMode: false, spokenEmoji: true))

      try Data("{}".utf8).write(to: fileURL)
      let emptyLegacy = store.read()
      #expect(
        emptyLegacy
          == CleanupSettings(
            isOn: true, spokenPunctuation: false, casualMode: false, spokenEmoji: true))
    }
  }

  @Test("saving one toggle preserves the other saved toggles")
  func saveUpdatesSingleKeyPath() throws {
    try withFolder { folder in
      let store = CleanupSettingsStore(rootURL: folder)
      let afterPunct = try store.save(true, to: \.spokenPunctuation)
      #expect(
        afterPunct
          == CleanupSettings(
            isOn: true, spokenPunctuation: true, casualMode: false, spokenEmoji: true))

      let afterCasual = try store.save(true, to: \.casualMode)
      #expect(
        afterCasual
          == CleanupSettings(
            isOn: true, spokenPunctuation: true, casualMode: true, spokenEmoji: true))

      let afterEmoji = try store.save(false, to: \.spokenEmoji)
      #expect(
        afterEmoji
          == CleanupSettings(
            isOn: true, spokenPunctuation: true, casualMode: true, spokenEmoji: false))

      let afterMain = try store.save(false, to: \.isOn)
      #expect(
        afterMain
          == CleanupSettings(
            isOn: false, spokenPunctuation: true, casualMode: true, spokenEmoji: false))
      #expect(store.read() == afterMain)
    }
  }

  @Test("concurrent saves preserve sibling toggles")
  func concurrentSavesPreserveSiblingToggles() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = CleanupSettingsStore(rootURL: folder)

    for iteration in 0..<20 {
      try store.write(CleanupSettings())
      try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask { _ = try store.save(true, to: \.spokenPunctuation) }
        group.addTask { _ = try store.save(true, to: \.casualMode) }
        group.addTask { _ = try store.save(false, to: \.spokenEmoji) }
        if iteration.isMultiple(of: 2) {
          group.addTask { _ = try store.save(false, to: \.isOn) }
        }
        try await group.waitForAll()
      }
      let final = store.read()
      #expect(final.spokenPunctuation)
      #expect(final.casualMode)
      #expect(!final.spokenEmoji)
      #expect(final.isOn == !iteration.isMultiple(of: 2))
    }
  }
}
