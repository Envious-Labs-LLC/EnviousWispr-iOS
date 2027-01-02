import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("SilenceStopSettingsStore")
struct SilenceStopSettingsStoreTests {
  private func withFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
  }

  @Test("seconds property returns nil for off and exact positive values otherwise")
  func delaySecondsMapping() {
    #expect(SilenceStopDelay.off.seconds == nil)
    #expect(SilenceStopDelay.twoSeconds.seconds == 2.0)
    #expect(SilenceStopDelay.threeSeconds.seconds == 3.0)
    #expect(SilenceStopDelay.fiveSeconds.seconds == 5.0)
  }

  @Test("defaults to off when nothing was chosen or the file is damaged")
  func missingOrDamagedFileReadsAsOff() throws {
    try withFolder { folder in
      let store = SilenceStopSettingsStore(rootURL: folder)
      #expect(store.read() == SilenceStopSettings(delay: .off))
      try Data("{ not json".utf8)
        .write(to: folder.appendingPathComponent("silence-stop-settings.json"))
      #expect(store.read() == SilenceStopSettings(delay: .off))
    }
  }

  @Test("unknown or empty delay JSON falls back to off")
  func unknownDelayFallsBackToOff() throws {
    try withFolder { folder in
      let fileURL = folder.appendingPathComponent("silence-stop-settings.json")
      let store = SilenceStopSettingsStore(rootURL: folder)

      try Data(#"{"delay":"tenSeconds"}"#.utf8).write(to: fileURL)
      #expect(store.read() == SilenceStopSettings(delay: .off))

      try Data("{}".utf8).write(to: fileURL)
      #expect(store.read() == SilenceStopSettings(delay: .off))
    }
  }

  @Test("written and saved delays are read back")
  func writtenAndSavedDelaysRoundTrip() throws {
    try withFolder { folder in
      let store = SilenceStopSettingsStore(rootURL: folder)
      for delay in SilenceStopDelay.allCases {
        let saved = try store.save(delay)
        #expect(saved == SilenceStopSettings(delay: delay))
        #expect(store.read() == SilenceStopSettings(delay: delay))
      }

      try store.write(SilenceStopSettings(delay: .threeSeconds))
      #expect(store.read() == SilenceStopSettings(delay: .threeSeconds))
    }
  }

  @Test("concurrent writes serialize cleanly under file lock")
  func concurrentWritesSerializeCleanly() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = SilenceStopSettingsStore(rootURL: folder)

    let delays = SilenceStopDelay.allCases
    try await withThrowingTaskGroup(of: Void.self) { group in
      for index in 0..<24 {
        let delay = delays[index % delays.count]
        group.addTask {
          _ = try store.save(delay)
        }
      }
      try await group.waitForAll()
    }

    let final = store.read()
    #expect(delays.contains(final.delay))
  }
}
