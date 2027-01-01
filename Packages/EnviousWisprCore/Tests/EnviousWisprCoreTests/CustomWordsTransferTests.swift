import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("CustomWordsTransfer")
struct CustomWordsTransferTests {
  @Test("JSON export writes Mac-compatible CustomWordsTransferDocument v1 and round-trips")
  func macJSONExportAndRoundTrip() throws {
    let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
    let records = [
      CustomWordRecord(
        id: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!,
        word: "Siobhan",
        aliases: ["shivon", "shavonne"],
        caseSensitive: true,
        strictness: .loose,
        createdAt: fixedDate,
        updatedAt: fixedDate,
        learned: false
      ),
      CustomWordRecord(
        id: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
        word: "Qualtrics",
        aliases: [],
        caseSensitive: false,
        strictness: .strict,
        createdAt: fixedDate,
        updatedAt: fixedDate,
        learned: nil
      ),
      CustomWordRecord(
        id: UUID(uuidString: "99999999-8888-7777-6666-555555555555")!,
        word: "SwiftUI",
        aliases: ["swift ui"],
        caseSensitive: false,
        strictness: nil,
        createdAt: fixedDate,
        updatedAt: fixedDate,
        learned: true
      ),
    ]

    let data = try CustomWordsTransfer.exportJSON(records: records)
    let rawJSON = try #require(
      try JSONSerialization.jsonObject(with: data) as? [String: Any]
    )
    #expect(rawJSON["format"] as? String == "com.enviouswispr.custom-words")
    #expect(rawJSON["version"] as? Int == 1)

    let rawWords = try #require(rawJSON["words"] as? [[String: Any]])
    #expect(rawWords.count == 3)
    let firstWord = try #require(rawWords.first)
    #expect(firstWord["canonical"] as? String == "Siobhan")
    #expect(firstWord["aliases"] as? [String] == ["shivon", "shavonne"])
    #expect(firstWord["category"] as? String == "general")
    #expect(firstWord["priority"] as? Int == 0)
    #expect(firstWord["forceReplace"] as? Bool == false)
    #expect(firstWord["caseSensitive"] as? Bool == true)
    #expect(firstWord["minSimilarityOverride"] as? Double == 0.72)

    let preview = try CustomWordsTransfer.parse(data: data)
    #expect(preview.duplicatesWithExisting == 0)
    #expect(preview.skippedEmptyOrInvalid == 0)
    #expect(
      preview.toAdd == [
        CustomWordsTransferEntry(
          word: "Siobhan",
          aliases: ["shivon", "shavonne"],
          caseSensitive: true,
          strictness: .loose
        ),
        CustomWordsTransferEntry(
          word: "Qualtrics",
          aliases: [],
          caseSensitive: false,
          strictness: .strict
        ),
        CustomWordsTransferEntry(
          word: "SwiftUI",
          aliases: ["swift ui"],
          caseSensitive: false,
          strictness: nil
        ),
      ]
    )
  }

  @Test("Import supports native iOS dictionary JSON v1 and skips existing duplicates")
  func nativeIOSDictionaryJSONAndDuplicates() throws {
    let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
    let existing = [
      CustomWordRecord(
        word: "SwiftUI",
        createdAt: fixedDate,
        updatedAt: fixedDate
      )
    ]

    let nativeJSON = Data(
      """
      {
        "schemaVersion": 1,
        "words": [
          {
            "id": "11111111-1111-1111-1111-111111111111",
            "word": "swiftui",
            "aliases": ["swift ui"],
            "caseSensitive": false,
            "createdAt": 0,
            "updatedAt": 0
          },
          {
            "id": "22222222-2222-2222-2222-222222222222",
            "word": "EnviousWispr",
            "aliases": ["envious whisper"],
            "caseSensitive": true,
            "strictness": "strict",
            "createdAt": 0,
            "updatedAt": 0
          }
        ]
      }
      """.utf8
    )

    let preview = try CustomWordsTransfer.parse(data: nativeJSON, existing: existing)
    #expect(preview.duplicatesWithExisting == 1)
    #expect(preview.skippedEmptyOrInvalid == 0)
    #expect(
      preview.toAdd == [
        CustomWordsTransferEntry(
          word: "EnviousWispr",
          aliases: ["envious whisper"],
          caseSensitive: true,
          strictness: .strict
        )
      ]
    )
  }

  @Test("JSON header version and format validation fails clearly")
  func jsonHeaderValidation() throws {
    let futureVersionJSON = Data(
      """
      {
        "format": "com.enviouswispr.custom-words",
        "version": 2,
        "words": [{ "futureFieldName": "value" }]
      }
      """.utf8
    )
    #expect(throws: CustomWordsTransferError.unsupportedVersion(2)) {
      _ = try CustomWordsTransfer.parse(data: futureVersionJSON)
    }

    let zeroVersionJSON = Data(
      """
      {
        "format": "com.enviouswispr.custom-words",
        "version": 0,
        "words": []
      }
      """.utf8
    )
    #expect(throws: CustomWordsTransferError.malformed) {
      _ = try CustomWordsTransfer.parse(data: zeroVersionJSON)
    }

    let unrelatedJSON = Data(#"{"hello": "world"}"#.utf8)
    #expect(throws: CustomWordsTransferError.notAnEnviousWisprFile) {
      _ = try CustomWordsTransfer.parse(data: unrelatedJSON)
    }

    let otherFormatJSON = Data(
      #"{"format": "com.other.app", "version": 1, "words": []}"#.utf8
    )
    #expect(throws: CustomWordsTransferError.notAnEnviousWisprFile) {
      _ = try CustomWordsTransfer.parse(data: otherFormatJSON)
    }

    let brokenJSON = Data(#"{ "format": "com.enviouswispr.custom-words""#.utf8)
    #expect(throws: CustomWordsTransferError.malformed) {
      _ = try CustomWordsTransfer.parse(data: brokenJSON)
    }
  }

  @Test("CSV parsing supports headers, quotes, semicolon/comma aliases, BOM, and strictness")
  func csvParsing() throws {
    let csv =
      "\u{FEFF}"
        + #"""
        word,aliases,caseSensitive,strictness
        "Siobhan","shivon, ""shavonne""",true,loose
        "Kubernetes","kube; k8s",false,strict
        "   ","ignored",false,standard
        "siobhan","dup",false,standard
        "Visual Studio Code","vs code",false,default
        """#
      .replacingOccurrences(of: "\n", with: "\r\n")

    let preview = try CustomWordsTransfer.parse(text: csv)
    #expect(preview.skippedEmptyOrInvalid == 1)
    #expect(preview.duplicatesWithExisting == 0)
    #expect(
      preview.toAdd == [
        CustomWordsTransferEntry(
          word: "Siobhan",
          aliases: ["shivon", "\"shavonne\""],
          caseSensitive: true,
          strictness: .loose
        ),
        CustomWordsTransferEntry(
          word: "Kubernetes",
          aliases: ["kube", "k8s"],
          caseSensitive: false,
          strictness: .strict
        ),
        CustomWordsTransferEntry(
          word: "Visual Studio Code",
          aliases: ["vs code"],
          caseSensitive: false,
          strictness: nil
        ),
      ]
    )

    let heardAsCSV = """
      word,heard_as
      Priyanka,prianka; preeanka
      """
    let heardAsPreview = try CustomWordsTransfer.parse(text: heardAsCSV)
    #expect(
      heardAsPreview.toAdd == [
        CustomWordsTransferEntry(word: "Priyanka", aliases: ["prianka", "preeanka"])
      ]
    )

    let headerlessCSV = """
      Siobhan,shivon
      Kubernetes,kube
      """
    let hintPreview = try CustomWordsTransfer.parse(text: headerlessCSV, hint: .csv)
    #expect(
      hintPreview.toAdd == [
        CustomWordsTransferEntry(word: "Siobhan", aliases: ["shivon"]),
        CustomWordsTransferEntry(word: "Kubernetes", aliases: ["kube"]),
      ]
    )
  }

  @Test("Plain text export and paste parsing preserve multi-word terms and strip control chars")
  func plainTextExportAndPaste() throws {
    let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
    let records = [
      CustomWordRecord(word: "SwiftUI", createdAt: fixedDate, updatedAt: fixedDate),
      CustomWordRecord(word: "Visual Studio Code", createdAt: fixedDate, updatedAt: fixedDate),
    ]
    #expect(CustomWordsTransfer.exportText(records: records) == "SwiftUI\nVisual Studio Code")

    let pasted = "  Alice\u{0007}, Visual Studio Code\tC++\n\n  swiftui ,  Bob  "
    let preview = try CustomWordsTransfer.parse(text: pasted, existing: records)
    #expect(preview.duplicatesWithExisting == 2)
    #expect(preview.skippedEmptyOrInvalid == 0)
    #expect(
      preview.toAdd == [
        CustomWordsTransferEntry(word: "Alice"),
        CustomWordsTransferEntry(word: "C++"),
        CustomWordsTransferEntry(word: "Bob"),
      ]
    )
  }

  @Test("Import rejects inputs over 2 MB or 5000 rows cleanly")
  func oversizedGuard() throws {
    let overBytes = Data(repeating: 0x41, count: CustomWordsTransfer.maximumBytes + 1)
    #expect(throws: CustomWordsTransferError.tooLarge(limit: CustomWordsTransfer.maximumWords)) {
      _ = try CustomWordsTransfer.parse(data: overBytes)
    }

    let overRows = (0...CustomWordsTransfer.maximumWords).map { "word\($0)" }.joined(
      separator: "\n")
    #expect(throws: CustomWordsTransferError.tooLarge(limit: CustomWordsTransfer.maximumWords)) {
      _ = try CustomWordsTransfer.parse(text: overRows)
    }
  }

  @Test("Mac CSV full export header, unknown columns, escaped aliases, and multi-line cells")
  func macCSVExportCompatibilityAndEscaping() throws {
    let macCSV = #"""
      word,aliases,self_learning,self_learning_word,category,case_sensitive,force_replace,priority,strictness,notes
      "Siobhan","foo\;bar;baz\\qux;Smith, Jr.",shivon,false,person,true,false,1,strict,from team
      "Multi
      LineWord","multi line",extra_hint,true,general,false,false,0,loose,keep space
      """#
      .replacingOccurrences(of: "\n", with: "\r\n")

    let preview = try CustomWordsTransfer.parse(text: macCSV)
    #expect(
      preview.toAdd == [
        CustomWordsTransferEntry(
          word: "Siobhan",
          aliases: ["foo;bar", "baz\\qux", "Smith, Jr.", "shivon"],
          caseSensitive: true,
          strictness: .strict
        ),
        CustomWordsTransferEntry(
          word: "Multi LineWord",
          aliases: ["multi line", "extra_hint"],
          caseSensitive: false,
          strictness: .loose
        ),
      ]
    )

    let singleCommaAliasMacCSV = #"""
      word,aliases,self_learning,self_learning_word,category,case_sensitive,force_replace,priority,strictness,notes
      "Jonathan Smith","Smith, Jr.",,false,person,false,false,0,strict,
      """#
    let singleCommaPreview = try CustomWordsTransfer.parse(text: singleCommaAliasMacCSV)
    #expect(
      singleCommaPreview.toAdd == [
        CustomWordsTransferEntry(
          word: "Jonathan Smith",
          aliases: ["Smith, Jr."],
          caseSensitive: false,
          strictness: .strict
        )
      ]
    )
  }

  @Test("Blank CSV spacer rows neither drop trailing words nor bypass 5000 limit")
  func blankCSVRowsDoNotCountAgainstMaxRows() throws {
    let leadingBlanksAndHeader =
      String(repeating: "\n\n", count: 10)
      + "word,aliases\n"
      + String(repeating: ",\n", count: 20)
      + "Alpha,a\nBeta,b\n"
    let smallPreview = try CustomWordsTransfer.parse(text: leadingBlanksAndHeader)
    #expect(
      smallPreview.toAdd == [
        CustomWordsTransferEntry(word: "Alpha", aliases: ["a"]),
        CustomWordsTransferEntry(word: "Beta", aliases: ["b"]),
      ]
    )

    let spacerRows = String(repeating: " , \n", count: 100)
    let overLimitCSV =
      "word,aliases\n"
      + spacerRows
      + (0...CustomWordsTransfer.maximumWords).map { "word\($0),alias\($0)" }.joined(
        separator: "\n")
    #expect(throws: CustomWordsTransferError.tooLarge(limit: CustomWordsTransfer.maximumWords)) {
      _ = try CustomWordsTransfer.parse(text: overLimitCSV, hint: .csv)
    }
  }

  @Test("Unrelated JSON with version or words without EnviousWispr format is rejected")
  func unrelatedJSONFormatRejectedBeforeVersionCheck() throws {
    let otherToolV2 = Data(#"{"name":"some-other-tool","version":2}"#.utf8)
    #expect(throws: CustomWordsTransferError.notAnEnviousWisprFile) {
      _ = try CustomWordsTransfer.parse(data: otherToolV2)
    }

    let packageJSON = Data(#"{"name":"my-package","version":"1.0.0"}"#.utf8)
    #expect(throws: CustomWordsTransferError.notAnEnviousWisprFile) {
      _ = try CustomWordsTransfer.parse(data: packageJSON)
    }

    let missingFormatJSON = Data(#"{"version":1,"words":[]}"#.utf8)
    #expect(throws: CustomWordsTransferError.notAnEnviousWisprFile) {
      _ = try CustomWordsTransfer.parse(data: missingFormatJSON)
    }
  }

  @Test(
    "plainText .txt preserves commas per line while wordList handles paste without JSON/CSV traps")
  func plainTextVersusWordListHints() throws {
    let txtFile = "Acme, Inc.\r\nVisual Studio Code\r\n"
    let txtPreview = try CustomWordsTransfer.parse(text: txtFile, hint: .plainText)
    #expect(
      txtPreview.toAdd == [
        CustomWordsTransferEntry(word: "Acme, Inc."),
        CustomWordsTransferEntry(word: "Visual Studio Code"),
      ]
    )

    let pasteWithNo = "Alex, Kim, No"
    let pasteNoPreview = try CustomWordsTransfer.parse(text: pasteWithNo, hint: .wordList)
    #expect(
      pasteNoPreview.toAdd == [
        CustomWordsTransferEntry(word: "Alex"),
        CustomWordsTransferEntry(word: "Kim"),
        CustomWordsTransferEntry(word: "No"),
      ]
    )

    let pasteWithBracket = "[Design] Northstar\nEnvious Labs"
    let pasteBracketPreview = try CustomWordsTransfer.parse(text: pasteWithBracket, hint: .wordList)
    #expect(
      pasteBracketPreview.toAdd == [
        CustomWordsTransferEntry(word: "[Design] Northstar"),
        CustomWordsTransferEntry(word: "Envious Labs"),
      ]
    )
  }

  @Test("Alias editor formatting and parsing preserve comma-containing aliases and handle CRLF")
  func aliasEditorPreservesCommaAliasesAndHandlesCRLF() {
    let commaFormatted = CustomWordsTransfer.formatAliasesForEditing(["Smith, Jr.", "Johnny"])
    #expect(commaFormatted.usesNewlineSeparation == true)
    #expect(commaFormatted.text == "Smith, Jr.\nJohnny")
    #expect(
      CustomWordsTransfer.parseEditedAliases(
        "Smith, Jr.\r\nJonny",
        usesNewlineSeparation: commaFormatted.usesNewlineSeparation
      ) == ["Smith, Jr.", "Jonny"]
    )

    let plainFormatted = CustomWordsTransfer.formatAliasesForEditing(["shivon", "shavonne"])
    #expect(plainFormatted.usesNewlineSeparation == false)
    #expect(plainFormatted.text == "shivon, shavonne")
    #expect(
      CustomWordsTransfer.parseEditedAliases(
        "shivon, shavonne\r\nshevon",
        usesNewlineSeparation: plainFormatted.usesNewlineSeparation
      ) == ["shivon", " shavonne", "shevon"]
    )
  }
}
