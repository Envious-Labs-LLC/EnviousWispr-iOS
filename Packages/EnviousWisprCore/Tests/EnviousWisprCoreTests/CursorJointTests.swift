import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("Dictated words meeting the text at the cursor")
struct CursorJointTests {
  private func joint(
    _ words: String, after before: String?, then after: String = "", spellings: [String] = [],
    language: String? = "en", keepStart: Bool = false, keepEnd: Bool = false
  ) -> String {
    CursorJoint.text(
      words, before: before, after: after, spellings: spellings, language: language,
      keepStart: keepStart, keepEnd: keepEnd)
  }

  @Test(
    "A dictation that goes on with a sentence starts small",
    arguments: [
      ("I will bring", "The blue folder."), ("and maybe", "Call me later."),
      ("we should ", "Move the meeting."), ("can you", "Send it today?"),
      ("so far", "Everything works."), ("if it rains", "Stay inside."),
      ("let me", "Know what you think."), ("we can", "Meet after lunch."),
      ("put it", "Under the table."), ("please", "Don't call."),
      ("I also need", "Milk and bread."),
    ])
  func lowered(before: String, words: String) {
    #expect(joint(words, after: before) == words.prefix(1).lowercased() + words.dropFirst())
  }

  @Test(
    "A new sentence, line or list item, or an unreported box, keeps the capital",
    arguments: [
      "", "   ", "Done. ", "Really? ", "Hello\n", "Shopping:\n- ", "- ", "He said \"", "(",
    ])
  func keptByPlace(before: String) {
    #expect(joint("The blue folder.", after: before) == "The blue folder.")
  }

  @Test("Where iOS reports nothing, nothing changes")
  func unreported() {
    #expect(joint("The the office.", after: nil, then: ".") == "The the office.")
  }

  @Test(
    "Names, I, days, acronyms and words written the person's way keep their capital",
    arguments: [
      "Priya will do it.", "I think so.", "I'm late.", "Monday morning works.",
      "GitHub is down.", "USA today.", "V2 works.", "Steve's house.", "Chicago on Friday.",
    ])
  func keptByWord(words: String) {
    #expect(joint(words, after: "and then") == words)
  }

  @Test("A dictionary word and another language keep their capital")
  func keptByListAndLanguage() {
    #expect(joint("Store hours.", after: "check the", spellings: ["Store"]) == "Store hours.")
    #expect(
      joint("Called me later.", after: "and", spellings: ["Call"]) == "called me later.")
    #expect(joint("Haus am See.", after: "das ist das", language: "de") == "Haus am See.")
    #expect(joint("The blue folder.", after: "I will bring", language: nil) == "The blue folder.")
  }

  @Test("Names that are also words mostly keep their capital")
  func namesThatAreWords() {
    let rows = [
      ("I mentioned it and", "Mark said he would be late."),
      ("we spoke and", "Grace agreed to help."), ("the note said", "Bill has the keys."),
      ("I heard", "Rose is moving out."), ("she told me", "Frank called twice."),
      ("he asked whether", "Hope was coming along."), ("we agreed", "Sue would handle it."),
      ("turns out", "Google changed the API."), ("apparently", "Apple shipped it early."),
      ("I read that", "Amazon raised prices."), ("I heard", "Grant is leaving the team."),
      ("she said", "Lily will be late."), ("apparently", "Olive has the files."),
      ("he told me", "Ted approved it."), ("I spoke and", "Amber sent the design."),
      ("we heard", "Baker is retiring."), ("I think", "Bishop already knows."),
      ("she said", "Dawn is handling it."), ("I heard", "Hunter moved to Denver."),
      ("he said", "Nick is running late."), ("she told me", "Pearl called earlier."),
      ("I heard", "Ruby got the job."), ("we moved to", "Phoenix last spring."),
    ]
    let lowered = rows.filter { joint($0.1, after: $0.0) != $0.1 }.map(\.1)
    #expect(lowered.count <= 4, "lowered: \(lowered)")
  }

  @Test("A word said again at the joint is typed once")
  func doubled() {
    #expect(joint("The office is closed.", after: "send it to the") == "office is closed.")
    #expect(joint("The office.", after: "send it to the ") == "office.")
    #expect(joint("Can\u{2019}t stop.", after: "I can't") == "stop.")
  }

  @Test(
    "A repeat that cannot be proven is left",
    arguments: [
      ("the", "The office."), ("send it to the\n", "The office."),
      ("send it to the", "The, office."), ("send it to the", "The."),
      ("send it to the", "Theater tickets."), ("over the.", "The office."),
      ("send it to the", "The\noffice."),
    ])
  func keptRepeat(before: String, words: String) {
    #expect(joint(words, after: before).lowercased() == words.lowercased())
  }

  @Test("A cursor inside a word changes nothing")
  func insideAWord() {
    #expect(joint("Blue folder.", after: "the sto", then: "re") == "Blue folder.")
    #expect(joint("Blue folder.", after: "I can", then: "'t") == "Blue folder.")
  }

  @Test("A full stop goes only where it would touch another")
  func fullStop() {
    #expect(joint("The blue folder.", after: "I will bring", then: ".") == "the blue folder")
    #expect(joint("The blue folder.", after: "I will bring", then: " today") == "the blue folder.")
  }

  /// The numbers are those of the Android app's second copy of the arithmetic, on the same weights.
  @Test("The model answers as the other apps' model does")
  func model() throws {
    let model = try #require(CapitalModel.shared)
    for (left, words, expected) in [
      ("I will bring", "The blue folder.", 0.000629),
      ("I need to speak with", "Mark today.", 0.595683),
      ("we met", "May at the station.", 0.232649),
      ("and", "I-beam, today!", 0.319598),
    ] {
      #expect(abs(model.keepProbability(left: left, words: words) - expected) < 0.000_01)
    }
  }

  @Test(
    "Snippet boundaries stay intact across CursorJoint lowercase, duplicate-word, and full-stop rules"
  )
  func snippetEdgesProtected() {
    // 1. "I will bring " then a snippet starting with a capital keeps its capital.
    #expect(joint("Milk and bread", after: "I will bring ") == "milk and bread")
    #expect(joint("Milk and bread", after: "I will bring ", keepStart: true) == "Milk and bread")

    // 2. "send it to the " then a snippet starting with "The" keeps "The".
    #expect(joint("The Riverdale Team", after: "send it to the ") == "Riverdale Team")
    #expect(
      joint("The Riverdale Team", after: "send it to the ", keepStart: true)
        == "The Riverdale Team")

    // 3. A snippet ending in a full stop in front of an existing one keeps its full stop.
    #expect(
      joint("420 Pine Street, Suite 3B.", after: "Meet at ", then: ".")
        == "420 Pine Street, Suite 3B")
    #expect(
      joint("420 Pine Street, Suite 3B.", after: "Meet at ", then: ".", keepEnd: true)
        == "420 Pine Street, Suite 3B.")

    // 4. Protecting start does not disable end repair, and protecting end does not disable start lowering.
    #expect(
      joint(
        "Milk and bread today.", after: "I will bring ", then: ".", keepStart: true, keepEnd: false)
        == "Milk and bread today")
    #expect(
      joint(
        "Meet at 420 Pine Street.", after: "We should ", then: ".", keepStart: false, keepEnd: true)
        == "meet at 420 Pine Street.")
  }
}
