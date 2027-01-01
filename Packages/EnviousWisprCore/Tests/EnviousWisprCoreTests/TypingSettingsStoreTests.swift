import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("TypingSettingsStore")
struct TypingSettingsStoreTests {
  private func withFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
  }

  @Test("all is on but key vibration when nothing was chosen or the file is damaged")
  func missingOrDamagedFileReadsAsDefaults() throws {
    let start = TypingSettings()
    #expect(
      start.autocorrect && start.automaticCapitals && start.doubleSpacePeriod
        && start.swipeTyping && start.smartPunctuation)
    #expect(!start.keyVibration)
    try withFolder { folder in
      let store = TypingSettingsStore(rootURL: folder)
      #expect(store.read() == TypingSettings())
      try Data("{ not json".utf8)
        .write(to: folder.appendingPathComponent("typing-settings.json"))
      #expect(store.read() == TypingSettings())
    }
  }

  @Test("a choice the file does not name is as it starts, and one it names is kept")
  func missingChoiceReadsAsItStarts() throws {
    try withFolder { folder in
      try Data(#"{"autocorrect":false}"#.utf8)
        .write(to: folder.appendingPathComponent("typing-settings.json"))
      var expected = TypingSettings()
      expected.autocorrect = false
      let decoded = TypingSettingsStore(rootURL: folder).read()
      #expect(decoded == expected)
      #expect(decoded.swipeTyping && decoded.smartPunctuation)

      try Data(#"{"keyVibration":true,"swipeTyping":false,"smartPunctuation":false}"#.utf8)
        .write(to: folder.appendingPathComponent("typing-settings.json"))
      let updated = TypingSettingsStore(rootURL: folder).read()
      #expect(updated.keyVibration)
      #expect(!updated.swipeTyping)
      #expect(!updated.smartPunctuation)
    }
  }

  @Test("what is written is read back")
  func writtenChoicesAreReadBack() throws {
    try withFolder { folder in
      var chosen = TypingSettings()
      chosen.automaticCapitals = false
      chosen.doubleSpacePeriod = false
      chosen.swipeTyping = false
      chosen.smartPunctuation = false
      chosen.keyVibration = true
      try TypingSettingsStore(rootURL: folder).write(chosen)
      #expect(TypingSettingsStore(rootURL: folder).read() == chosen)
    }
  }

  @Test("saving one switch leaves the others as they are saved")
  func savingOneSwitchKeepsTheOthers() throws {
    try withFolder { folder in
      let store = TypingSettingsStore(rootURL: folder)
      // Saved after a page had read the settings, which the page does not know.
      var meanwhile = TypingSettings()
      meanwhile.autocorrect = false
      meanwhile.smartPunctuation = false
      try store.write(meanwhile)

      let saved = try store.save(false, to: \.swipeTyping)

      var expected = meanwhile
      expected.swipeTyping = false
      #expect(saved == expected)
      #expect(store.read() == expected)
    }
  }
}
