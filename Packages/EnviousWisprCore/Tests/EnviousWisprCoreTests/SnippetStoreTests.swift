import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("SnippetStore")
struct SnippetStoreTests {
  private func expectStoreError(
    _ expected: SnippetStoreError,
    sourceLocation: SourceLocation = #_sourceLocation,
    operation: () throws -> Void
  ) {
    do {
      try operation()
      Issue.record(
        "Expected SnippetStoreError.\(expected), but operation succeeded",
        sourceLocation: sourceLocation
      )
    } catch let actual as SnippetStoreError {
      #expect(actual == expected, sourceLocation: sourceLocation)
    } catch {
      Issue.record(
        "Expected SnippetStoreError.\(expected), got \(error)",
        sourceLocation: sourceLocation
      )
    }
  }

  private func expectValidationError(
    _ expected: SnippetValidationError,
    sourceLocation: SourceLocation = #_sourceLocation,
    operation: () throws -> Void
  ) {
    do {
      try operation()
      Issue.record(
        "Expected SnippetValidationError.\(expected), but operation succeeded",
        sourceLocation: sourceLocation
      )
    } catch let actual as SnippetValidationError {
      #expect(actual == expected, sourceLocation: sourceLocation)
    } catch {
      Issue.record(
        "Expected SnippetValidationError.\(expected), got \(error)",
        sourceLocation: sourceLocation
      )
    }
  }

  @Test("Lock-free reads create nothing on disk when missing and succeed while lock is held")
  func lockFreeReadsSafe() throws {
    try withTemporaryStoreDirectory { tempRoot in
      let nestedDir = tempRoot.appendingPathComponent("Missing/Snippets", isDirectory: true)
      let store = SnippetStore(rootURL: nestedDir, lockTimeout: 0.05)

      #expect(FileManager.default.fileExists(atPath: nestedDir.path) == false)
      #expect(store.readState() == .missing)
      #expect(try store.readVocabulary() == .empty)
      #expect(FileManager.default.fileExists(atPath: nestedDir.path) == false)
      #expect(SnippetStore(appGroup: "") == nil)

      _ = try store.loadOrSeedStarters()
      let lockURL = store.fileURL.deletingLastPathComponent().appendingPathComponent(
        "\(store.fileURL.lastPathComponent).lock"
      )
      let fd = lockURL.path.withCString { open($0, O_RDWR | O_CREAT | O_CLOEXEC, 0o600) }
      #expect(fd >= 0)
      defer { if fd >= 0 { close(fd) } }
      #expect(flock(fd, LOCK_EX | LOCK_NB) == 0)
      defer { _ = flock(fd, LOCK_UN) }

      let readVocab = try store.readVocabulary()
      #expect(readVocab.snippets.count == 2)
      #expect(readVocab.keyword == SnippetVocabulary.defaultKeyword)
    }
  }

  @Test(
    "loadOrSeedStarters persists version 1 JSON schema matching Mac and Android and never re-seeds")
  func seedsTwoStartersWithVersion1SchemaAndNeverReseeds() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock(Date(timeIntervalSinceReferenceDate: 810_000_000))
      let store = SnippetStore(rootURL: rootURL, now: { clock.now })

      let seeded = try store.loadOrSeedStarters()
      #expect(seeded.keyword == "backslash")
      #expect(seeded.snippets.count == 2)
      #expect(seeded.snippets.allSatisfy(SnippetStarters.isUneditedExample))

      // Verify raw JSON schema on disk matches Mac/Android v1 schema strictly.
      let data = try Data(contentsOf: store.fileURL)
      let rawJSON = try #require(
        try JSONSerialization.jsonObject(with: data) as? [String: Any]
      )
      #expect(rawJSON["version"] as? Int == 1)
      #expect(rawJSON["keyword"] as? String == "backslash")
      let rawSnippets = try #require(rawJSON["snippets"] as? [[String: Any]])
      #expect(rawSnippets.count == 2)
      for item in rawSnippets {
        #expect(item["id"] as? String != nil)
        #expect(item["trigger"] as? String != nil)
        #expect(item["expansion"] as? String != nil)
        let createdAt = try #require(item["createdAt"] as? Double)
        #expect(abs(createdAt - 810_000_000) < 0.001)
      }

      // Deleting all snippets must survive subsequent loadOrSeedStarters calls.
      for snippet in seeded.snippets {
        #expect(try store.remove(id: snippet.id))
      }
      let afterDelete = try store.loadOrSeedStarters()
      #expect(afterDelete.snippets.isEmpty)
    }
  }

  @Test("CRUD mutations, duplicate refusal, keyword validation, and whitespace preservation")
  func mutationsAndValidation() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = SnippetStore(rootURL: rootURL, now: { clock.now })

      let first = try store.add(trigger: "  My Project  ", expansion: "  Keep\nSpacing  ")
      #expect(first.trigger == "My Project")
      #expect(first.expansion == "  Keep\nSpacing  ")

      expectValidationError(.duplicateTrigger(existing: "My Project")) {
        _ = try store.add(trigger: "my \"project\".", expansion: "dup")
      }
      expectValidationError(.triggerEmpty) {
        _ = try store.add(trigger: " ... ", expansion: "valid")
      }
      expectValidationError(.expansionEmpty) {
        _ = try store.add(trigger: "valid trigger", expansion: "  \n\t ")
      }

      clock.advance(by: 10)
      let updated = try store.update(
        id: first.id, trigger: "Work Email", expansion: "me@example.com")
      #expect(updated.createdAt == first.createdAt)
      #expect(updated.trigger == "Work Email")

      let missingID = UUID()
      expectStoreError(.snippetNotFound(missingID)) {
        _ = try store.update(id: missingID, trigger: "Missing", expansion: "text")
      }

      expectValidationError(.keywordNotOneWord) {
        _ = try store.setKeyword("hey wispr")
      }
      expectValidationError(.keywordNotOneWord) {
        _ = try store.setKeyword("  \"hey wispr\"  ")
      }

      let customKeyword = try store.setKeyword(" \"Trigger.\" ")
      #expect(customKeyword.keyword == "trigger")
      let resetKeyword = try store.setKeyword("   ")
      #expect(resetKeyword.keyword == "backslash")

      #expect(try store.remove(id: first.id))
      #expect(try store.remove(id: first.id) == false)
    }
  }

  @Test("Unreadable corrupt file and newer schema version are never overwritten")
  func unreadableAndUnsupportedFilesAreProtected() throws {
    try withTemporaryStoreDirectory { rootURL in
      let store = SnippetStore(rootURL: rootURL)
      let corruptBytes = Data("{ not valid json".utf8)
      try corruptBytes.write(to: store.fileURL)

      #expect(store.readState() == .unreadable)
      expectStoreError(.unreadable) { _ = try store.readVocabulary() }
      expectStoreError(.unreadable) { _ = try store.loadOrSeedStarters() }
      expectStoreError(.unreadable) { _ = try store.add(trigger: "a", expansion: "b") }
      expectStoreError(.unreadable) {
        _ = try store.update(id: UUID(), trigger: "a", expansion: "b")
      }
      expectStoreError(.unreadable) { _ = try store.upsert(Snippet(trigger: "a", expansion: "b")) }
      expectStoreError(.unreadable) { _ = try store.remove(id: UUID()) }
      expectStoreError(.unreadable) { _ = try store.setKeyword("macro") }
      #expect(try Data(contentsOf: store.fileURL) == corruptBytes)

      // Explicit quarantine moves the corrupt file aside and prevents starter re-seeding.
      let archived = try #require(try store.quarantineCorruptedFile())
      #expect(FileManager.default.fileExists(atPath: archived.path))
      #expect(try Data(contentsOf: archived) == corruptBytes)
      #expect(try store.loadOrSeedStarters().snippets.isEmpty)

      // Future version 2 with altered payload schema stays protected from overwrite AND quarantine.
      let futureBytes = Data(#"{"version": 2, "payload": "newer-schema"}"#.utf8)
      try futureBytes.write(to: store.fileURL)
      #expect(store.readState() == .unsupportedVersion(2))
      expectStoreError(.unsupportedVersion(2)) { _ = try store.readVocabulary() }
      expectStoreError(.unsupportedVersion(2)) { _ = try store.loadOrSeedStarters() }
      expectStoreError(.unsupportedVersion(2)) { _ = try store.add(trigger: "x", expansion: "y") }
      expectStoreError(.unsupportedVersion(2)) { _ = try store.setKeyword("macro") }
      #expect(try store.quarantineCorruptedFile() == nil)
      #expect(try Data(contentsOf: store.fileURL) == futureBytes)
    }
  }

  @Test("Locked mutations throw busy when companion .lock is held beyond timeout")
  func lockTimeoutReportsBusy() throws {
    try withTemporaryStoreDirectory { rootURL in
      let store = SnippetStore(rootURL: rootURL, lockTimeout: 0.03)
      _ = try store.loadOrSeedStarters()

      let lockURL = store.fileURL.deletingLastPathComponent().appendingPathComponent(
        "\(store.fileURL.lastPathComponent).lock"
      )
      let fd = lockURL.path.withCString { open($0, O_RDWR | O_CREAT | O_CLOEXEC, 0o600) }
      #expect(fd >= 0)
      defer { if fd >= 0 { close(fd) } }
      #expect(flock(fd, LOCK_EX | LOCK_NB) == 0)
      defer { _ = flock(fd, LOCK_UN) }

      expectStoreError(.busy) {
        _ = try store.add(trigger: "blocked", expansion: "now")
      }
    }
  }
}
