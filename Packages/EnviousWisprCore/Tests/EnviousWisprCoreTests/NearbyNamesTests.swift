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
    #expect(matcher.applying(to: "ask Will shin to join") == "ask Will Chen to join")
    #expect(matcher.applying(to: "ask will chen to join") == "ask Will Chen to join")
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
      from: ["Christine, Will Chen, Jun, Marc, Kant, Donte, Welle, and Siobhan."],
      ordinaryWords: words)
    let matcher = NearbyNameMatcher(names: names, ordinaryWords: words)

    #expect(matcher.applying(to: "Christina said hello") == "Christina said hello")
    #expect(
      matcher.applying(to: "we will mark the date in June") == "we will mark the date in June")
    #expect(matcher.applying(to: "she may come in May") == "she may come in May")
    #expect(matcher.applying(to: "we will check with him") == "we will check with him")
    #expect(matcher.applying(to: "i will chin up") == "i will chin up")
    #expect(matcher.applying(to: "I can't, don't, we'll") == "I can't, don't, we'll")

    let shantMatcher = NearbyNameMatcher(names: ["Shant"], ordinaryWords: words)
    #expect(shantMatcher.applying(to: "I shan’t be late") == "I shan’t be late")
  }

  @Test("Handles punctuation wrappers, standalone separators, and interior marks safely")
  func handlesPunctuationAndSeparatorsSafely() throws {
    let words = try #require(ordinaryWords)
    let wrapped = NearbyNames.pick(
      from: [
        "(Ananya Rao), “Priyanka”, \"Jean-Luc Picard\", [Siobhan], Priyanka/Siobhan, Will Chen / Caoimhe - Niamh"
      ],
      ordinaryWords: words)
    #expect(wrapped.contains("Ananya Rao"))
    #expect(wrapped.contains("Priyanka"))
    #expect(wrapped.contains("Jean-Luc Picard"))
    #expect(wrapped.contains("Siobhan"))
    #expect(wrapped.contains("Will Chen"))
    #expect(wrapped.contains("Caoimhe"))
    #expect(wrapped.contains("Niamh"))
    #expect(!wrapped.contains("Priyanka Siobhan"))
    #expect(!wrapped.contains("Chen Caoimhe"))
    #expect(!wrapped.contains("Caoimhe Niamh"))

    let contractionsBox = NearbyNames.pick(
      from: ["Can't wait for Priyanka. Don't forget. We'll go."],
      ordinaryWords: words)
    #expect(contractionsBox == ["Priyanka"])

    let matcher = NearbyNameMatcher(
      names: ["Ananya Rao", "Will Chen", "NodeJS"], ordinaryWords: words)
    #expect(matcher.applying(to: "ananya / row") == "ananya / row")
    #expect(matcher.applying(to: "Will - shin") == "Will - shin")
    #expect(matcher.applying(to: "ananya \u{2014} row") == "ananya \u{2014} row")
    #expect(matcher.applying(to: "We use Node.js") == "We use Node.js")
  }

  @Test("Preserves exact case-sensitive spans, digits, and per-token diacritics")
  func preservesExactSpansDigitsAndDiacritics() throws {
    let words = try #require(ordinaryWords)
    let matcher = NearbyNameMatcher(
      names: ["Ananya Rao", "Ananya Row", "IPv6", "Renee Chen", "Jose Garcia"],
      ordinaryWords: words)

    #expect(matcher.applying(to: "Ask Ananya Rao") == "Ask Ananya Rao")
    #expect(matcher.applying(to: "Ask ananya rao") == "Ask Ananya Rao")
    #expect(matcher.applying(to: "Keep IPv4 enabled") == "Keep IPv4 enabled")
    #expect(matcher.applying(to: "ask Renée Chen") == "ask Renée Chen")
    #expect(matcher.applying(to: "ask José García") == "ask José García")

    let jeanLucMatcher = NearbyNameMatcher(
      names: ["Jean-Luc", "Jean Luc"], ordinaryWords: words)
    #expect(jeanLucMatcher.applying(to: "Ask Jean-Luc") == "Ask Jean-Luc")
  }

  @Test("Enforces macos-5772 saved-name precedence in conflictsWithSaved and matcher")
  func honorsSavedNamePrecedence() throws {
    let words = try #require(ordinaryWords)

    // Same target in different case or lacking accents must NOT block visible spelling fixes.
    #expect(!NearbyFileNames.conflictsWithSaved("Caoimhe", savedWords: ["caoimhe"]))
    #expect(!NearbyFileNames.conflictsWithSaved("Renée", savedWords: ["Renee"]))
    #expect(!NearbyFileNames.conflictsWithSaved("José Núñez", savedWords: ["Jose Núñez"]))
    #expect(!NearbyFileNames.conflictsWithSaved("Ananya Rao", savedWords: ["Ananya"]))
    #expect(!NearbyFileNames.conflictsWithSaved("Ananya", savedWords: ["Ananya Rao"]))
    #expect(!NearbyFileNames.conflictsWithSaved("O'Brien", savedWords: ["O'Brien"]))

    // User-saved diacritics, boundary choices, and different sound-alikes stay protected.
    #expect(NearbyFileNames.conflictsWithSaved("Renee", savedWords: ["Renée"]))
    #expect(NearbyFileNames.conflictsWithSaved("Jose Núñez", savedWords: ["José Núñez"]))
    #expect(NearbyFileNames.conflictsWithSaved("SessionStore", savedWords: ["Session Store"]))
    #expect(NearbyFileNames.conflictsWithSaved("Jean-Luc", savedWords: ["Jean Luc"]))
    #expect(NearbyFileNames.conflictsWithSaved("O'Bryan", savedWords: ["O'Brien"]))
    #expect(NearbyFileNames.conflictsWithSaved("Keller", savedWords: ["Kellar"]))
    #expect(NearbyFileNames.conflictsWithSaved("Kellar", savedWords: ["Brian Keller"]))
    #expect(!NearbyFileNames.conflictsWithSaved("Keller", savedWords: ["Brian Keller"]))

    let matcher = NearbyNameMatcher(
      names: [
        "Caoimhe", "Renée", "Ananya Rao", "Ananya", "Rao", "O'Brien", "O'Bryan", "Jean-Luc",
        "José Núñez", "Jose Núñez",
      ],
      ordinaryWords: words)

    #expect(matcher.applying(to: "ask keeva", savedWords: ["caoimhe"]) == "ask Caoimhe")
    #expect(matcher.applying(to: "ask renee", savedWords: ["Renee"]) == "ask Renée")
    #expect(matcher.applying(to: "ask ananya row", savedWords: ["Ananya"]) == "ask Ananya Rao")
    #expect(
      matcher.applying(to: "ask ananya ray", savedWords: ["Ananya Ray"]) == "ask ananya ray")
    #expect(
      matcher.applying(to: "ask Ananya Ray and ananya row", savedWords: ["Ananya Ray"])
        == "ask Ananya Ray and Ananya Rao")
    #expect(matcher.applying(to: "ask o'brian", savedWords: ["O'Brien"]) == "ask O'Brien")
    #expect(matcher.applying(to: "ask Jean Luc", savedWords: ["Jean Luc"]) == "ask Jean Luc")
    #expect(
      matcher.applying(to: "ask jose nunez", savedWords: ["José Núñez"]) == "ask José Núñez")
    let accentedMatcher = NearbyNameMatcher(names: ["Jose Núñez"], ordinaryWords: words)
    #expect(
      accentedMatcher.applying(to: "ask josé núñez", savedWords: ["José Núñez"])
        == "ask josé núñez")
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
