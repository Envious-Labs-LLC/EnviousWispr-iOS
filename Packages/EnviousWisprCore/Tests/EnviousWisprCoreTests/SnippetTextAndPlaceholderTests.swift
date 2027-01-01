import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("SnippetText, Starters & Placeholders")
struct SnippetTextAndPlaceholderTests {
  @Test("SnippetText normalization handles whitespace and surrounding punctuation consistently")
  func normalization() {
    #expect(SnippetText.normalize("  \"My\" ") == "my")
    #expect(SnippetText.normalize("\u{201C}Email.\u{201D}") == "email")
    #expect(SnippetText.normalize("(Hello!),") == "hello")
    #expect(SnippetText.normalize("   ") == "")
    #expect(SnippetText.normalize("...") == "")
  }

  @Test("SnippetText.endsSentence inspects through closing quotes, brackets, and trailing newlines")
  func sentenceEndings() {
    #expect(SnippetText.endsSentence("Done."))
    #expect(SnippetText.endsSentence("Done!\""))
    #expect(SnippetText.endsSentence("What?\u{201D}  "))
    #expect(SnippetText.endsSentence("(Complete.)\n"))
    #expect(SnippetText.endsSentence("Thanks,\nJohn Doe") == false)
    #expect(SnippetText.endsSentence("john.doe@example.com") == false)

    let run = SnippetText.punctuationRunPrefix(of: ".!\u{201D}), next")
    #expect(String(run) == ".!\u{201D}),")
    #expect(SnippetText.droppingSentenceEndings(from: run) == "\u{201D}),")
  }

  @Test(
    "Snippet token collision key detects identical spoken triggers regardless of case/punctuation")
  func snippetCollisions() {
    let a = Snippet(trigger: "My Email.", expansion: "a@example.com")
    let b = Snippet(trigger: "  my   \"email\" ", expansion: "b@example.com")
    let empty = Snippet(trigger: "...", expansion: "x")
    let otherEmpty = Snippet(trigger: "   ", expansion: "y")

    #expect(a.collisionKey == "my email")
    #expect(a.collidesWith(b))
    #expect(empty.collisionKey == nil)
    #expect(empty.collidesWith(otherEmpty) == false)
  }

  @Test("Decision (d): fresh install seeds exactly two non-colliding starters badged until edited")
  func startersMatchDecisionD() {
    let fixedDate = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let starters = SnippetStarters.all(createdAt: fixedDate)

    #expect(starters.count == 2)
    #expect(starters.map(\.trigger) == ["my email", "my signature"])
    #expect(starters[0].expansion == "john.doe@example.com")
    #expect(starters[1].expansion == "Thanks,\nJohn Doe")
    #expect(starters[1].expansion.contains("\n"))
    #expect(starters[0].collidesWith(starters[1]) == false)

    for starter in starters {
      #expect(starter.createdAt == fixedDate)
      #expect(SnippetStarters.isUneditedExample(starter))

      var editedExpansion = starter
      editedExpansion.expansion = "custom"
      #expect(SnippetStarters.isUneditedExample(editedExpansion) == false)

      var editedTrigger = starter
      editedTrigger.trigger = "custom trigger"
      #expect(SnippetStarters.isUneditedExample(editedTrigger) == false)
    }

    let freshID = Snippet(trigger: starters[0].trigger, expansion: starters[0].expansion)
    #expect(SnippetStarters.isUneditedExample(freshID) == false)
  }

  @Test(
    "Placeholder resolution formats frozen date and time cleanly and keeps unsupported tokens literal"
  )
  func placeholderResolution() throws {
    let calendar = Calendar(identifier: .gregorian)
    let timeZone = try #require(TimeZone(identifier: "America/New_York"))
    var components = DateComponents()
    components.calendar = calendar
    components.timeZone = timeZone
    components.year = 2026
    components.month = 12
    components.day = 26
    components.hour = 14
    components.minute = 5
    let instant = try #require(calendar.date(from: components))

    let values = SnippetDynamicValues(
      now: instant,
      locale: Locale(identifier: "en_US"),
      timeZone: timeZone
    )

    let saved = "Sent {{\nDATE\n}} at {{time}} (clip={{clipboard}} {{unknown}} {{unterminated"
    let resolved = SnippetPlaceholder.resolve(saved, using: values)
    let expectedDate = instant.formatted(
      Date.FormatStyle(
        date: .abbreviated, time: .omitted, locale: values.locale,
        calendar: values.locale.calendar, timeZone: timeZone))
    let expectedTime = instant.formatted(
      Date.FormatStyle(
        date: .omitted, time: .shortened, locale: values.locale,
        calendar: values.locale.calendar, timeZone: timeZone))

    #expect(
      resolved
        == "Sent \(expectedDate) at \(expectedTime) (clip={{clipboard}} {{unknown}} {{unterminated"
    )
    #expect(SnippetPlaceholder.placeholders(in: saved) == [.date, .time])
    #expect(SnippetPlaceholder.carriesUnsupportedPlaceholder(saved))
    #expect(SnippetPlaceholder.carriesUnsupportedPlaceholder("Today {{date}} {{time}}") == false)
    #expect(SnippetPlaceholder.resolve("{{{{date}}}}", using: values) == "{{{{date}}}}")
  }

  @Test(
    "Extended placeholders format day, month, and year with explicit locale and timeZone and expand safely"
  )
  func extendedDatePlaceholdersAndExpanderSafety() throws {
    let calendar = Calendar(identifier: .gregorian)
    let newYork = try #require(TimeZone(identifier: "America/New_York"))
    let gmt = TimeZone.gmt
    // 2027-01-01 02:00:00 UTC is 2026-12-31 21:00:00 in America/New_York (different day, month, year).
    var components = DateComponents()
    components.calendar = calendar
    components.timeZone = gmt
    components.year = 2027
    components.month = 1
    components.day = 1
    components.hour = 2
    components.minute = 0
    let instant = try #require(calendar.date(from: components))

    let nyValues = SnippetDynamicValues(
      now: instant, locale: Locale(identifier: "en_US"), timeZone: newYork)
    let gmtValues = SnippetDynamicValues(
      now: instant, locale: Locale(identifier: "en_US"), timeZone: gmt)

    let template = "{{DAY}}, {{month}} ({{year}})"
    #expect(SnippetPlaceholder.resolve(template, using: nyValues) == "Thursday, December (2026)")
    #expect(SnippetPlaceholder.resolve(template, using: gmtValues) == "Friday, January (2027)")

    #expect(SnippetPlaceholder.placeholders(in: template) == [.day, .month, .year])
    #expect(SnippetPlaceholder.carriesUnsupportedPlaceholder("{{day}} {{month}} {{year}}") == false)
    #expect(SnippetPlaceholder.carriesUnsupportedPlaceholder("{{clipboard}}") == true)
    #expect(
      SnippetPlaceholder.resolve("{{clipboard}} {{day}}", using: gmtValues)
        == "{{clipboard}} Friday")

    let draftText = SnippetDraft.text(of: "{{day}} {{month}} {{year}}", using: gmtValues)
    #expect(String(draftText.characters) == "Friday January 2027")
    #expect(SnippetDraft.expansion(of: draftText) == "{{day}} {{month}} {{year}}")

    let snippet = Snippet(
      trigger: "date parts",
      expansion: "EWSNIP00000001 {{day}} {{month}} {{year}}"
    )
    let vocab = SnippetVocabulary(snippets: [snippet], keyword: "backslash")
    let expander = SnippetExpander { "EWSNIP00000001" }
    let outcome = expander.expand("backslash date parts", using: vocab, values: gmtValues)
    #expect(outcome.didFire)
    #expect(outcome.usedPlaceholders == [.day, .month, .year])
    #expect(outcome.records.first?.sentinel != "EWSNIP00000001")

    let finalized = SnippetFinalizer.resolve(
      deterministicText: outcome.text,
      polishedText: nil,
      records: outcome.records
    )
    #expect(finalized.finalText == "EWSNIP00000001 Friday January 2027")
  }

  @Test(
    "Extended placeholders respect non-English and non-Gregorian locales and calendars"
  )
  func nonEnglishAndNonGregorianLocales() throws {
    let gregorian = Calendar(identifier: .gregorian)
    let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
    let paris = try #require(TimeZone(identifier: "Europe/Paris"))
    var components = DateComponents()
    components.calendar = gregorian
    components.timeZone = tokyo
    components.year = 2027
    components.month = 1
    components.day = 1
    components.hour = 9
    components.minute = 0
    let instant = try #require(gregorian.date(from: components))

    let frValues = SnippetDynamicValues(
      now: instant, locale: Locale(identifier: "fr_FR"), timeZone: paris)
    #expect(
      SnippetPlaceholder.resolve("{{day}} {{month}} {{year}}", using: frValues)
        == "vendredi janvier 2027")

    let jaJapaneseCalendar = SnippetDynamicValues(
      now: instant,
      locale: Locale(identifier: "ja_JP@calendar=japanese"),
      timeZone: tokyo
    )
    let jaResolved = SnippetPlaceholder.resolve(
      "{{day}} {{month}} {{year}}", using: jaJapaneseCalendar)
    let expectedJaDay = instant.formatted(
      Date.FormatStyle(
        date: nil, time: nil, locale: jaJapaneseCalendar.locale,
        calendar: jaJapaneseCalendar.locale.calendar, timeZone: tokyo
      ).weekday(.wide))
    let expectedJaMonth = instant.formatted(
      Date.FormatStyle(
        date: nil, time: nil, locale: jaJapaneseCalendar.locale,
        calendar: jaJapaneseCalendar.locale.calendar, timeZone: tokyo
      ).month(.wide))
    let expectedJaYear = instant.formatted(
      Date.FormatStyle(
        date: nil, time: nil, locale: jaJapaneseCalendar.locale,
        calendar: jaJapaneseCalendar.locale.calendar, timeZone: tokyo
      ).year(.defaultDigits))
    #expect(jaResolved == "\(expectedJaDay) \(expectedJaMonth) \(expectedJaYear)")
    #expect(jaResolved.contains("令和9"))
    #expect(jaResolved.contains("金曜日"))
  }

  @Test(
    "Forced fallback sentinels stay prefix-free across 12+ expansions in one dictation"
  )
  func forcedFallbackSentinelsDoNotPrefixCollide() throws {
    let fixedToken = "EWSNIP00000000000000000000000000000001"
    let values = SnippetDynamicValues(
      now: Date(timeIntervalSinceReferenceDate: 810_000_000),
      locale: Locale(identifier: "en_US"),
      timeZone: .gmt
    )
    let snippet = Snippet(
      trigger: "stamp",
      expansion: "\(fixedToken) {{year}}"
    )
    let vocab = SnippetVocabulary(snippets: [snippet], keyword: "backslash")
    let expander = SnippetExpander { fixedToken }
    let input = Array(repeating: "backslash stamp", count: 12).joined(separator: " ")

    let outcome = expander.expand(input, using: vocab, values: values)
    #expect(outcome.records.count == 12)
    let sentinels = outcome.records.map(\.sentinel)
    #expect(Set(sentinels).count == 12)
    #expect(sentinels[1] == "EWSNIPfallback1_end")
    #expect(sentinels[10] == "EWSNIPfallback10_end")
    #expect(sentinels[10].hasPrefix(sentinels[1]) == false)

    let finalized = SnippetFinalizer.resolve(
      deterministicText: outcome.text,
      polishedText: outcome.text,
      records: outcome.records
    )
    #expect(finalized.rejectedPolish == false)
    let expectedExpansion = SnippetPlaceholder.resolve(snippet.expansion, using: values)
    let expectedOutput = Array(repeating: expectedExpansion, count: 12).joined(separator: " ")
    #expect(finalized.finalText == expectedOutput)
  }
}
