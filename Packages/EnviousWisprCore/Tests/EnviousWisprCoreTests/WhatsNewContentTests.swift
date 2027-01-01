import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("WhatsNewContent")
struct WhatsNewContentTests {
  private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
    let suite = "WhatsNewContentTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    try body(defaults)
  }

  @Test("current version has unread entries initially and clears after markSeen")
  func unreadClearsAfterMarkSeen() throws {
    try withDefaults { defaults in
      let store = WhatsNewStore(defaults: defaults)
      #expect(store.lastSeenVersion == nil)
      #expect(store.hasUnread(currentVersion: "0.1.0"))

      store.markSeen(currentVersion: "0.1.0")
      #expect(store.lastSeenVersion == "0.1.0")
      #expect(!store.hasUnread(currentVersion: "0.1.0"))

      store.reset()
      #expect(store.lastSeenVersion == nil)
      #expect(store.hasUnread(currentVersion: "0.1.0"))
    }
  }

  @Test("pure hasUnread evaluates currentVersion and lastSeenVersion combinations")
  func pureHasUnreadHelper() {
    #expect(!WhatsNewStore.hasUnread(currentVersion: "", lastSeenVersion: nil))
    #expect(!WhatsNewStore.hasUnread(currentVersion: "", lastSeenVersion: ""))
    #expect(WhatsNewStore.hasUnread(currentVersion: "0.1.0", lastSeenVersion: nil))
    #expect(WhatsNewStore.hasUnread(currentVersion: "0.1.0", lastSeenVersion: ""))
    #expect(!WhatsNewStore.hasUnread(currentVersion: "0.1.0", lastSeenVersion: "0.1.0"))
    #expect(WhatsNewStore.hasUnread(currentVersion: "0.1.0", lastSeenVersion: "0.0.9"))
    #expect(!WhatsNewStore.hasUnread(currentVersion: "0.1.1", lastSeenVersion: nil))
  }

  @Test("empty or unknown version reports no unread and no fallback entries")
  func emptyOrUnknownVersionIsNotUnread() throws {
    try withDefaults { defaults in
      let store = WhatsNewStore(defaults: defaults)
      #expect(WhatsNewContent.entries(for: "").isEmpty)
      #expect(WhatsNewContent.entries(for: "0.1.1").isEmpty)
      #expect(WhatsNewContent.entries(for: "9.9.9").isEmpty)
      #expect(!store.hasUnread(currentVersion: ""))
      #expect(!store.hasUnread(currentVersion: "0.1.1"))
      #expect(!store.hasUnread(currentVersion: "9.9.9"))

      store.markSeen(currentVersion: "")
      #expect(store.lastSeenVersion == nil)
    }
  }

  @Test("bumped version with matching entries re-arms unread badge")
  func bumpedVersionWithEntriesRearmsUnread() throws {
    try withDefaults { defaults in
      let customEntry = WhatsNewEntry(
        id: "next-release",
        symbol: "sparkles",
        title: "Next release",
        summary: "Plain English highlight.",
        version: "0.2.0"
      )
      let store = WhatsNewStore(defaults: defaults) { version in
        if version == "0.2.0" { return [customEntry] }
        return WhatsNewContent.entries(for: version)
      }

      store.markSeen(currentVersion: "0.1.0")
      #expect(!store.hasUnread(currentVersion: "0.1.0"))
      #expect(store.hasUnread(currentVersion: "0.2.0"))

      store.markSeen(currentVersion: "0.2.0")
      #expect(!store.hasUnread(currentVersion: "0.2.0"))
    }
  }

  @Test("all bundled entries are non-empty, unique, and free of em/en dashes")
  func bundledEntriesAreWellFormed() {
    let currentEntries = WhatsNewContent.entries(for: WhatsNewContent.currentVersion)
    #expect(!currentEntries.isEmpty)
    #expect(Set(WhatsNewContent.entries.map(\.id)).count == WhatsNewContent.entries.count)

    for entry in WhatsNewContent.entries {
      #expect(!entry.id.isEmpty)
      #expect(!entry.symbol.isEmpty)
      #expect(!entry.title.isEmpty)
      #expect(!entry.summary.isEmpty)
      #expect(!entry.version.isEmpty)
      #expect(!entry.title.contains("\u{2013}"))
      #expect(!entry.title.contains("\u{2014}"))
      #expect(!entry.summary.contains("\u{2013}"))
      #expect(!entry.summary.contains("\u{2014}"))
    }
  }
}
