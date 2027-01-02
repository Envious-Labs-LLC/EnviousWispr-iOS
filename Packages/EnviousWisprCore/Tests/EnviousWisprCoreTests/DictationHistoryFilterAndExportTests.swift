import EnviousWisprCore
import Foundation
import Testing

@Suite("DictationHistoryFilter & HistoryExporter")
struct DictationHistoryFilterAndExportTests {
  private func makeItem(
    id: UUID = UUID(),
    createdAt: Date,
    ownerKind: DictationActorKind = .app,
    state: DictationState = .delivered,
    status: DictationHistoryStatus = .delivered,
    rawText: String? = nil,
    finalText: String? = nil,
    hasSavedAudio: Bool = false
  ) -> DictationHistoryItem {
    let record = DictationRecord(
      id: id,
      createdAt: createdAt,
      updatedAt: createdAt,
      heartbeatAt: createdAt,
      owner: DictationOwner(kind: ownerKind, instanceID: "\(ownerKind.rawValue)-1"),
      claimNumber: 1,
      state: state,
      language: "en-US",
      rawText: rawText,
      finalText: finalText,
      audioByteCount: hasSavedAudio ? 1024 : 0
    )
    return DictationHistoryItem(
      record: record,
      status: status,
      hasSavedAudio: hasSavedAudio
    )
  }

  private func makeDate(
    year: Int,
    month: Int,
    day: Int,
    hour: Int,
    minute: Int,
    timeZone: TimeZone
  ) throws -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    var components = DateComponents()
    components.calendar = calendar
    components.timeZone = timeZone
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    return try #require(calendar.date(from: components))
  }

  // MARK: - DictationHistoryFilter

  @Test("Filters by source and needsAttention self-contained predicates")
  func filtersBySourceAndNeedsAttention() {
    let base = Date(timeIntervalSince1970: 1_750_000_000)

    let appDelivered = makeItem(
      createdAt: base,
      ownerKind: .app,
      state: .delivered,
      status: .delivered,
      rawText: "app raw",
      finalText: "App final."
    )
    let keyboardReady = makeItem(
      createdAt: base.addingTimeInterval(-60),
      ownerKind: .keyboard,
      state: .ready,
      status: .readyToInsert,
      rawText: "keyboard raw",
      finalText: "Keyboard final."
    )
    let failedItem = makeItem(
      createdAt: base.addingTimeInterval(-120),
      ownerKind: .app,
      state: .failed,
      status: .failed,
      hasSavedAudio: true
    )
    let interruptedItem = makeItem(
      createdAt: base.addingTimeInterval(-180),
      ownerKind: .keyboard,
      state: .recording,
      status: .interrupted,
      hasSavedAudio: true
    )
    let uncertainItem = makeItem(
      createdAt: base.addingTimeInterval(-240),
      ownerKind: .keyboard,
      state: .delivering,
      status: .deliveryUncertain,
      rawText: "pending raw",
      finalText: "Pending final."
    )
    let emptyTextItem = makeItem(
      createdAt: base.addingTimeInterval(-300),
      ownerKind: .app,
      state: .delivered,
      status: .delivered,
      rawText: "   \n  ",
      finalText: nil
    )

    let allItems = [
      appDelivered,
      keyboardReady,
      failedItem,
      interruptedItem,
      uncertainItem,
      emptyTextItem,
    ]

    #expect(
      DictationHistoryFilter.filter(allItems, by: .all, query: "").map(\.id)
        == allItems.map(\.id)
    )
    #expect(
      DictationHistoryFilter.filter(allItems, by: .app, query: "").map(\.id) == [
        appDelivered.id,
        failedItem.id,
        emptyTextItem.id,
      ]
    )
    #expect(
      DictationHistoryFilter.filter(allItems, by: .keyboard, query: "").map(\.id) == [
        keyboardReady.id,
        interruptedItem.id,
        uncertainItem.id,
      ]
    )
    #expect(
      DictationHistoryFilter.filter(allItems, by: .needsAttention, query: "").map(\.id) == [
        failedItem.id,
        interruptedItem.id,
        uncertainItem.id,
        emptyTextItem.id,
      ]
    )
  }

  @Test("Composes filter with case-insensitive query across displayText and distinct rawText")
  func composesFilterWithQueryAcrossFinalAndRawText() {
    let base = Date(timeIntervalSince1970: 1_750_000_000)

    let appCafe = makeItem(
      createdAt: base,
      ownerKind: .app,
      state: .delivered,
      status: .delivered,
      rawText: "meet at the coffee shop",
      finalText: "Meet at the café."
    )
    let keyboardCoffee = makeItem(
      createdAt: base.addingTimeInterval(-60),
      ownerKind: .keyboard,
      state: .delivered,
      status: .delivered,
      rawText: "grab coffee tomorrow",
      finalText: "Grab espresso tomorrow."
    )
    let keyboardFailedWithRaw = makeItem(
      createdAt: base.addingTimeInterval(-120),
      ownerKind: .keyboard,
      state: .failed,
      status: .failed,
      rawText: "coffee notes before failure",
      finalText: nil
    )

    let items = [appCafe, keyboardCoffee, keyboardFailedWithRaw]

    // Matches displayText case- and diacritic-insensitively
    #expect(
      DictationHistoryFilter.filter(items, by: .all, query: "  CAFE ").map(\.id) == [appCafe.id]
    )
    // Matches distinct rawText even when finalText replaced the word
    #expect(
      DictationHistoryFilter.filter(items, by: .all, query: "COFFEE").map(\.id) == [
        appCafe.id,
        keyboardCoffee.id,
        keyboardFailedWithRaw.id,
      ]
    )
    // Composes source filter + rawText query
    #expect(
      DictationHistoryFilter.filter(items, by: .keyboard, query: "coffee").map(\.id) == [
        keyboardCoffee.id,
        keyboardFailedWithRaw.id,
      ]
    )
    // Composes needsAttention + query
    #expect(
      DictationHistoryFilter.filter(items, by: .needsAttention, query: "coffee").map(\.id) == [
        keyboardFailedWithRaw.id
      ]
    )
    // Whitespace-only query behaves like empty query
    #expect(
      DictationHistoryFilter.filter(items, by: .app, query: " \n\t ").map(\.id) == [appCafe.id]
    )
  }

  // MARK: - HistoryExporter

  @Test("Returns nil when exporting an empty list in either format")
  func returnsNilForEmptyList() {
    #expect(HistoryExporter.export([], format: .markdown) == nil)
    #expect(HistoryExporter.export([], format: .plainText) == nil)
  }

  @Test(
    "Exports Markdown grouped newest first by calendar day with multi-line indentation and unwritten marker"
  )
  func exportsMarkdownWithGroupingIndentationAndUnwrittenMarker() throws {
    let timeZone = try #require(TimeZone(identifier: "America/New_York"))
    let locale = Locale(identifier: "en_US")
    var calendar = locale.calendar
    calendar.locale = locale
    calendar.timeZone = timeZone

    let jan1Morning = try makeDate(
      year: 2027, month: 1, day: 1, hour: 9, minute: 5, timeZone: timeZone)
    let jan2Morning = try makeDate(
      year: 2027, month: 1, day: 2, hour: 10, minute: 15, timeZone: timeZone)
    let jan2Afternoon = try makeDate(
      year: 2027, month: 1, day: 2, hour: 14, minute: 30, timeZone: timeZone)

    let olderUnwritten = makeItem(
      createdAt: jan1Morning,
      ownerKind: .app,
      state: .failed,
      status: .failed,
      rawText: nil,
      finalText: nil,
      hasSavedAudio: true
    )
    let jan2Earlier = makeItem(
      createdAt: jan2Morning,
      ownerKind: .app,
      state: .delivered,
      status: .delivered,
      finalText: "Single line note."
    )
    let jan2LaterMultiline = makeItem(
      createdAt: jan2Afternoon,
      ownerKind: .keyboard,
      state: .delivered,
      status: .delivered,
      finalText: "First paragraph.\r\nSecond line.\nThird line."
    )

    // Pass deliberately out of chronological order; exporter must order newest first.
    let data = try #require(
      HistoryExporter.export(
        [olderUnwritten, jan2Earlier, jan2LaterMultiline],
        format: .markdown,
        locale: locale,
        timeZone: timeZone
      )
    )
    let output = try #require(String(data: data, encoding: .utf8))

    let dayFormat = Date.FormatStyle(
      date: .long, time: .omitted, locale: locale, calendar: calendar, timeZone: timeZone)
    let timeFormat = Date.FormatStyle(
      date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: timeZone)

    let expected = """
      # EnviousWispr History

      ## \(jan2Afternoon.formatted(dayFormat))

      - **\(jan2Afternoon.formatted(timeFormat))** (Keyboard)
        ```text
        First paragraph.
        Second line.
        Third line.
        ```

      - **\(jan2Morning.formatted(timeFormat))** (App)
        ```text
        Single line note.
        ```

      ## \(jan1Morning.formatted(dayFormat))

      - **\(jan1Morning.formatted(timeFormat))** (App)
        ```text
        [Not turned into text yet]
        ```
      """ + "\n"

    #expect(output == expected)
    #expect(!output.contains("\u{2013}"))
    #expect(!output.contains("\u{2014}"))
  }

  @Test(
    "Escapes Markdown headings, bullets, Setext rules, and backtick runs inside fenced text blocks"
  )
  func escapesMarkdownSpecialTokensAndBackticks() throws {
    let timeZone = try #require(TimeZone(identifier: "America/New_York"))
    let locale = Locale(identifier: "en_US")
    var calendar = locale.calendar
    calendar.locale = locale
    calendar.timeZone = timeZone

    let moment = try makeDate(
      year: 2027, month: 2, day: 10, hour: 15, minute: 45, timeZone: timeZone)
    let trickyBody = """
      # Heading line
      * bullet line
      ---
      ```swift
      let x = 1
      ```
      """
    let item = makeItem(
      createdAt: moment,
      ownerKind: .app,
      state: .delivered,
      status: .delivered,
      finalText: trickyBody
    )

    let data = try #require(
      HistoryExporter.export([item], format: .markdown, locale: locale, timeZone: timeZone)
    )
    let output = try #require(String(data: data, encoding: .utf8))

    let dayFormat = Date.FormatStyle(
      date: .long, time: .omitted, locale: locale, calendar: calendar, timeZone: timeZone)
    let timeFormat = Date.FormatStyle(
      date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: timeZone)

    let expected = """
      # EnviousWispr History

      ## \(moment.formatted(dayFormat))

      - **\(moment.formatted(timeFormat))** (App)
        ````text
        # Heading line
        * bullet line
        ---
        ```swift
        let x = 1
        ```
        ````
      """ + "\n"

    #expect(output == expected)
  }

  @Test(
    "Preserves original keyboard sourceKind across app claim in DictationStore, filter, and export"
  )
  func preservesSourceKindAcrossAppClaim() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = DictationStore(rootURL: rootURL, staleAfter: 10, now: { clock.now })
      let kbOwner = DictationOwner(kind: .keyboard, instanceID: "kb-origin")
      let appOwner = DictationOwner(kind: .app, instanceID: "app-reprocess")

      let kbClaim = try store.begin(owner: kbOwner, language: "en-US")
      try store.finishCapture(claim: kbClaim)
      try store.saveText(raw: "raw from kb", final: "Final from keyboard.", claim: kbClaim)
      try store.finishDelivery(claim: kbClaim)

      // Claim the delivered keyboard record from the containing app (e.g., Write again).
      let appClaim = try store.claim(id: kbClaim.recordID, owner: appOwner)
      try store.updateFinalText("Re-polished from app.", claim: appClaim)

      let history = DictationHistory(store: store, owner: appOwner)
      let items = try history.items(now: clock.now)
      let item = try #require(items.first { $0.id == kbClaim.recordID })
      #expect(item.record.owner.kind == .app)
      #expect(item.record.sourceKind == .keyboard)

      #expect(DictationHistoryFilter.filter(items, by: .keyboard).map(\.id) == [item.id])
      #expect(DictationHistoryFilter.filter(items, by: .app).isEmpty)

      let tz = TimeZone.gmt
      let locale = Locale(identifier: "en_US")
      let exported = try #require(
        HistoryExporter.exportText(items, format: .markdown, locale: locale, timeZone: tz)
      )
      #expect(exported.contains("(Keyboard)"))
      #expect(!exported.contains("(App)"))

      // Also verify legacy record without persisted sourceKind captures prior owner.kind on claim.
      let legacyID = UUID()
      let legacyRecord = DictationRecord(
        id: legacyID,
        createdAt: clock.now,
        updatedAt: clock.now,
        heartbeatAt: clock.now,
        owner: kbOwner,
        claimNumber: 1,
        state: .delivered,
        language: "en-US",
        rawText: "legacy raw",
        finalText: "Legacy text.",
        sourceKind: nil
      )
      let deliveredURL =
        rootURL
        .appendingPathComponent("delivered", isDirectory: true)
        .appendingPathComponent("\(legacyID.uuidString).json")
      try FileManager.default.createDirectory(
        at: deliveredURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(legacyRecord).write(to: deliveredURL)

      _ = try store.claim(id: legacyID, owner: appOwner)
      let reloadedLegacy = try #require(try history.item(id: legacyID, now: clock.now))
      #expect(reloadedLegacy.record.owner.kind == .app)
      #expect(reloadedLegacy.record.sourceKind == .keyboard)
      #expect(DictationHistoryFilter.filter([reloadedLegacy], by: .keyboard).count == 1)
      #expect(DictationHistoryFilter.filter([reloadedLegacy], by: .app).isEmpty)
    }
  }

  @Test("Exports Plain Text with fixed Locale and TimeZone day boundaries")
  func exportsPlainTextAndRespectsTimeZoneDayGrouping() throws {
    let newYork = try #require(TimeZone(identifier: "America/New_York"))
    let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
    let locale = Locale(identifier: "en_US")

    // 2027-01-01 02:00 UTC is 2026-12-31 21:00 in New York, and 2027-01-01 11:00 in Tokyo.
    let instantA = try makeDate(
      year: 2027, month: 1, day: 1, hour: 2, minute: 0, timeZone: .gmt)
    // 2027-01-01 10:00 UTC is 2027-01-01 05:00 in New York, and 2027-01-01 19:00 in Tokyo.
    let instantB = try makeDate(
      year: 2027, month: 1, day: 1, hour: 10, minute: 0, timeZone: .gmt)

    let itemA = makeItem(
      createdAt: instantA,
      ownerKind: .app,
      state: .delivered,
      status: .delivered,
      finalText: "Earlier note."
    )
    let itemB = makeItem(
      createdAt: instantB,
      ownerKind: .keyboard,
      state: .recording,
      status: .interrupted,
      finalText: "   "
    )

    // In New York, itemB is Jan 1 and itemA is Dec 31 (two separate day headings).
    let nyData = try #require(
      HistoryExporter.export(
        [itemA, itemB],
        format: .plainText,
        locale: locale,
        timeZone: newYork
      )
    )
    let nyOutput = try #require(String(data: nyData, encoding: .utf8))

    var nyCalendar = locale.calendar
    nyCalendar.locale = locale
    nyCalendar.timeZone = newYork
    let nyDayFormat = Date.FormatStyle(
      date: .long, time: .omitted, locale: locale, calendar: nyCalendar, timeZone: newYork)
    let nyTimeFormat = Date.FormatStyle(
      date: .omitted, time: .shortened, locale: locale, calendar: nyCalendar, timeZone: newYork)

    let expectedNY = """
      EnviousWispr History

      \(instantB.formatted(nyDayFormat))

      \(instantB.formatted(nyTimeFormat)) (Keyboard)
      [Not turned into text yet]

      \(instantA.formatted(nyDayFormat))

      \(instantA.formatted(nyTimeFormat)) (App)
      Earlier note.
      """ + "\n"
    #expect(nyOutput == expectedNY)

    // In Tokyo, both items fall on Jan 1, 2027 (single day heading).
    let tokyoData = try #require(
      HistoryExporter.export(
        [itemA, itemB],
        format: .plainText,
        locale: locale,
        timeZone: tokyo
      )
    )
    let tokyoOutput = try #require(String(data: tokyoData, encoding: .utf8))

    var tokyoCalendar = locale.calendar
    tokyoCalendar.locale = locale
    tokyoCalendar.timeZone = tokyo
    let tokyoDayFormat = Date.FormatStyle(
      date: .long, time: .omitted, locale: locale, calendar: tokyoCalendar, timeZone: tokyo)
    let tokyoTimeFormat = Date.FormatStyle(
      date: .omitted, time: .shortened, locale: locale, calendar: tokyoCalendar, timeZone: tokyo)

    let expectedTokyo = """
      EnviousWispr History

      \(instantB.formatted(tokyoDayFormat))

      \(instantB.formatted(tokyoTimeFormat)) (Keyboard)
      [Not turned into text yet]

      \(instantA.formatted(tokyoTimeFormat)) (App)
      Earlier note.
      """ + "\n"
    #expect(tokyoOutput == expectedTokyo)
  }
}
