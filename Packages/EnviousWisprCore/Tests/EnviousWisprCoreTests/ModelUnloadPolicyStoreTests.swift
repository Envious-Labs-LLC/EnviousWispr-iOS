import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("ModelUnloadPolicyStore")
struct ModelUnloadPolicyStoreTests {
  private func withFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
  }

  @Test("policy defaults to one minute when missing or damaged")
  func missingOrDamagedFileReadsAsOneMinute() throws {
    let initial = ModelUnloadPolicySettings()
    #expect(initial.policy == .oneMinute)
    try withFolder { folder in
      let store = ModelUnloadPolicyStore(rootURL: folder)
      #expect(store.read() == ModelUnloadPolicySettings(policy: .oneMinute))
      try Data("{ not json".utf8)
        .write(to: folder.appendingPathComponent("model-unload-policy.json"))
      #expect(store.read() == ModelUnloadPolicySettings(policy: .oneMinute))
    }
  }

  @Test("unknown, missing, or invalid policy values default to one minute")
  func unknownOrMissingPolicyDefaultsToOneMinute() throws {
    try withFolder { folder in
      let file = folder.appendingPathComponent("model-unload-policy.json")
      let store = ModelUnloadPolicyStore(rootURL: folder)

      try Data(#"{}"#.utf8).write(to: file)
      #expect(store.read().policy == .oneMinute)

      try Data(#"{"policy":"forever"}"#.utf8).write(to: file)
      #expect(store.read().policy == .oneMinute)

      try Data(#"{"policy":42}"#.utf8).write(to: file)
      #expect(store.read().policy == .oneMinute)
    }
  }

  @Test("each written policy is read back")
  func writtenPoliciesRoundTrip() throws {
    try withFolder { folder in
      let store = ModelUnloadPolicyStore(rootURL: folder)
      for policy in ModelUnloadPolicy.allCases {
        try store.write(ModelUnloadPolicySettings(policy: policy))
        #expect(store.read() == ModelUnloadPolicySettings(policy: policy))
      }
    }
  }

  @Test("idle durations match each policy")
  func idleDurationsMatchEachPolicy() {
    #expect(ModelUnloadPolicy.immediate.idleDuration == .zero)
    #expect(ModelUnloadPolicy.oneMinute.idleDuration == .seconds(60))
    #expect(ModelUnloadPolicy.fiveMinutes.idleDuration == .seconds(300))
    #expect(ModelUnloadPolicy.alwaysKeep.idleDuration == nil)
  }

  @Test("store helper preserves nil for alwaysKeep and defaults nil store to one minute")
  func storeIdleDurationHelperPreservesAlwaysKeep() throws {
    #expect(ModelUnloadPolicyStore.idleDuration(from: nil) == .seconds(60))
    try withFolder { folder in
      let store = ModelUnloadPolicyStore(rootURL: folder)
      #expect(ModelUnloadPolicyStore.idleDuration(from: store) == .seconds(60))

      for policy in ModelUnloadPolicy.allCases {
        try store.write(ModelUnloadPolicySettings(policy: policy))
        #expect(ModelUnloadPolicyStore.idleDuration(from: store) == policy.idleDuration)
      }
      try store.write(ModelUnloadPolicySettings(policy: .alwaysKeep))
      #expect(ModelUnloadPolicyStore.idleDuration(from: store) == nil)
    }
  }
}
