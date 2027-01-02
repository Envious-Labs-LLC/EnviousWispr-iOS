import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("MicrophonePreferenceStore")
struct MicrophonePreferenceTests {
  private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
    let suiteName = "MicrophonePreferenceTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
    try body(defaults)
  }

  @Test("defaults to automatic when nothing has been saved")
  func defaultsToAutomaticWhenUnset() throws {
    try withDefaults { defaults in
      let store = MicrophonePreferenceStore(defaults: defaults)
      let initial = try store.read()
      #expect(initial == .automatic)
      #expect(store.readOrAutomatic() == .automatic)
    }
  }

  @Test("round-trips pinned microphone across port kinds and resets to automatic")
  func roundTripsPinnedAndAutomatic() throws {
    try withDefaults { defaults in
      let store = MicrophonePreferenceStore(defaults: defaults)
      for kind in AudioInputPortKind.allCases {
        let pref = AudioInputPreference.pinned(
          uid: "uid-\(kind.rawValue)",
          displayName: "Mic \(kind.rawValue)",
          portKind: kind
        )
        try store.write(pref)
        let loaded = try store.read()
        #expect(loaded == pref)
        #expect(pref.pinnedUID == "uid-\(kind.rawValue)")
        #expect(pref.displayName == "Mic \(kind.rawValue)")
        #expect(pref.portKind == kind)
        #expect(!pref.isAutomatic)
      }

      try store.write(.automatic)
      let automatic = try store.read()
      #expect(automatic == .automatic)
      #expect(automatic.isAutomatic)
      #expect(automatic.pinnedUID == nil)
      #expect(automatic.portKind == nil)
      #expect(automatic.displayName == "Automatic")
    }
  }

  @Test("propagates errors when App Group suite is unavailable")
  func unavailableAppGroupPropagatesErrors() {
    let store = MicrophonePreferenceStore(appGroup: "   ")
    #expect(throws: MicrophonePreferenceError.appGroupUnavailable("")) {
      _ = try store.read()
    }
    #expect(throws: MicrophonePreferenceError.appGroupUnavailable("")) {
      try store.write(.automatic)
    }
    #expect(store.readOrAutomatic() == .automatic)
  }

  @Test("rejects empty pinned UID and damaged stored data")
  func rejectsEmptyUIDAndDamagedStoredData() throws {
    try withDefaults { defaults in
      let store = MicrophonePreferenceStore(defaults: defaults)
      #expect(throws: MicrophonePreferenceError.invalidPinnedInput) {
        try store.write(.pinned(uid: "  ", displayName: "Broken", portKind: .other))
      }

      defaults.set(Data("{ not json".utf8), forKey: MicrophonePreferenceStore.defaultKey)
      #expect(throws: MicrophonePreferenceError.invalidStoredData) {
        _ = try store.read()
      }
      #expect(store.readOrAutomatic() == .automatic)

      defaults.set("wrong-type", forKey: MicrophonePreferenceStore.defaultKey)
      #expect(throws: MicrophonePreferenceError.invalidStoredData) {
        _ = try store.read()
      }
    }
  }
}
