import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("EmptyOutputFloor & NearbyWriting Preservation")
struct EmptyOutputFloorTests {
  // MARK: - Explicit unmapped language check

  @Test(
    "isExplicitUnmappedLanguage: true only for non-empty unmapped identifiers",
    arguments: [
      (nil as String?, false),
      ("", false),
      ("   \n", false),
      ("en", false),
      ("en-US", false),
      ("de_DE", false),
      ("pt-BR", false),
      ("zh-Hans", false),
      ("nb-NO", false),
      ("und", true),
      ("klingon", true),
      ("unknown-lang", true),
    ])
  func explicitUnmappedLanguage(language: String?, expected: Bool) {
    #expect(EmptyOutputFloor.isExplicitUnmappedLanguage(language) == expected)
  }

  // MARK: - Lexical classifier (decision.macos.empty-floor-no-fillers)

  @Test(
    "hasLexicalContentAfterRemovingFillers: bare fillers and marks return false, real words and digits return true",
    arguments: [
      ("um uh", false),
      ("hmm", false),
      ("uh", false),
      ("um", false),
      ("mm", false),
      ("um, uh.", false),
      ("hmm...", false),
      (", , ...", false),
      ("", false),
      ("   \n", false),
      ("um OK", true),
      ("uh 42", true),
      ("uh 1988", true),
      ("ER", true),
      ("UM", true),
      ("5 mm", true),
      ("OK", true),
      ("hello there", true),
    ])
  func lexicalClassifier(input: String, expected: Bool) {
    #expect(
      EmptyOutputFloor.hasLexicalContentAfterRemovingFillers(input, language: nil) == expected)
  }

  @Test("hasLexicalContentAfterRemovingFillers preserves language-protected tokens")
  func lexicalClassifierLanguageProtectedTokens() {
    #expect(
      EmptyOutputFloor.hasLexicalContentAfterRemovingFillers("er", language: "de") == true)
    #expect(
      EmptyOutputFloor.hasLexicalContentAfterRemovingFillers("um", language: "de") == true)
    #expect(
      EmptyOutputFloor.hasLexicalContentAfterRemovingFillers("er", language: "nl") == true)
    #expect(
      EmptyOutputFloor.hasLexicalContentAfterRemovingFillers("um", language: "pt") == true)

    #expect(
      EmptyOutputFloor.hasLexicalContentAfterRemovingFillers("er", language: "fr") == false)
    #expect(
      EmptyOutputFloor.hasLexicalContentAfterRemovingFillers("um", language: "fr") == false)
    #expect(
      EmptyOutputFloor.hasLexicalContentAfterRemovingFillers("er", language: nil) == false)
    #expect(
      EmptyOutputFloor.hasLexicalContentAfterRemovingFillers(
        "er", language: nil, englishVetoed: true) == true)
  }

  // MARK: - Recovery floor priority & bare-filler rejection

  @Test(
    "recover: prefers candidate, then deterministicFallback, then lexical rawASR, else empty",
    arguments: [
      ("  kept  \n", "fallback", "raw", "  kept  \n"),
      ("", "hello there", "um uh", "hello there"),
      ("   \n", "  203  ", "two zero three", "203"),
      ("", "", "hello", "hello"),
      ("   ", "   ", "  um OK  ", "um OK"),
      ("", "", "uh 42", "uh 42"),
      ("", "", "ER", "ER"),
      ("", "", "um uh", ""),
      ("", "", "hmm", ""),
      ("", "", ", , ,", ""),
      ("", "", "", ""),
    ])
  func recoverPriority(
    candidate: String, deterministicFallback: String, rawASR: String, expected: String
  ) {
    #expect(
      EmptyOutputFloor.recover(
        candidate: candidate,
        deterministicFallback: deterministicFallback,
        rawASR: rawASR,
        language: nil
      ) == expected)
  }

  @Test("recover protects German/Dutch/Portuguese tokens when language or veto applies")
  func recoverLanguageProtection() {
    #expect(
      EmptyOutputFloor.recover(
        candidate: "",
        deterministicFallback: "",
        rawASR: "Er",
        language: "de"
      ) == "Er")
    #expect(
      EmptyOutputFloor.recover(
        candidate: "",
        deterministicFallback: "",
        rawASR: "um",
        language: "pt"
      ) == "um")
    #expect(
      EmptyOutputFloor.recover(
        candidate: "",
        deterministicFallback: "",
        rawASR: "Er",
        language: nil
      ) == "")
    #expect(
      EmptyOutputFloor.recover(
        candidate: "",
        deterministicFallback: "",
        rawASR: "er",
        language: nil,
        englishVetoed: true
      ) == "er")
    // Unprotected fillers still drop even when englishVetoed is true.
    #expect(
      EmptyOutputFloor.recover(
        candidate: "",
        deterministicFallback: "",
        rawASR: "uh hmm",
        language: "und",
        englishVetoed: EmptyOutputFloor.isExplicitUnmappedLanguage("und")
      ) == "")
  }

  // MARK: - NearbyWriting preservation

  @Test("NearbyWriting preserves non-empty and whitespace-only inputs without blanking")
  func nearbyWritingPreservesInput() {
    let box = NearbyWriting.Surroundings(
      before: "Priyanka sent SessionStore.swift.",
      takesLetters: true
    )
    let english = Locale(identifier: "en_US")

    #expect(NearbyWriting.text("", in: box, locale: english) == "")
    #expect(NearbyWriting.text("   ", in: box, locale: english) == "   ")
    #expect(
      NearbyWriting.text(
        "Hi Sam, please check this. Thanks, Alex.",
        in: NearbyWriting.Surroundings(before: "", takesLetters: true),
        locale: english
      ) == "Hi Sam,\n\nPlease check this.\n\nThanks,\nAlex")
  }
}
