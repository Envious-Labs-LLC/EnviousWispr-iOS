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
