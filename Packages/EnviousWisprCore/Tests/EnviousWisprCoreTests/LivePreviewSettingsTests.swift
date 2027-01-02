import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("LivePreviewSettingsStore")
struct LivePreviewSettingsTests {
  private func withFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
  }

  @Test("defaults to enabled when nothing was chosen or the file is damaged")
  func missingOrDamagedFileReadsAsEnabled() throws {
    #expect(LivePreviewSettings().isEnabled == true)
    try withFolder { folder in
      let store = LivePreviewSettingsStore(rootURL: folder)
      #expect(store.read() == LivePreviewSettings(isEnabled: true))
      try Data("{ not json".utf8)
        .write(to: folder.appendingPathComponent("live-preview-settings.json"))
      #expect(store.read() == LivePreviewSettings(isEnabled: true))
    }
  }

  @Test("missing or invalid isEnabled field defaults to enabled")
  func missingOrInvalidFieldDefaultsToEnabled() throws {
    try withFolder { folder in
      let file = folder.appendingPathComponent("live-preview-settings.json")
      let store = LivePreviewSettingsStore(rootURL: folder)

      try Data(#"{}"#.utf8).write(to: file)
      #expect(store.read().isEnabled == true)

      try Data(#"{"isEnabled":"no"}"#.utf8).write(to: file)
      #expect(store.read().isEnabled == true)

      try Data(#"{"isEnabled":0}"#.utf8).write(to: file)
      #expect(store.read().isEnabled == true)
    }
  }

  @Test("toggling off and back on persists round-trip via write and save")
  func roundTripPersistence() throws {
    try withFolder { folder in
      let store = LivePreviewSettingsStore(rootURL: folder)
      let disabled = try store.save(false)
      #expect(disabled == LivePreviewSettings(isEnabled: false))
      #expect(store.read() == LivePreviewSettings(isEnabled: false))

      let enabled = try store.save(true)
      #expect(enabled == LivePreviewSettings(isEnabled: true))
      #expect(store.read() == LivePreviewSettings(isEnabled: true))

      try store.write(LivePreviewSettings(isEnabled: false))
      #expect(store.read() == LivePreviewSettings(isEnabled: false))
    }
  }

  @Test("blank app group identifier returns nil and convenience helper defaults to true")
  func blankAppGroupReturnsNil() {
    #expect(LivePreviewSettingsStore(appGroup: "") == nil)
    #expect(LivePreviewSettingsStore(appGroup: "   ") == nil)
    #expect(LivePreviewSettingsStore.isEnabled(in: "   ") == true)
  }

  @Test("write and save propagate filesystem errors when root path is blocked by a file")
  func writeAndSavePropagateErrors() throws {
    try withFolder { folder in
      let blockingFile = folder.appendingPathComponent("not-a-directory")
      try Data("occupied".utf8).write(to: blockingFile)
      let store = LivePreviewSettingsStore(rootURL: blockingFile)

      #expect(throws: (any Error).self) {
        try store.write(LivePreviewSettings(isEnabled: false))
      }
      #expect(throws: (any Error).self) {
        try store.save(false)
      }
    }
  }

  @Test("concurrent writes serialize cleanly under file lock")
  func concurrentWritesSerializeCleanly() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = LivePreviewSettingsStore(rootURL: folder)

    let values = [false, true]
    try await withThrowingTaskGroup(of: Void.self) { group in
      for index in 0..<24 {
        let isEnabled = values[index % values.count]
        group.addTask {
          _ = try store.save(isEnabled)
        }
      }
      try await group.waitForAll()
    }

    let data = try Data(contentsOf: store.fileURL)
    let raw = try JSONDecoder().decode([String: Bool].self, from: data)
    let final = try JSONDecoder().decode(LivePreviewSettings.self, from: data)
    #expect(raw["isEnabled"] == final.isEnabled)
    #expect(values.contains(final.isEnabled))
  }
}
