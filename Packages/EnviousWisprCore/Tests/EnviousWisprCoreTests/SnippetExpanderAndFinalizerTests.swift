import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("SnippetExpander & SnippetFinalizer")
struct SnippetExpanderAndFinalizerTests {
  private let frozenValues = SnippetDynamicValues(
    now: Date(timeIntervalSinceReferenceDate: 810_000_000),
    locale: Locale(identifier: "en_US"),
    timeZone: TimeZone(secondsFromGMT: 0) ?? .gmt
  )

  private func sequentialExpander() -> SnippetExpander {
    let lock = NSLock()
    let counter = UnsafeCounter()
    return SnippetExpander {
      lock.withLock {
        let next = counter.next()
        return String(format: "EWSNIP%032d", next)
      }
    }
  }

  @Test("Empty or blank-keyword vocabulary skips expansion cleanly")
  func disabledVocabularyIsNoOp() {
    let expander = sequentialExpander()
    let outcome = expander.expand(
      "backslash my email",
      using: SnippetVocabulary(snippets: SnippetStarters.all(), keyword: "   "),
      values: frozenValues
    )
    #expect(outcome.didFire == false)
    #expect(outcome.text == "backslash my email")
    #expect(outcome.records.isEmpty)
    #expect(outcome.containsOnlySnippets == false)
  }

  @Test("Longest match wins, misses keep keyword verbatim, and original spacing survives")
  func matchingLongestAndSpacing() {
    let email = Snippet(trigger: "my email", expansion: "short@example.com")
    let emailWork = Snippet(trigger: "my email address", expansion: "work@example.com")
    let vocab = SnippetVocabulary(snippets: [email, emailWork], keyword: "backslash")
    let expander = sequentialExpander()

    let input = "  Look at backslash users then\n\tbackslash   MY EMAIL ADDRESS  tomorrow. "
    let outcome = expander.expand(input, using: vocab, values: frozenValues)

    #expect(outcome.records.count == 1)
    #expect(outcome.containsOnlySnippets == false)
    let sentinel = outcome.records[0].sentinel
    #expect(outcome.text == "  Look at backslash users then\n\t\(sentinel)  tomorrow. ")

    let finalized = SnippetFinalizer.resolve(
      deterministicText: outcome.text,
      polishedText: nil,
      records: outcome.records
    )
    #expect(
      finalized.finalText == "  Look at backslash users then\n\twork@example.com  tomorrow. "
    )
  }

  @Test("Sentence boundaries prevent matches spanning keyword or interior trigger words")
  func sentenceBoundaryGuards() {
    let vocab = SnippetVocabulary(snippets: SnippetStarters.all(), keyword: "backslash")
    let expander = sequentialExpander()

    for blocked in [
      "backslash. my email",
      "backslash.\" my email",
      "backslash my. email",
      "backslash my.) email",
    ] {
      let outcome = expander.expand(blocked, using: vocab, values: frozenValues)
      #expect(outcome.didFire == false, "Unexpected match in: \(blocked)")
    }
  }

  @Test("Restores leading punctuation from both tokens and obeys sentence-ending suppression rules")
  func punctuationRestorationAndSuppression() {
    let email = Snippet(trigger: "my email", expansion: "john.doe@example.com")
    let canned = Snippet(trigger: "canned", expansion: "All done.")
    let expander = sequentialExpander()
    let vocab = SnippetVocabulary(snippets: [email, canned], keyword: "backslash")

    // Whole-dictation email loses recognizer full stop; keeps quote from either token.
    let solo = expander.expand("\"backslash my email.\"", using: vocab, values: frozenValues)
    #expect(solo.containsOnlySnippets)
    #expect(solo.records[0].suppressFollowingSentenceEnding)
    #expect(
      SnippetFinalizer.resolve(
        deterministicText: solo.text, polishedText: nil, records: solo.records
      ).finalText == "\"john.doe@example.com\""
    )

    // Opening quote on first trigger token is preserved too.
    let quotedSecond = expander.expand(
      "Write to backslash \"my email\", please.", using: vocab, values: frozenValues
    )
    #expect(quotedSecond.containsOnlySnippets == false)
    #expect(quotedSecond.records[0].suppressFollowingSentenceEnding == false)
    #expect(
      SnippetFinalizer.resolve(
        deterministicText: quotedSecond.text, polishedText: nil, records: quotedSecond.records
      ).finalText == "Write to \"john.doe@example.com\", please."
    )

    // Mixed dictation: period after email stays (user's sentence), period after ended reply is suppressed.
    let mixed = expander.expand(
      "Email backslash my email. Also backslash canned.", using: vocab, values: frozenValues
    )
    #expect(mixed.records.count == 2)
    #expect(mixed.records[0].suppressFollowingSentenceEnding == false)
    #expect(mixed.records[1].suppressFollowingSentenceEnding)
    #expect(
      SnippetFinalizer.resolve(
        deterministicText: mixed.text, polishedText: nil, records: mixed.records
      ).finalText == "Email john.doe@example.com. Also All done."
    )
  }

  @Test(
    "Sequential snippet-only takes mark containsOnlySnippets true without suppressing mid-take email punctuation"
  )
  func backToBackSnippets() {
    let vocab = SnippetVocabulary(snippets: SnippetStarters.all(), keyword: "backslash")
    let expander = sequentialExpander()
    let outcome = expander.expand(
      "backslash my email. backslash my signature",
      using: vocab,
      values: frozenValues
    )
    #expect(outcome.records.count == 2)
    #expect(outcome.records[0].suppressFollowingSentenceEnding == false)
    #expect(outcome.containsOnlySnippets)
  }

  @Test("CJK and Arabic sentence punctuation triggers cleanly and enforces boundaries")
  func cjkAndArabicPunctuation() {
    let email = Snippet(trigger: "my email", expansion: "john.doe@example.com")
    let address = Snippet(trigger: "office address", expansion: "420 Pine Street.")
    let vocab = SnippetVocabulary(snippets: [email, address], keyword: "backslash")
    let expander = sequentialExpander()

    func expanded(_ heard: String) -> String {
      let outcome = expander.expand(heard, using: vocab, values: frozenValues)
      return SnippetFinalizer.resolve(
        deterministicText: outcome.text, polishedText: nil, records: outcome.records
      ).finalText
    }

    #expect(expanded("backslash my email。") == "john.doe@example.com")
    #expect(expanded("明日の会議は backslash my email。") == "明日の会議は john.doe@example.com。")
    #expect(expanded("明日の会議は backslash office address。") == "明日の会議は 420 Pine Street.")
    #expect(expanded("backslash my email！") == "john.doe@example.com")
    #expect(expanded("backslash my email？") == "john.doe@example.com")
    #expect(expanded("backslash my email؟") == "john.doe@example.com")
    #expect(expanded("backslash my email、 お願いします") == "john.doe@example.com、 お願いします")
    #expect(expanded("backslash my。 email") == "backslash my。 email")
  }

  @Test("Collision checks reject sentinels already in transcript, expansions, or prior mints")
  func sentinelCollisionAvoidance() {
    let attempts = UnsafeCounter()
    let fixedToken = "EWSNIP00000000000000000000000000000001"
    let secondToken = "EWSNIP00000000000000000000000000000002"
    let expander = SnippetExpander {
      attempts.next() == 1 ? fixedToken : secondToken
    }

    let collidingExpansion = Snippet(trigger: "one", expansion: "contains \(fixedToken)")
    let vocab = SnippetVocabulary(snippets: [collidingExpansion], keyword: "backslash")
    let outcome = expander.expand("backslash one", using: vocab, values: frozenValues)
    #expect(outcome.records[0].sentinel == secondToken)

    // Exhaustion falls back to EWSNIPfallback<N>.
    let degenerate = SnippetExpander { fixedToken }
    let alwaysCollides = Snippet(trigger: "two", expansion: "text \(fixedToken)")
    let fallbackOutcome = degenerate.expand(
      "before \(fixedToken) backslash two",
      using: SnippetVocabulary(snippets: [alwaysCollides], keyword: "backslash"),
      values: frozenValues
    )
    #expect(fallbackOutcome.records[0].sentinel == "EWSNIPfallback0")
  }

  @Test(
    "SnippetFinalizer rejects missing, duplicated, mutated, or swapped sentinels and strips post-polish endings"
  )
  func finalizerInvariant() {
    let recA = SnippetExpansionRecord(
      sentinel: "EWSNIP00000000000000000000000000000001",
      expansion: "Warehouse A",
      suppressFollowingSentenceEnding: true
    )
    let recB = SnippetExpansionRecord(
      sentinel: "EWSNIP00000000000000000000000000000002",
      expansion: "Customer B",
      suppressFollowingSentenceEnding: false
    )
    let det = "Ship from \(recA.sentinel) to \(recB.sentinel)."

    // Valid ordered polish keeping both sentinels + strips sentence stop behind closing quote on recA.
    let valid = SnippetFinalizer.resolve(
      deterministicText: det,
      polishedText: "Ship from \"\(recA.sentinel).\" to \(recB.sentinel).",
      records: [recA, recB]
    )
    #expect(valid.rejectedPolish == false)
    #expect(valid.finalText == "Ship from \"Warehouse A\" to Customer B.")

    // Reordered / swapped placeholders MUST be rejected (Codex Plan Review P2).
    let swapped = SnippetFinalizer.resolve(
      deterministicText: det,
      polishedText: "Ship from \(recB.sentinel) to \(recA.sentinel).",
      records: [recA, recB]
    )
    #expect(swapped.rejectedPolish)
    #expect(swapped.polishedText == nil)
    #expect(swapped.finalText == "Ship from Warehouse A to Customer B.")

    // Duplicated or missing sentinel MUST be rejected.
    let duplicated = SnippetFinalizer.resolve(
      deterministicText: det,
      polishedText: "\(recA.sentinel) \(recA.sentinel) \(recB.sentinel)",
      records: [recA, recB]
    )
    #expect(duplicated.rejectedPolish)

    let dropped = SnippetFinalizer.resolve(
      deterministicText: det,
      polishedText: "Ship from Warehouse to \(recB.sentinel).",
      records: [recA, recB]
    )
    #expect(dropped.rejectedPolish)
    #expect(dropped.snippets == SnippetPresence(any: true, atStart: false, atEnd: false))
    #expect(dropped.finalText == "Ship from Warehouse A to Customer B.")
  }

  @Test(
    "Case 6b & 6e: omitted sentinel allowed ONLY when SpokenTakeBack explains the cut and remaining stay in order"
  )
  func takeBackOmissionAndStrictRejections() {
    let s1 = "EWSNIP00000000000000000000000000000001"
    let s2 = "EWSNIP00000000000000000000000000000002"
    let rec1 = SnippetExpansionRecord(sentinel: s1, expansion: "alex.rivera@example.com")
    let rec2 = SnippetExpansionRecord(sentinel: s2, expansion: "Thanks,\nAlex Rivera")

    // Case 6b: single snippet taken back ("Call Maya instead.") -> accepts omission, snippets == .none.
    let singleTakenBack = SnippetFinalizer.resolve(
      deterministicText: "Send it to \(s1), never mind, call Maya instead.",
      polishedText: "Call Maya instead.",
      records: [rec1]
    )
    #expect(singleTakenBack.rejectedPolish == false)
    #expect(singleTakenBack.snippets == .none)
    #expect(singleTakenBack.finalText == "Call Maya instead.")

    // Case 6b + Casual mode: transformBeforeUnmasking still runs when no sentinels remain.
    var casualBefore = ""
    var casualAfter = ""
    let casualTakenBack = SnippetFinalizer.resolve(
      deterministicText: "Send it to \(s1), never mind, call Maya instead.",
      polishedText: "Call Maya instead.",
      records: [rec1]
    ) { input in
      casualBefore = input
      casualAfter = CasualEnding.removingFinalFullStop(
        input, language: "en-US", spokenFinalFullStop: false)
      return casualAfter
    }
    #expect(casualTakenBack.rejectedPolish == false)
    #expect(casualTakenBack.snippets == .none)
    #expect(casualTakenBack.finalText == "Call Maya instead")
    #expect(
      CasualDelivery.between(before: casualBefore, after: casualAfter, casualMode: true)
        == CasualDelivery(leftOffMark: "."))

    // Sentence-ending snippet keeps its own period even in Casual mode and records nil leftOffMark.
    let signatureRec = SnippetExpansionRecord(
      sentinel: s1, expansion: "Best,\nAlex.", suppressFollowingSentenceEnding: true)
    var sigBefore = ""
    var sigAfter = ""
    let signatureCasual = SnippetFinalizer.resolve(
      deterministicText: "Hi \(s1).",
      polishedText: nil,
      records: [signatureRec]
    ) { input in
      sigBefore = input
      sigAfter = CasualEnding.removingFinalFullStop(
        input, language: "en-US", spokenFinalFullStop: false)
      return sigAfter
    }
    #expect(signatureCasual.finalText == "Hi Best,\nAlex.")
    #expect(signatureCasual.snippets == SnippetPresence(any: true, atStart: false, atEnd: true))
    #expect(
      CasualDelivery.between(before: sigBefore, after: sigAfter, casualMode: true)
        == CasualDelivery(leftOffMark: nil))

    // Case 6e: first snippet taken back, second kept in order -> accepts omission, expands remaining.
    let firstTakenBack = SnippetFinalizer.resolve(
      deterministicText: "Send it to \(s1), never mind, send it to \(s2).",
      polishedText: "Send it to \(s2).",
      records: [rec1, rec2]
    )
    #expect(firstTakenBack.rejectedPolish == false)
    #expect(firstTakenBack.snippets == SnippetPresence(any: true, atStart: false, atEnd: false))
    #expect(firstTakenBack.finalText == "Send it to Thanks,\nAlex Rivera.")

    // Edge matrix: start-only, end-only (sentence-ending snippet), and whole-dictation snippet.
    let recAddr = SnippetExpansionRecord(
      sentinel: s1, expansion: "420 Pine Street, Suite 3B.", suppressFollowingSentenceEnding: true)
    let startOnly = SnippetFinalizer.resolve(
      deterministicText: "\(s1) is next.",
      polishedText: nil,
      records: [rec1]
    )
    #expect(startOnly.snippets == SnippetPresence(any: true, atStart: true, atEnd: false))

    let endWithSuppressedStop = SnippetFinalizer.resolve(
      deterministicText: "Meet at \(s1).",
      polishedText: nil,
      records: [recAddr]
    )
    #expect(
      endWithSuppressedStop.snippets == SnippetPresence(any: true, atStart: false, atEnd: true))
    #expect(endWithSuppressedStop.finalText == "Meet at 420 Pine Street, Suite 3B.")

    // Missing sentinel WITHOUT take-back cue -> MUST reject and restore snippet.
    let droppedWithoutCue = SnippetFinalizer.resolve(
      deterministicText: "Send it to \(s1) and call Maya instead.",
      polishedText: "Call Maya instead.",
      records: [rec1]
    )
    #expect(droppedWithoutCue.rejectedPolish)
    #expect(droppedWithoutCue.snippets.any)
    #expect(
      droppedWithoutCue.finalText == "Send it to alex.rivera@example.com and call Maya instead.")

    // Doubled remaining sentinel WITH take-back cue -> MUST reject.
    let doubledWithCue = SnippetFinalizer.resolve(
      deterministicText: "Send it to \(s1), never mind, send it to \(s2).",
      polishedText: "Send it to \(s2) \(s2).",
      records: [rec1, rec2]
    )
    #expect(doubledWithCue.rejectedPolish)
    #expect(doubledWithCue.snippets.any)

    // Reordered sentinels WITH take-back cue -> MUST reject.
    let reorderedWithCue = SnippetFinalizer.resolve(
      deterministicText: "Note, never mind, send \(s1) and \(s2).",
      polishedText: "Send \(s2) and \(s1).",
      records: [rec1, rec2]
    )
    #expect(reorderedWithCue.rejectedPolish)

    // Earlier sentence snippet dropped even though later sentence has a valid take-back -> MUST reject.
    let earlierDropped = SnippetFinalizer.resolve(
      deterministicText: "Email \(s1). Text Sam, never mind, text Maya.",
      polishedText: "Text Maya.",
      records: [rec1]
    )
    #expect(earlierDropped.rejectedPolish)
    #expect(
      earlierDropped.finalText == "Email alex.rivera@example.com. Text Sam, never mind, text Maya.")
  }

  @Test(
    "Adversarial round-trip through TextCleanup.clean preserves EWSNIP sentinels across languages")
  func adversarialTextCleanupPreservation() {
    let sentinels = [
      "EWSNIP0a1b2c3d4e5f67890123456789abcdef",
      "EWSNIPdeadbeefcafe00112233445566778891",
    ]
    let records = [
      SnippetExpansionRecord(sentinel: sentinels[0], expansion: "john.doe@example.com"),
      SnippetExpansionRecord(
        sentinel: sentinels[1],
        expansion: "Thanks,\nJohn Doe",
        suppressFollowingSentenceEnding: true
      ),
    ]
    let customWords = [
      CustomWordEntry(word: "EWSNIP", aliases: ["ewsnip"]),
      CustomWordEntry(word: "EnviousWispr", aliases: ["envious wispr"]),
    ]

    let cases: [(String, TextCleanupOptions, String)] = [
      (
        "en normalize+punct",
        TextCleanupOptions(
          language: "en-US", removeFillers: true, spokenPunctuation: true, normalizeText: true),
        "um send envious wispr to \(sentinels[0]) period then uh \(sentinels[1])."
      ),
      (
        "de spoken punctuation",
        TextCleanupOptions(
          language: "de-DE", removeFillers: true, spokenPunctuation: true, normalizeText: true),
        "Bitte \(sentinels[0]) Diktiere Punkt \(sentinels[1])"
      ),
      (
        "fr spoken punctuation",
        TextCleanupOptions(
          language: "fr-FR", removeFillers: true, spokenPunctuation: true, normalizeText: true),
        "Ecris \(sentinels[0]) Place virgule \(sentinels[1])"
      ),
      (
        "ja normalize",
        TextCleanupOptions(
          language: "ja-JP", removeFillers: true, spokenPunctuation: true, normalizeText: true),
        "\(sentinels[0]) お願いします \(sentinels[1])"
      ),
    ]

    for (label, options, input) in cases {
      let cleaned = TextCleanup(dictionary: customWords, options: options).clean(input)
      let result = SnippetFinalizer.resolve(
        deterministicText: cleaned,
        polishedText: cleaned,
        records: records
      )
      #expect(
        result.rejectedPolish == false,
        "Sentinel corrupted in \(label): \(cleaned)"
      )
      #expect(result.finalText.contains("john.doe@example.com"), "Missing email in \(label)")
      #expect(result.finalText.contains("Thanks,\nJohn Doe"), "Missing signature in \(label)")
    }
  }
}

private final class UnsafeCounter: @unchecked Sendable {
  private var value = 0
  func next() -> Int {
    value += 1
    return value
  }
}
