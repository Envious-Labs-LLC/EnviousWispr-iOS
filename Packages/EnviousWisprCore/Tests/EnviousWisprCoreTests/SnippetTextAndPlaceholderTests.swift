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
}
