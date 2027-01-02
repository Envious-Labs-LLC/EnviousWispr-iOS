import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("CustomDictionaryStore QuickAdd")
struct CustomDictionaryQuickAddTests {
  private func expectDictionaryError(
    _ expected: CustomDictionaryError,
    sourceLocation: SourceLocation = #_sourceLocation,
    operation: () throws -> Void
  ) {
    do {
      try operation()
      Issue.record(
        "Expected CustomDictionaryError.\(expected), but operation succeeded",
        sourceLocation: sourceLocation
      )
    } catch let actual as CustomDictionaryError {
      #expect(actual == expected, sourceLocation: sourceLocation)
    } catch {
      Issue.record(
        "Expected CustomDictionaryError.\(expected), got \(error)",
        sourceLocation: sourceLocation
      )
    }
  }

  @Test("Empty or whitespace word throws emptyWord without creating files")
  func emptyWordThrows() throws {
    try withTemporaryStoreDirectory { rootURL in
      let nestedDir = rootURL.appendingPathComponent("Dictionary", isDirectory: true)
      let store = CustomDictionaryStore(rootURL: nestedDir)

      expectDictionaryError(.emptyWord) {
        _ = try store.quickAdd(word: "   \n\t  ", heardAs: ["alias"])
      }
      #expect(FileManager.default.fileExists(atPath: nestedDir.path) == false)
    }
  }

  @Test("Adding new word normalizes, deduplicates aliases, and persists cleanly")
  func addsNewWord() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = CustomDictionaryStore(rootURL: rootURL, now: { clock.now })

      let outcome = try store.quickAdd(
        word: "  EnviousWispr  ",
        heardAs: ["  ", "enviouswispr", "Envious Whisper", "envious whisper", "envious wispr"],
        caseSensitive: true
      )

      guard case .added(let record) = outcome else {
        Issue.record("Expected .added, got \(outcome)")
        return
      }
      #expect(record.word == "EnviousWispr")
      #expect(record.aliases == ["Envious Whisper", "envious wispr"])
      #expect(record.caseSensitive == true)
      #expect(record.strictness == nil)
      #expect(record.learned == nil)
      #expect(record.createdAt == clock.now)
      #expect(record.updatedAt == clock.now)
      #expect(try store.readRecords() == [record])
    }
  }

  @Test("Existing word merges new aliases case-insensitively and preserves strictness and learned")
  func mergesAliasesAndPreservesMetadata() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = CustomDictionaryStore(rootURL: rootURL, now: { clock.now })

      let existing = try store.add(
        word: "EnviousWispr",
        aliases: ["Envious Whisper"],
        caseSensitive: false,
        strictness: .strict,
        learned: true
      )

      clock.advance(by: 10)
      let mergedOutcome = try store.quickAdd(
        word: "  enviouswispr ",
        heardAs: ["envious whisper", "ENVIOUSWISPR", "Envious Wisper", "envious wisper", "  "],
        caseSensitive: false
      )

      guard case .mergedAliases(let updated) = mergedOutcome else {
        Issue.record("Expected .mergedAliases, got \(mergedOutcome)")
        return
      }
      #expect(updated.id == existing.id)
      #expect(updated.word == "EnviousWispr")
      #expect(updated.aliases == ["Envious Whisper", "Envious Wisper"])
      #expect(updated.caseSensitive == false)
      #expect(updated.strictness == .strict)
      #expect(updated.learned == true)
      #expect(updated.createdAt == existing.createdAt)
      #expect(updated.updatedAt == clock.now)
      #expect(try store.readRecords() == [updated])

      clock.advance(by: 10)
      let duplicateOutcome = try store.quickAdd(
        word: "EnviousWispr",
        heardAs: ["envious whisper", "ENVIOUS WISPER"],
        caseSensitive: false
      )
      #expect(duplicateOutcome == .alreadyPresent(updated))
      #expect(try store.readRecords() == [updated])
    }
  }

  @Test("Upgrades caseSensitive to true without downgrading an existing true flag")
  func caseSensitiveUpgradeOnly() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = CustomDictionaryStore(rootURL: rootURL, now: { clock.now })

      let initial = try store.add(word: "SwiftUI", aliases: ["swift ui"], caseSensitive: false)

      clock.advance(by: 5)
      let upgradedOutcome = try store.quickAdd(
        word: "swiftui",
        heardAs: ["SWIFT UI"],
        caseSensitive: true
      )
      guard case .mergedAliases(let upgraded) = upgradedOutcome else {
        Issue.record("Expected .mergedAliases when upgrading caseSensitive, got \(upgradedOutcome)")
        return
      }
      #expect(upgraded.id == initial.id)
      #expect(upgraded.caseSensitive == true)
      #expect(upgraded.aliases == ["swift ui"])
      #expect(upgraded.updatedAt == clock.now)

      clock.advance(by: 5)
      let noDowngradeOutcome = try store.quickAdd(
        word: "SwiftUI",
        heardAs: [],
        caseSensitive: false
      )
      #expect(noDowngradeOutcome == .alreadyPresent(upgraded))
    }
  }

  @Test("Honors file lock busy and corruptedFile fail-closed semantics")
  func respectsLockAndCorruption() throws {
    try withTemporaryStoreDirectory { rootURL in
      let fileURL = rootURL.appendingPathComponent("custom-words.json")
      let store = CustomDictionaryStore(fileURL: fileURL, lockTimeout: 0.05)
      _ = try store.add(word: "Seed")

      let lockURL = fileURL.appendingPathExtension("lock")
      let fd = lockURL.path.withCString { path in
        Foundation.open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
      }
      try #require(fd >= 0)
      defer { close(fd) }
      try #require(flock(fd, LOCK_EX) == 0)

      expectDictionaryError(.busy) {
        _ = try store.quickAdd(word: "Blocked")
      }
      #expect(flock(fd, LOCK_UN) == 0)

      let corruptData = Data("{bad json".utf8)
      try corruptData.write(to: fileURL, options: .atomic)
      expectDictionaryError(.corruptedFile) {
        _ = try store.quickAdd(word: "AfterCorruption")
      }
      #expect(try Data(contentsOf: fileURL) == corruptData)
    }
  }

  @Test("Concurrent quickAdd calls serialize cleanly under withFileLock")
  func concurrentQuickAddSerialization() async throws {
    try await withTemporaryStoreDirectoryAsync { rootURL in
      let store = CustomDictionaryStore(rootURL: rootURL, lockTimeout: 5.0)
      let aliasCount = 12

      try await withThrowingTaskGroup(of: QuickAddOutcome.self) { group in
        for index in 0..<aliasCount {
          group.addTask {
            try store.quickAdd(
              word: "Qualtrics",
              heardAs: ["qual trix \(index)", "QUAL TRIX \(index)"]
            )
          }
        }
        var outcomes: [QuickAddOutcome] = []
        for try await outcome in group {
          outcomes.append(outcome)
        }
        #expect(outcomes.count == aliasCount)
      }

      let records = try store.readRecords()
      #expect(records.count == 1)
      let record = try #require(records.first)
      #expect(record.word == "Qualtrics")
      #expect(record.aliases.count == aliasCount)
    }
  }

  @Test(
    "Open editor update preserves concurrent quickAdd aliases while honoring explicit deletions")
  func updatePreservingExternalAliasesSinceSnapshot() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = CustomDictionaryStore(rootURL: rootURL, now: { clock.now })

      let opened = try store.add(
        word: "Qualtrics",
        aliases: ["qual trix", "call tricks"],
        caseSensitive: false,
        strictness: nil,
        learned: true
      )

      // Background quickAdd runs while the editor stays open on `opened`.
      clock.advance(by: 5)
      _ = try store.quickAdd(
        word: "Qualtrics",
        heardAs: ["kwaltrix"],
        caseSensitive: true
      )

      // Case 1: Editor changes strictness without touching aliases; concurrent alias & flags survive.
      clock.advance(by: 5)
      let strictSaved = try store.update(
        id: opened.id,
        word: opened.word,
        aliases: opened.aliases,
        caseSensitive: opened.caseSensitive,
        strictness: .some(.strict),
        preservingExternalAliasesSince: opened.aliases
      )
      #expect(strictSaved.aliases == ["qual trix", "call tricks", "kwaltrix"])
      #expect(strictSaved.strictness == .strict)
      #expect(strictSaved.caseSensitive == true)
      #expect(strictSaved.learned == true)

      // Case 2: Background quickAdd adds another alias while editor deletes "call tricks" and adds "qwal trix".
      clock.advance(by: 5)
      _ = try store.quickAdd(word: "Qualtrics", heardAs: ["kwal trix"])

      clock.advance(by: 5)
      let editedSaved = try store.update(
        id: opened.id,
        word: "Qualtrics",
        aliases: ["qual trix", "qwal trix"],
        caseSensitive: false,
        strictness: .some(.loose),
        preservingExternalAliasesSince: strictSaved.aliases
      )
      #expect(editedSaved.aliases == ["qual trix", "qwal trix", "kwal trix"])
      #expect(editedSaved.strictness == .loose)
      #expect(editedSaved.caseSensitive == true)
      #expect(editedSaved.learned == true)
    }
  }

  @Test("Collapses embedded newlines in heardAs aliases on both add and merge")
  func collapsesEmbeddedNewlinesOnAddAndMerge() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = CustomDictionaryStore(rootURL: rootURL, now: { clock.now })

      let addedOutcome = try store.quickAdd(
        word: "NorthStar",
        heardAs: ["North\nStar", "north\r\n  star", " \n "]
      )
      guard case .added(let added) = addedOutcome else {
        Issue.record("Expected .added, got \(addedOutcome)")
        return
      }
      #expect(added.aliases == ["North Star"])

      clock.advance(by: 5)
      let duplicateOutcome = try store.quickAdd(
        word: "NorthStar",
        heardAs: ["North\r\nStar"]
      )
      #expect(duplicateOutcome == .alreadyPresent(added))

      clock.advance(by: 5)
      let mergedOutcome = try store.quickAdd(
        word: "NorthStar",
        heardAs: ["Polar\r\n  Star", "polar\nstar"]
      )
      guard case .mergedAliases(let merged) = mergedOutcome else {
        Issue.record("Expected .mergedAliases, got \(mergedOutcome)")
        return
      }
      #expect(merged.aliases == ["North Star", "Polar Star"])
    }
  }
}
