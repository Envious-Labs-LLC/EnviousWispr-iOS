import EnviousWisprCore
import Foundation
import Testing

@Suite("ContactNameExtractor")
struct ContactNameExtractorTests {
  @Test("Filters ordinary English words while keeping distinctive names")
  func filtersOrdinaryWords() {
    let contacts = [
      ContactNameRecord(givenName: "Mark", familyName: "Page"),
      ContactNameRecord(givenName: "Siobhan", familyName: "Vaish", nickname: "Will"),
    ]

    let preview = ContactNameExtractor.extractWords(from: contacts)

    #expect(preview.toAdd.map(\.word) == ["Siobhan", "Vaish"])
    #expect(preview.duplicatesWithExisting == 0)
    #expect(preview.skippedEmptyOrInvalid == 3)
  }

  @Test("Preserves internal hyphens and apostrophes while trimming outer punctuation")
  func preservesInternalHyphensAndApostrophes() {
    let contacts = [
      ContactNameRecord(givenName: "O'Connor,", familyName: "(Jean-Luc)"),
      ContactNameRecord(givenName: "'O\u{2019}Brien'", familyName: "-Marie-Claire-"),
    ]

    let preview = ContactNameExtractor.extractWords(from: contacts)

    #expect(
      preview.toAdd.map(\.word) == ["O'Connor", "Jean-Luc", "O\u{2019}Brien", "Marie-Claire"]
    )
    #expect(preview.skippedEmptyOrInvalid == 0)
  }

  @Test("Drops short tokens, digits, symbols, and honorifics")
  func dropsShortTokensDigitsSymbolsAndHonorifics() {
    let contacts = [
      ContactNameRecord(
        givenName: "Dr. A J. X",
        familyName: "Kowalski Jr.",
        nickname: "Team2"
      ),
      ContactNameRecord(
        givenName: "Priyanka",
        familyName: "Sr. II III IV PhD Ph.D. MD M.D."
      ),
      ContactNameRecord(
        givenName: "user@domain",
        familyName: "12345",
        nickname: "C++"
      ),
      ContactNameRecord(
        givenName: "--",
        familyName: "A's--B"
      ),
    ]

    let preview = ContactNameExtractor.extractWords(from: contacts)

    #expect(preview.toAdd.map(\.word) == ["Kowalski", "Priyanka"])
    #expect(preview.duplicatesWithExisting == 0)
    #expect(preview.skippedEmptyOrInvalid == 19)
  }

  @Test("Deduplicates case-insensitively within batch and against existing records")
  func deduplicatesCaseInsensitively() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let existing = [
      CustomWordRecord(word: "Siobhan", createdAt: now, updatedAt: now),
      CustomWordRecord(word: "O'Connor", createdAt: now, updatedAt: now),
    ]
    let contacts = [
      ContactNameRecord(givenName: "siobhan", familyName: "Vaish"),
      ContactNameRecord(givenName: "SIOBHAN", familyName: "vaish", nickname: "O\u{2019}Connor"),
      ContactNameRecord(givenName: "Ananya", familyName: "Kulkarni"),
    ]

    let preview = ContactNameExtractor.extractWords(from: contacts, existing: existing)

    #expect(preview.toAdd.map(\.word) == ["Vaish", "Ananya", "Kulkarni"])
    #expect(preview.duplicatesWithExisting == 2)
  }

  @Test("Splits multi-word name fields and imports cleanly into CustomDictionaryStore")
  func splitsWhitespaceAndImportsIntoStore() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("ContactNameExtractorTests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let store = CustomDictionaryStore(rootURL: root)
    _ = try store.add(word: "Vaish")

    let contacts = [
      ContactNameRecord(
        givenName: "Jean-Luc  May",
        familyName: "O'Connor",
        nickname: "Kobe\nvaish"
      )
    ]

    let existing = try store.readRecords()
    let preview = ContactNameExtractor.extractWords(from: contacts, existing: existing)

    #expect(preview.toAdd.map(\.word) == ["Jean-Luc", "O'Connor", "Kobe"])
    #expect(preview.duplicatesWithExisting == 1)

    let result = try store.importRecords(preview.toAdd)
    #expect(result == CustomWordsImportResult(added: 3, skippedExisting: 0))

    let savedWords = try store.readRecords().map(\.word)
    #expect(savedWords == ["Jean-Luc", "Kobe", "O'Connor", "Vaish"])
  }

  @Test("Keeps single-character Han and Hangul names while rejecting accented single letters")
  func keepsSingleCharHanAndHangulRejectsAccentedSingleLetter() {
    let contacts = [
      ContactNameRecord(givenName: "伟", familyName: "王", nickname: "김"),
      ContactNameRecord(givenName: "J\u{0301}", familyName: "Jose\u{0301}"),
    ]

    let preview = ContactNameExtractor.extractWords(from: contacts)

    #expect(preview.toAdd.map(\.word) == ["伟", "王", "김", "Jose\u{0301}"])
    #expect(preview.skippedEmptyOrInvalid == 1)
  }

  @Test("Folds Unicode hyphen U+2010 to ASCII hyphen during deduplication")
  func foldsUnicodeHyphenDuringDeduplication() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let existing = [
      CustomWordRecord(word: "Jean-Luc", createdAt: now, updatedAt: now)
    ]
    let contacts = [
      ContactNameRecord(givenName: "Jean\u{2010}Luc", familyName: "Vaish")
    ]

    let preview = ContactNameExtractor.extractWords(from: contacts, existing: existing)

    #expect(preview.toAdd.map(\.word) == ["Vaish"])
    #expect(preview.duplicatesWithExisting == 1)
  }
}
