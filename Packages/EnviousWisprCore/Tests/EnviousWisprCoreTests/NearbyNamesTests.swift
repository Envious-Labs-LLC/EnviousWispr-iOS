import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("Cursor-box name extraction and phonetic matching")
struct NearbyNamesTests {
  private var ordinaryWords: OrdinaryEnglishWords? { OrdinaryEnglishWords.shared }

  @Test("Extracts single-word and multi-word proper names while guarding ordinary phrases")
  func extractsMultiWordAndSingleNames() throws {
    let words = try #require(ordinaryWords)
    let box =
      "Thanks Priyanka, ask Ananya Rao, Will Chen, Jean-Luc Picard, and Van Rossum. Will May come? Walk through The Door."
    let picked = NearbyNames.pick(from: [box], ordinaryWords: words)

    #expect(picked.contains("Priyanka"))
    #expect(picked.contains("Ananya Rao"))
    #expect(picked.contains("Will Chen"))
    #expect(picked.contains("Chen"))
    #expect(!picked.contains("Will"))
    #expect(picked.contains("Jean-Luc Picard"))
    #expect(picked.contains("Van Rossum"))
    #expect(picked.contains("Rossum"))
    #expect(!picked.contains("Van"))
    #expect(!picked.contains("Thanks"))
    #expect(!picked.contains("Thanks Priyanka"))
    #expect(!picked.contains("Will May"))
    #expect(!picked.contains("May"))
    #expect(!picked.contains("The Door"))
    #expect(!picked.contains("Door"))
  }

  @Test("Returns empty without ordinary-word list and respects cap and URL/email exclusions")
  func handlesMissingWordListAndExclusions() throws {
    let words = try #require(ordinaryWords)
    #expect(NearbyNames.pick(from: ["Ananya Rao"], ordinaryWords: nil).isEmpty)

    let noisy =
      "Reach priyanka@example.com or https://Priyanka.dev or www.Siobhan.org then ask Niamh's team"
    let picked = NearbyNames.pick(from: [noisy], ordinaryWords: words)
    #expect(picked == ["Niamh"])

    let many = (1...40).map { "Person\($0)xyz" }.joined(separator: ", ")
    #expect(NearbyNames.pick(from: [many], ordinaryWords: words).count == 30)
  }

  @Test("Matches multi-word phonetic, hyphenated, compound, and single-word phonetic names")
  func matchesMultiWordAndPhoneticVariants() throws {
    let words = try #require(ordinaryWords)
    let names = NearbyNames.pick(
      from: [
        "Meet Ananya Rao, Will Chen, Jean-Luc Picard, Van Rossum, PostHog, Siobhan, and Caoimhe."
      ],
      ordinaryWords: words)
    let matcher = NearbyNameMatcher(names: names, ordinaryWords: words)

    #expect(matcher.applying(to: "ask ananya row about it") == "ask Ananya Rao about it")
    #expect(matcher.applying(to: "ask Ananya Row's team") == "ask Ananya Rao's team")
    #expect(matcher.applying(to: "ask will shin to join") == "ask Will Chen to join")
    #expect(matcher.applying(to: "page jean luc picard now") == "page Jean-Luc Picard now")
    #expect(matcher.applying(to: "email van rosum today") == "email Van Rossum today")
    #expect(matcher.applying(to: "ping ananyarao later") == "ping Ananya Rao later")
    #expect(matcher.applying(to: "open the post hog page") == "open the PostHog page")
    #expect(matcher.applying(to: "send it to shivon today") == "send it to Siobhan today")
    #expect(matcher.applying(to: "ask keeva and quiva") == "ask Caoimhe and Caoimhe")
    #expect(matcher.applying(to: "tell will about it") == "tell will about it")
  }

  @Test("Never overwrites distinct real first names, ordinary words, or calendar words")
  func protectsDistinctFirstNamesAndOrdinaryWords() throws {
    let words = try #require(ordinaryWords)
    let names = NearbyNames.pick(
      from: ["Christine, Will Chen, Jun, Marc, and Siobhan."],
      ordinaryWords: words)
    let matcher = NearbyNameMatcher(names: names, ordinaryWords: words)

    #expect(matcher.applying(to: "Christina said hello") == "Christina said hello")
    #expect(
      matcher.applying(to: "we will mark the date in June") == "we will mark the date in June")
    #expect(matcher.applying(to: "she may come in May") == "she may come in May")
    #expect(matcher.applying(to: "we will check with him") == "we will check with him")
  }

  @Test("Enforces macos-5772 saved-name precedence in conflictsWithSaved and matcher")
  func honorsSavedNamePrecedence() throws {
    let words = try #require(ordinaryWords)

    // Same target in different case or lacking accents must NOT block visible spelling fixes.
    #expect(!NearbyFileNames.conflictsWithSaved("Caoimhe", savedWords: ["caoimhe"]))
    #expect(!NearbyFileNames.conflictsWithSaved("Renée", savedWords: ["Renee"]))
    #expect(!NearbyFileNames.conflictsWithSaved("Ananya Rao", savedWords: ["Ananya"]))
    #expect(!NearbyFileNames.conflictsWithSaved("Ananya", savedWords: ["Ananya Rao"]))

    // User-saved diacritics, boundary choices, and different sound-alikes stay protected.
    #expect(NearbyFileNames.conflictsWithSaved("Renee", savedWords: ["Renée"]))
    #expect(NearbyFileNames.conflictsWithSaved("SessionStore", savedWords: ["Session Store"]))
    #expect(NearbyFileNames.conflictsWithSaved("Keller", savedWords: ["Kellar"]))
    #expect(NearbyFileNames.conflictsWithSaved("Kellar", savedWords: ["Brian Keller"]))
    #expect(!NearbyFileNames.conflictsWithSaved("Keller", savedWords: ["Brian Keller"]))

    let matcher = NearbyNameMatcher(
      names: ["Caoimhe", "Renée", "Ananya Rao", "Ananya", "Rao"],
      ordinaryWords: words)

    #expect(matcher.applying(to: "ask keeva", savedWords: ["caoimhe"]) == "ask Caoimhe")
    #expect(matcher.applying(to: "ask renee", savedWords: ["Renee"]) == "ask Renée")
    #expect(matcher.applying(to: "ask ananya row", savedWords: ["Ananya"]) == "ask Ananya Rao")
    #expect(
      matcher.applying(to: "ask Ananya Ray and ananya row", savedWords: ["Ananya Ray"])
        == "ask Ananya Ray and Ananya Rao")
  }

  @Test("Leaves close visible ties untouched")
  func leavesAmbiguousVisibleTiesAlone() throws {
    let words = try #require(ordinaryWords)
    let matcher = NearbyNameMatcher(names: ["Ananya", "Anania"], ordinaryWords: words)
    #expect(matcher.applying(to: "ask ananiaa") == "ask ananiaa")
  }

  #if os(macOS)
    @Test("NearbyNames and NearbyNameMatcher never import NaturalLanguage or use NLEmbedding")
    func neverUsesNaturalLanguageEmbedding() throws {
      let nearbyDir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Sources", isDirectory: true)
        .appendingPathComponent("EnviousWisprCore", isDirectory: true)
        .appendingPathComponent("Nearby", isDirectory: true)
      for file in ["NearbyNames.swift", "NearbyNameMatcher.swift", "NearbyWriting.swift"] {
        let source = try String(
          contentsOf: nearbyDir.appendingPathComponent(file), encoding: .utf8)
        #expect(source.contains("NaturalLanguage") == false)
        #expect(source.contains("NLEmbedding") == false)
      }
    }
  #endif
}
