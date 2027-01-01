import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("OtherAudioSettingsStore")
struct OtherAudioSettingsStoreTests {
  private func withFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
  }

  @Test("pauses other audio when nothing was chosen or the file is damaged")
  func missingOrDamagedFileReadsAsPause() throws {
    try withFolder { folder in
      let store = OtherAudioSettingsStore(rootURL: folder)
      #expect(store.read() == OtherAudioSettings(mode: .pause))
      try Data("{ not json".utf8)
        .write(to: folder.appendingPathComponent("other-audio-settings.json"))
      #expect(store.read() == OtherAudioSettings(mode: .pause))
    }
  }

  @Test("unknown or empty mode JSON falls back to pause")
  func unknownModeFallsBackToPause() throws {
    try withFolder { folder in
      let fileURL = folder.appendingPathComponent("other-audio-settings.json")
      let store = OtherAudioSettingsStore(rootURL: folder)

      try Data(#"{"mode":"somethingElse"}"#.utf8).write(to: fileURL)
      #expect(store.read() == OtherAudioSettings(mode: .pause))

      try Data("{}".utf8).write(to: fileURL)
      #expect(store.read() == OtherAudioSettings(mode: .pause))
    }
  }

  @Test("written and saved modes are read back")
  func writtenAndSavedModesRoundTrip() throws {
    try withFolder { folder in
      let store = OtherAudioSettingsStore(rootURL: folder)
      for mode in OtherAudioMode.allCases {
        let saved = try store.save(mode)
        #expect(saved == OtherAudioSettings(mode: mode))
        #expect(store.read() == OtherAudioSettings(mode: mode))
      }

      try store.write(OtherAudioSettings(mode: .duck))
      #expect(store.read() == OtherAudioSettings(mode: .duck))
    }
  }

  @Test("concurrent writes serialize cleanly under file lock")
  func concurrentWritesSerializeCleanly() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = OtherAudioSettingsStore(rootURL: folder)

    let modes = OtherAudioMode.allCases
    try await withThrowingTaskGroup(of: Void.self) { group in
      for index in 0..<24 {
        let mode = modes[index % modes.count]
        group.addTask {
          _ = try store.save(mode)
        }
      }
      try await group.waitForAll()
    }

    let final = store.read()
    #expect(modes.contains(final.mode))
  }
}
