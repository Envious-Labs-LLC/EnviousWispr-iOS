import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("SnippetTransfer")
struct SnippetTransferTests {
  @Test(
    "JSON export writes version 1 Mac-compatible schema and falls back empty keyword to backslash")
  func jsonExportSchemaAndRoundTrip() throws {
    let fixedDate = Date(timeIntervalSinceReferenceDate: 810_000_000)
    let id1 = try #require(UUID(uuidString: "9F1C7A20-4E6B-4C31-9E2A-1D5B8F0A3C71"))
    let id2 = try #require(UUID(uuidString: "72B4E8C0-1F5A-4D39-96C7-4A0E2D8B7F15"))
    let snippets = [
      Snippet(id: id1, trigger: "my email", expansion: "alex@example.com", createdAt: fixedDate),
      Snippet(id: id2, trigger: "my signature", expansion: "Best,\nAlex", createdAt: fixedDate),
    ]

    let data = try SnippetTransfer.exportJSON(snippets: snippets, keyword: "macro")
    let rawJSON = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(rawJSON["version"] as? Int == 1)
    #expect(rawJSON["keyword"] as? String == "macro")
    let rawSnippets = try #require(rawJSON["snippets"] as? [[String: Any]])
    #expect(rawSnippets.count == 2)
    #expect(rawSnippets[0]["id"] as? String == id1.uuidString)
    #expect(rawSnippets[0]["trigger"] as? String == "my email")
    #expect(rawSnippets[0]["expansion"] as? String == "alex@example.com")
    let createdAt = try #require(rawSnippets[0]["createdAt"] as? Double)
    #expect(abs(createdAt - 810_000_000) < 0.001)

    let emptyKeywordData = try SnippetTransfer.exportJSON(snippets: snippets, keyword: "   ")
    let emptyKeywordJSON = try #require(
      try JSONSerialization.jsonObject(with: emptyKeywordData) as? [String: Any]
    )
    #expect(emptyKeywordJSON["keyword"] as? String == "backslash")

    let parsed = try SnippetTransfer.parse(data: data)
    #expect(parsed.skippedCount == 0)
    #expect(
      parsed.entries == [
        SnippetTransferEntry(trigger: "my email", expansion: "alex@example.com"),
        SnippetTransferEntry(trigger: "my signature", expansion: "Best,\nAlex"),
      ]
    )
  }

  @Test("Header-first JSON version check rejects version 2 even with altered snippet fields")
  func headerFirstVersionAndShapeChecks() throws {
    let futureSchema = Data(
      """
      {
        "version": 2,
        "keyword": "macro",
        "snippets": [
          { "futureFieldOnly": 123, "nested": { "a": true } }
        ]
      }
      """.utf8
    )
    #expect(throws: SnippetTransferError.unsupportedVersion(2)) {
      _ = try SnippetTransfer.parse(data: futureSchema)
    }

    let zeroVersion = Data(#"{"version": 0, "keyword": "backslash", "snippets": []}"#.utf8)
    #expect(throws: SnippetTransferError.malformed) {
      _ = try SnippetTransfer.parse(data: zeroVersion)
    }

    let wordsExport = Data(#"{"version": 1, "words": [{"canonical": "Siobhan"}]}"#.utf8)
    #expect(throws: SnippetTransferError.notAnEnviousWisprSnippetsFile) {
      _ = try SnippetTransfer.parse(data: wordsExport)
    }

    let jsonArray = Data(#"[{"trigger": "a", "expansion": "b"}]"#.utf8)
    #expect(throws: SnippetTransferError.notAnEnviousWisprSnippetsFile) {
      _ = try SnippetTransfer.parse(data: jsonArray)
    }

    let damagedOurs = Data(#"{"version": "one", "snippets": []}"#.utf8)
    #expect(throws: SnippetTransferError.malformed) {
      _ = try SnippetTransfer.parse(data: damagedOurs)
    }
  }

  @Test("CSV parsing supports optional headers, multi-line quotes, escaped quotes, and CRLF")
  func csvParsingWithQuotesAndHeaders() throws {
    let csv = [
      "trigger,expansion",
      "\"my signature\",\"Thanks,\r\n\"\"Alex\"\" Rivera\"",
      "my email,alex@example.com",
      "",
      "missing column only",
      "empty expansion,   ",
    ].joined(separator: "\r\n")

    let parsed = try SnippetTransfer.parse(text: csv)
    #expect(parsed.skippedCount == 2)
    #expect(
      parsed.entries == [
        SnippetTransferEntry(trigger: "my signature", expansion: "Thanks,\r\n\"Alex\" Rivera"),
        SnippetTransferEntry(trigger: "my email", expansion: "alex@example.com"),
      ]
    )

    let malformed = "\"unclosed,\"hello"
    #expect(throws: SnippetTransferError.malformedCSV(line: 1)) {
      _ = try SnippetTransfer.parse(text: malformed)
    }

    let trailingChars = "\"ok\"extra,value"
    #expect(throws: SnippetTransferError.malformedCSV(line: 1)) {
      _ = try SnippetTransfer.parse(text: trailingChars)
    }
  }

  @Test(
    "Plain line parsing supports arrow and tab separators, keeps commas, and ignores brace non-JSON"
  )
  func plainLineParsing() throws {
    let text = """
      trigger => expansion
      my signature => Best, Alex
      my address\t123 Main St, Suite 4
      {date} => Today's date
      bad line without separator
      """

    let parsed = try SnippetTransfer.parse(text: text)
    #expect(parsed.skippedCount == 1)
    #expect(
      parsed.entries == [
        SnippetTransferEntry(trigger: "my signature", expansion: "Best, Alex"),
        SnippetTransferEntry(trigger: "my address", expansion: "123 Main St, Suite 4"),
        SnippetTransferEntry(trigger: "{date}", expansion: "Today's date"),
      ]
    )
  }

  @Test("Size and snippet count caps reject oversized imports")
  func oversizedCaps() {
    let tooManyText = (0..<(SnippetTransferLimits.maxCount + 1))
      .map { "trigger \($0) => expansion \($0)" }
      .joined(separator: "\n")
    #expect(throws: SnippetTransferError.tooLarge) {
      _ = try SnippetTransfer.parse(text: tooManyText)
    }

    let tooBigBytes = Data(repeating: 0x20, count: SnippetTransferLimits.maxBytes + 1)
    #expect(throws: SnippetTransferError.tooLarge) {
      _ = try SnippetTransfer.parse(data: tooBigBytes)
    }
  }

  @Test("Batch deduplication and preview use Snippet.collisionKey and Snippet.collidesWith")
  func deduplicationAndPreview() throws {
    let existing = [
      Snippet(trigger: "my email", expansion: "old@example.com")
    ]
    let input = """
      "My Email." => first@example.com
      my email => duplicate-in-batch@example.com
      work note => Hello world
      """

    let parsed = try SnippetTransfer.parse(text: input)
    #expect(parsed.skippedCount == 1)
    #expect(parsed.entries.count == 2)

    let preview = SnippetTransfer.preview(parsed, against: existing)
    #expect(preview.newCount == 1)
    #expect(preview.duplicateCount == 1)
    #expect(preview.skippedCount == 1)
  }

  @Test(
    "SnippetStore.importSnippets ignores imported keyword and enforces duplicate policies atomically"
  )
  func storeImportIgnoresKeywordAndAppliesPolicies() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock(Date(timeIntervalSinceReferenceDate: 810_000_000))
      let store = SnippetStore(rootURL: rootURL, now: { clock.now })

      let starters = try store.loadOrSeedStarters()
      let emailStarter = try #require(starters.snippets.first { $0.trigger == "my email" })
      _ = try store.setKeyword("custom")

      let importedJSON = Data(
        """
        {
          "version": 1,
          "keyword": "other",
          "snippets": [
            {
              "id": "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
              "trigger": "My Email!",
              "expansion": "alex@example.com",
              "createdAt": 100
            },
            {
              "id": "11111111-2222-3333-4444-555555555555",
              "trigger": "work link",
              "expansion": "https://example.com",
              "createdAt": 100
            }
          ]
        }
        """.utf8
      )
      let parsed = try SnippetTransfer.parse(data: importedJSON)

      // 1. skipExisting leaves starter untouched and never changes keyword.
      clock.advance(by: 30)
      let skippedResult = try store.importSnippets(parsed.entries, policy: .skipExisting)
      #expect(skippedResult == SnippetImportResult(added: 1, updated: 0, skipped: 1))

      let afterSkip = try store.readVocabulary()
      #expect(afterSkip.keyword == "custom")
      #expect(afterSkip.snippets.count == 3)
      let stillStarter = try #require(afterSkip.snippets.first { $0.id == emailStarter.id })
      #expect(stillStarter.expansion == "john.doe@example.com")
      #expect(SnippetStarters.isUneditedExample(stillStarter))

      let addedLink = try #require(afterSkip.snippets.first { $0.trigger == "work link" })
      #expect(addedLink.id.uuidString != "11111111-2222-3333-4444-555555555555")

      // 2. replaceExisting updates expansion while preserving id and createdAt, keeping keyword.
      clock.advance(by: 30)
      let replacedResult = try store.importSnippets(parsed.entries, policy: .replaceExisting)
      #expect(replacedResult == SnippetImportResult(added: 0, updated: 2, skipped: 0))

      let afterReplace = try store.readVocabulary()
      #expect(afterReplace.keyword == "custom")
      let updatedStarter = try #require(afterReplace.snippets.first { $0.id == emailStarter.id })
      #expect(updatedStarter.expansion == "alex@example.com")
      #expect(updatedStarter.createdAt == emailStarter.createdAt)
      #expect(!SnippetStarters.isUneditedExample(updatedStarter))
    }
  }

  @Test("SnippetStore.importSnippets respects companion lock timeout and protected files")
  func storeImportRespectsLockAndCorruptProtection() throws {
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

      #expect(throws: SnippetStoreError.busy) {
        _ = try store.importSnippets([SnippetTransferEntry(trigger: "a", expansion: "b")])
      }
      _ = flock(fd, LOCK_UN)

      let futureBytes = Data(#"{"version": 2, "payload": "future"}"#.utf8)
      try futureBytes.write(to: store.fileURL)
      #expect(throws: SnippetStoreError.unsupportedVersion(2)) {
        _ = try store.importSnippets([SnippetTransferEntry(trigger: "a", expansion: "b")])
      }
      #expect(try Data(contentsOf: store.fileURL) == futureBytes)
    }
  }
}
