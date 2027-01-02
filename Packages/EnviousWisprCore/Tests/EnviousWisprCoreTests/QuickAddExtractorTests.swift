import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("QuickAddExtractor")
struct QuickAddExtractorTests {
  @Test("Extracts diff corrections and pairs spoken mishearings")
  func extractsDiffCorrections() {
    let candidates = QuickAddExtractor.extract(
      heard: "I met shivon at post hog yesterday",
      current: "I met Siobhan at PostHog yesterday"
    )

    #expect(
      candidates == [
        QuickAddCandidate(word: "Siobhan", heardAs: ["shivon"]),
        QuickAddCandidate(word: "PostHog", heardAs: ["post hog"]),
      ]
    )
  }

  @Test("Extracts casing fixes such as posthog to PostHog without self-alias")
  func extractsCasingFixes() {
    let candidates = QuickAddExtractor.extract(
      heard: "Track events with posthog and enviouswispr",
      current: "Track events with PostHog and EnviousWispr"
    )

    #expect(
      candidates == [
        QuickAddCandidate(word: "PostHog", heardAs: []),
        QuickAddCandidate(word: "EnviousWispr", heardAs: []),
      ]
    )
  }

  @Test("Upgrades canonical word casing when a later occurrence has a higher-priority tier")
  func upgradesCanonicalWordOnTierUpgrade() {
    let candidates = QuickAddExtractor.extract(
      heard: nil,
      current: "use posthog and PostHog"
    )

    #expect(candidates == [QuickAddCandidate(word: "PostHog", heardAs: [])])
  }

  @Test("Rejects all-caps ordinary English words while keeping genuine non-ordinary acronyms")
  func filtersAllCapsOrdinaryWords() {
    let candidates = QuickAddExtractor.extract(
      heard: nil,
      current: "SQL API NASA UI AI IT US OK HELLO WORLD URGENT DO NOT"
    )
    let words = candidates.map(\.word)

    #expect(words == ["SQL", "API", "NASA", "UI"])
    #expect(!words.contains("HELLO"))
    #expect(!words.contains("WORLD"))
    #expect(!words.contains("URGENT"))
    #expect(!words.contains("DO"))
    #expect(!words.contains("NOT"))
    #expect(!words.contains("IT"))
    #expect(!words.contains("US"))
    #expect(!words.contains("OK"))
  }

  @Test("Suppresses fallback component tokens covered by multi-word matches or saved records")
  func suppressesCoveredMultiWordComponents() {
    let diffMatched = QuickAddExtractor.extract(
      heard: "Fly to sau powlo tomorrow",
      current: "Fly to S\u{00E3}o Paulo tomorrow"
    )
    #expect(diffMatched == [QuickAddCandidate(word: "S\u{00E3}o Paulo", heardAs: ["sau powlo"])])

    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let existing = [
      CustomWordRecord(word: "S\u{00E3}o Paulo", createdAt: now, updatedAt: now),
      CustomWordRecord(word: "Envious Wispr", createdAt: now, updatedAt: now),
    ]
    let fromExisting = QuickAddExtractor.extract(
      heard: nil,
      current: "Check S\u{00E3}o Paulo and Envious Wispr notes",
      existing: existing
    )
    #expect(fromExisting.isEmpty)
  }

  @Test("Suppresses existing aliases as standalone candidates and normalizes alias whitespace")
  func suppressesKnownAliasesAndNormalizesWhitespace() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let existing = [
      CustomWordRecord(
        word: "Siobhan",
        aliases: ["shivon"],
        createdAt: now,
        updatedAt: now
      ),
      CustomWordRecord(
        word: "PostHog",
        aliases: ["post  hog"],
        createdAt: now,
        updatedAt: now
      ),
    ]

    let knownAliasAsStandalone = QuickAddExtractor.extract(
      heard: nil,
      current: "Call shivon later",
      existing: existing
    )
    #expect(knownAliasAsStandalone.isEmpty)

    let normalizedAliasDuplicate = QuickAddExtractor.extract(
      heard: "Track post hog events",
      current: "Track PostHog events",
      existing: existing
    )
    #expect(normalizedAliasDuplicate.isEmpty)
  }

  @Test("Splits tokens on commas, slashes, and dashes while suppressing URLs and domains")
  func splitsPunctuationSeparatorsAndSkipsURLs() {
    let candidates = QuickAddExtractor.extract(
      heard: nil,
      current:
        "Visit https://api.posthog.com/v1 or enviouswispr.com for PostHog,Kubernetes\u{2014}Siobhan\u{2013}Niamh/Mixpanel"
    )

    #expect(
      candidates == [
        QuickAddCandidate(word: "PostHog", heardAs: []),
        QuickAddCandidate(word: "Kubernetes", heardAs: []),
        QuickAddCandidate(word: "Siobhan", heardAs: []),
        QuickAddCandidate(word: "Niamh", heardAs: []),
        QuickAddCandidate(word: "Mixpanel", heardAs: []),
      ]
    )
  }

  @Test("Strips outer punctuation, possessives, and collapses whitespace")
  func stripsPunctuationAndCollapsesWhitespace() {
    let candidates = QuickAddExtractor.extract(
      heard: nil,
      current: "  (Siobhan's)   \"PostHog,\"  and  Kubernetes!  "
    )

    #expect(
      candidates == [
        QuickAddCandidate(word: "PostHog", heardAs: []),
        QuickAddCandidate(word: "Siobhan", heardAs: []),
        QuickAddCandidate(word: "Kubernetes", heardAs: []),
      ]
    )
  }

  @Test("Falls back to camelCase and non-ordinary tokens when heard is nil or identical")
  func fallbackExtractionSkipsNoise() {
    let identical = QuickAddExtractor.extract(
      heard: "Check k8s, SQL, 42, a, and Monday with Siobhan.",
      current: "Check k8s, SQL, 42, a, and Monday with Siobhan."
    )

    #expect(
      identical == [
        QuickAddCandidate(word: "k8s", heardAs: []),
        QuickAddCandidate(word: "SQL", heardAs: []),
        QuickAddCandidate(word: "Siobhan", heardAs: []),
      ]
    )

    let empty = QuickAddExtractor.extract(heard: nil, current: "   \n\t  ")
    #expect(empty.isEmpty)

    let ordinaryOnly = QuickAddExtractor.extract(
      heard: "Today is Monday and I have 3 apples.",
      current: "Today is Monday and I have 3 apples."
    )
    #expect(ordinaryOnly.isEmpty)
  }

  @Test("Suppresses candidates whose word and aliases already exist in dictionary")
  func suppressesDuplicatesWhileAllowingNewAliases() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let existing = [
      CustomWordRecord(
        word: "Siobhan",
        aliases: ["shivon"],
        createdAt: now,
        updatedAt: now
      ),
      CustomWordRecord(
        word: "PostHog",
        aliases: ["post hog"],
        createdAt: now,
        updatedAt: now
      ),
    ]

    let duplicateResult = QuickAddExtractor.extract(
      heard: "I met shivon at post hog",
      current: "I met Siobhan at PostHog",
      existing: existing
    )
    #expect(duplicateResult.isEmpty)

    let newAliasResult = QuickAddExtractor.extract(
      heard: "I met shivonne at post hog",
      current: "I met Siobhan at PostHog",
      existing: existing
    )
    #expect(
      newAliasResult == [
        QuickAddCandidate(word: "Siobhan", heardAs: ["shivonne"])
      ]
    )
  }
}
