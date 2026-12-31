import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("A snippet while it is edited")
struct SnippetDraftTests {
  private let noon = Self.values(at: 800_020_800)
  private let later = Self.values(at: 800_020_800 + 3 * 86_400 + 60)

  private static func values(at seconds: TimeInterval) -> SnippetDynamicValues {
    SnippetDynamicValues(
      now: Date(timeIntervalSinceReferenceDate: seconds), locale: Locale(identifier: "en_US"),
      timeZone: .gmt)
  }

  @Test(
    "What is saved comes back as it was",
    arguments: [
      "", "Just words", "Logged {{date}} at {{time}}.", "{{date}}{{date}}",
      "{{time}}{{date}}{{time}}",
      "{{clipboard}} and {{date}}", "Unfinished {{date", "Thanks,\nJohn Doe\n{{date}}",
    ])
  func roundTrip(expansion: String) {
    let text = SnippetDraft.text(of: expansion, using: noon)
    #expect(SnippetDraft.expansion(of: text) == expansion)
    #expect(String(text.characters) == SnippetPlaceholder.resolve(expansion, using: noon))
  }

  @Test("Words are changed around a date and a time after the clock has gone on")
  func theClockGoesOn() throws {
    var text = SnippetDraft.text(of: "On {{date}} at {{time}}", using: noon)
    let word = try #require(text.range(of: "On"))
    text.replaceSubrange(word, with: AttributedString("Logged"))
    #expect(SnippetDraft.removeBroken(from: &text) == false)
    #expect(SnippetDraft.expansion(of: text) == "Logged {{date}} at {{time}}")
    // One put in now stands beside the older one.
    text += SnippetDraft.fillIn(.time, using: later)
    #expect(SnippetDraft.removeBroken(from: &text) == false)
    #expect(SnippetDraft.expansion(of: text) == "Logged {{date}} at {{time}}{{time}}")
  }

  @Test("Deleting one letter of a date takes that date away, and nothing else")
  func deletedWhole() {
    var text = SnippetDraft.text(of: "A {{date}}{{date}} B", using: noon)
    let end = text.characters.index(text.endIndex, offsetBy: -3)
    text.characters.remove(at: end)
    #expect(SnippetDraft.removeBroken(from: &text))
    #expect(SnippetDraft.expansion(of: text) == "A {{date}} B")
  }
}
