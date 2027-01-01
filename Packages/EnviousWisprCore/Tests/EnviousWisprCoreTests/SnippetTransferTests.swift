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

    let reshapedFutureSchema = Data(#"{"version": 2, "entries": [{"bad": 1}]}"#.utf8)
    #expect(throws: SnippetTransferError.unsupportedVersion(2)) {
      _ = try SnippetTransfer.parse(data: reshapedFutureSchema)
    }

    let wordsFutureExport = Data(#"{"version": 2, "words": [{"canonical": "Siobhan"}]}"#.utf8)
    #expect(throws: SnippetTransferError.notAnEnviousWisprSnippetsFile) {
      _ = try SnippetTransfer.parse(data: wordsFutureExport)
    }

    let truncatedAutoJSON = Data(
      #"{"version":1,"snippets":[{"trigger":"a","expansion":"x => y""#.utf8
    )
    #expect(throws: SnippetTransferError.malformed) {
      _ = try SnippetTransfer.parse(data: truncatedAutoJSON)
    }

    let numericArrayJSON = Data("[1, 2, 3]".utf8)
    #expect(throws: SnippetTransferError.notAnEnviousWisprSnippetsFile) {
      _ = try SnippetTransfer.parse(data: numericArrayJSON)
    }

    let bracketLedPlainData = Data("[2027] report => The report is ready.".utf8)
    let bracketParsed = try SnippetTransfer.parse(data: bracketLedPlainData, format: .auto)
    #expect(
      bracketParsed.entries == [
        SnippetTransferEntry(trigger: "[2027] report", expansion: "The report is ready.")
      ]
    )
    let bracketTextParsed = try SnippetTransfer.parse(
      text: "[2027] report => The report is ready.",
      format: .auto
    )
    #expect(bracketTextParsed == bracketParsed)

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

    let tooBigPlain = Data(repeating: 0x20, count: SnippetTransferLimits.maxBytes + 1)
    #expect(throws: SnippetTransferError.tooLarge) {
      _ = try SnippetTransfer.parse(data: tooBigPlain, format: .plainText)
    }

    let tooBigCSV = String(repeating: "a,b\n", count: (SnippetTransferLimits.maxBytes / 4) + 1)
    #expect(throws: SnippetTransferError.tooLarge) {
      _ = try SnippetTransfer.parse(text: tooBigCSV, format: .csv)
    }

    let tooBigJSON = Data(repeating: 0x20, count: SnippetTransferLimits.maxJSONBytes + 1)
    #expect(throws: SnippetTransferError.tooLarge) {
      _ = try SnippetTransfer.parse(data: tooBigJSON, format: .json)
    }
  }

  @Test("Leading UTF-8 BOM is stripped in parse(text:) for JSON, CSV headers, and plain lines")
  func stripsLeadingBOMFromText() throws {
    let bomJSON =
      "\u{FEFF}"
      + #"{"version":1,"keyword":"macro","snippets":[{"id":"9F1C7A20-4E6B-4C31-9E2A-1D5B8F0A3C71","trigger":"bom json","expansion":"works","createdAt":100}]}"#
    let jsonParsed = try SnippetTransfer.parse(text: bomJSON)
    #expect(jsonParsed.entries == [SnippetTransferEntry(trigger: "bom json", expansion: "works")])

    let bomCSV = "\u{FEFF}trigger,expansion\nbom csv,hello"
    let csvParsed = try SnippetTransfer.parse(text: bomCSV)
    #expect(csvParsed.entries == [SnippetTransferEntry(trigger: "bom csv", expansion: "hello")])

    let bomPlain = "\u{FEFF}bom plain => there"
    let plainParsed = try SnippetTransfer.parse(text: bomPlain)
    #expect(
      plainParsed.entries == [SnippetTransferEntry(trigger: "bom plain", expansion: "there")]
    )
  }

  @Test("Explicit CSV format hint keeps => inside expansion instead of splitting as plain text")
  func csvFormatHintPreservesArrowInCell() throws {
    let csvText = "code example,input => output\nnext item,value"
    let parsed = try SnippetTransfer.parse(text: csvText, format: .csv)
    #expect(parsed.skippedCount == 0)
    #expect(
      parsed.entries == [
        SnippetTransferEntry(trigger: "code example", expansion: "input => output"),
        SnippetTransferEntry(trigger: "next item", expansion: "value"),
      ]
    )

    let dataParsed = try SnippetTransfer.parse(data: Data(csvText.utf8), format: .csv)
    #expect(dataParsed == parsed)
  }

  @Test("Cohesive 5,000-snippet and 8 MiB caps align store, export, and restore")
  func cohesiveStoreAndBackupCaps() throws {
    try withTemporaryStoreDirectory { rootURL in
      let store = SnippetStore(rootURL: rootURL)
      let maxBatch = (0..<SnippetStore.maxSnippets).map { index in
        SnippetTransferEntry(trigger: "snippet \(index)", expansion: "Expansion \(index)")
      }
      let result = try store.importSnippets(maxBatch, policy: .skipExisting)
      #expect(
        result == SnippetImportResult(added: SnippetStore.maxSnippets, updated: 0, skipped: 0))

      let vocab = try store.readVocabulary()
      let exported = try SnippetTransfer.exportJSON(snippets: vocab.snippets, keyword: "macro")
      #expect(exported.count <= SnippetTransferLimits.maxJSONBytes)

      let parsed = try SnippetTransfer.parse(data: exported)
      #expect(parsed.entries.count == SnippetStore.maxSnippets)

      // Adding one more snippet exceeds the 5,000-snippet library limit cleanly without mutating disk.
      #expect(throws: SnippetStoreError.libraryLimitReached) {
        _ = try store.add(trigger: "overflow", expansion: "one too many")
      }
      #expect(throws: SnippetStoreError.libraryLimitReached) {
        _ = try store.importSnippets(
          [SnippetTransferEntry(trigger: "overflow", expansion: "one too many")],
          policy: .skipExisting
        )
      }
      #expect(try store.readVocabulary().snippets.count == SnippetStore.maxSnippets)
    }

    // Byte cap also protects store and keyboard extension against single huge-expansion backups.
    try withTemporaryStoreDirectory { rootURL in
      let store = SnippetStore(rootURL: rootURL)
      let hugeExpansion = String(repeating: "x", count: 1_800_000)
      for idx in 0..<4 {
        _ = try store.add(trigger: "big \(idx)", expansion: hugeExpansion)
      }
      #expect(throws: SnippetStoreError.libraryLimitReached) {
        _ = try store.add(trigger: "big 4", expansion: hugeExpansion)
      }
    }

    // Legacy oversized files (> 8 MiB) remain readable, exportable, and trimmable in the app,
    // while the Keyboard Extension vocabulary reader fails closed without loading them.
    try withTemporaryStoreDirectory { rootURL in
      let store = SnippetStore(rootURL: rootURL)
      let hugeExpansion = String(repeating: "y", count: 1_800_000)
      let legacySnippets = (0..<5).map { idx in
        Snippet(trigger: "legacy \(idx)", expansion: hugeExpansion)
      }
      let legacyData = try SnippetTransfer.exportJSON(snippets: legacySnippets, keyword: "macro")
      #expect(legacyData.count > SnippetStore.maxFileBytes)
      try legacyData.write(to: store.fileURL)

      let appVocab = try store.readVocabulary()
      #expect(appVocab.snippets.count == 5)
      #expect(SnippetStore.vocabulary(using: store) == .empty)
      #expect(store.readState(maxBytes: SnippetStore.maxFileBytes) == .unreadable)

      // Deleting in the app shrinks the legacy library cleanly back under the cap.
      #expect(try store.remove(id: legacySnippets[0].id))
      #expect(try store.readVocabulary().snippets.count == 4)
      #expect(SnippetStore.vocabulary(using: store).snippets.count == 4)
    }
  }

  @Test("UTF-16 BOM CJK input and pre-dedup duplicate lines honor entry-count limits cleanly")
  func utf16ByteCapAndPreDedupLines() throws {
    // ~1.4 MiB UTF-16 LE of 3-byte UTF-8 CJK characters (~2.1 MiB UTF-8): accepted under 2 MiB data cap.
    let cjkValue = String(repeating: "あ", count: 350)
    let lines = (0..<1_900).map { "t\($0),\(cjkValue)" }.joined(separator: "\n")
    var utf16Data = Data([0xFF, 0xFE])
    let bodyUTF16 = try #require(lines.data(using: .utf16LittleEndian))
    utf16Data.append(bodyUTF16)
    #expect(utf16Data.count < SnippetTransferLimits.maxBytes)
    let parsedUTF16 = try SnippetTransfer.parse(data: utf16Data, format: .csv)
    #expect(parsedUTF16.entries.count == 1_900)

    // 4,500 lines that deduplicate to 1,500 unique snippets succeed under the 2,000-entry batch cap.
    let duplicateHeavy = (0..<4_500)
      .map { "item \($0 % 1_500) => value \($0)" }
      .joined(separator: "\n")
    let parsedDedup = try SnippetTransfer.parse(text: duplicateHeavy, format: .plainText)
    #expect(parsedDedup.entries.count == 1_500)
    #expect(parsedDedup.skippedCount == 3_000)
  }

  @Test("O(N + M) preview and import complete well under 1s for 2,000 x 2,000 snippets")
  func largePreviewAndImportPerformance() throws {
    try withTemporaryStoreDirectory { rootURL in
      let store = SnippetStore(rootURL: rootURL)
      let existingEntries = (0..<2_000).map { index in
        SnippetTransferEntry(trigger: "item \(index)", expansion: "Old \(index)")
      }
      _ = try store.importSnippets(existingEntries, policy: .skipExisting)
      let existing = try store.readVocabulary().snippets

      let incomingEntries = (1_000..<3_000).map { index in
        SnippetTransferEntry(trigger: "item \(index)", expansion: "New \(index)")
      }
      let parsed = SnippetTransferParseResult(entries: incomingEntries, skippedCount: 0)

      let clock = ContinuousClock()
      let previewStart = clock.now
      let preview = SnippetTransfer.preview(parsed, against: existing)
      let previewElapsed = previewStart.duration(to: clock.now)

      #expect(preview.newCount == 1_000)
      #expect(preview.duplicateCount == 1_000)
      #expect(previewElapsed < .seconds(1))

      let importStart = clock.now
      let importResult = try store.importSnippets(incomingEntries, policy: .replaceExisting)
      let importElapsed = importStart.duration(to: clock.now)

      #expect(importResult == SnippetImportResult(added: 1_000, updated: 1_000, skipped: 0))
      #expect(importElapsed < .seconds(1))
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
