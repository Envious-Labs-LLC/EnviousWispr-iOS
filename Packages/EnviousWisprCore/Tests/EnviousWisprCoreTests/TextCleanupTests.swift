import Foundation
import Testing

@testable import EnviousWisprCore

extension TextCleanupSharedCacheTests {
  @Suite("TextCleanup Pipeline", .serialized)
  struct TextCleanupTests {
    private static let englishDefault = TextCleanupOptions(language: "en", spokenPunctuation: true)
    private static let englishFillersOnly = TextCleanupOptions(
      language: "en",
      removeFillers: true,
      spokenPunctuation: false,
      normalizeText: false
    )

    // MARK: - 1. Filler Removal

    @Test("Removes common fillers cleanly without double spaces or broken punctuation")
    func removesCommonFillersCleanly() {
      let cleanup = TextCleanup(options: Self.englishFillersOnly)

      #expect(cleanup.clean("um hello uhh world") == "hello world")
      #expect(cleanup.clean("I was, um, thinking hmm maybe mhm yes") == "I was, thinking maybe yes")
      #expect(cleanup.clean("er, I think so") == "I think so")
      #expect(cleanup.clean("mm, that's interesting") == "that's interesting")
      #expect(cleanup.clean("He said ah well.") == "He said well.")
      #expect(cleanup.clean("umm mmm uh") == "")
      #expect(cleanup.clean("give me 3 um copies") == "give me 3 copies")
      #expect(cleanup.clean("I need 5 uh more") == "I need 5 more")
    }

    @Test("Preserves measurement units mm and ah while stripping 3 um (#2728)")
    func preservesMeasurementUnitGuards() {
      let cleanup = TextCleanup(options: Self.englishFillersOnly)

      #expect(cleanup.clean("5 mm") == "5 mm")
      #expect(cleanup.clean("3 ah") == "3 ah")
      #expect(cleanup.clean("3 um") == "3")
      #expect(cleanup.clean("The gap is 5 mm.") == "The gap is 5 mm.")
      #expect(cleanup.clean("120 mm Hg") == "120 mm Hg")
      #expect(cleanup.clean("a 10 ah battery") == "a 10 ah battery")
      #expect(cleanup.clean("a 10-Ah pack") == "a 10-Ah pack")
      #expect(cleanup.clean("A 3-mm clearance") == "A 3-mm clearance")
      #expect(cleanup.clean("Um, the gap is 5 mm.") == "The gap is 5 mm.")
    }

    @Test("Keeps names written in capitals that are spelled like a filler")
    func keepsNamesInCapitals() {
      for options in [Self.englishFillersOnly, TextCleanupOptions(language: "en")] {
        let cleanup = TextCleanup(options: options)

        #expect(cleanup.clean("She went to the ER last night.") == "She went to the ER last night.")
        #expect(cleanup.clean("Take her to the ER, please.") == "Take her to the ER, please.")
        #expect(cleanup.clean("ER visits are up.") == "ER visits are up.")
        #expect(cleanup.clean("I studied at UM in Ann Arbor.") == "I studied at UM in Ann Arbor.")
        #expect(cleanup.clean("Um, he works in the ER.") == "He works in the ER.")
        #expect(cleanup.clean("Er, I think so.") == "I think so.")
        #expect(cleanup.clean("He was, Um, late.") == "He was, late.")
      }
    }

    @Test("Leaves no space behind an opening mark when a filler goes")
    func leavesNoSpaceBehindAnOpeningMark() {
      let cleanup = TextCleanup(options: Self.englishFillersOnly)

      #expect(cleanup.clean("\"Um, I think so,\" she said.") == "\"I think so,\" she said.")
      #expect(cleanup.clean("He said (uh, maybe) no.") == "He said (maybe) no.")
      #expect(cleanup.clean("He said \"no\" um twice.") == "He said \"no\" twice.")

      let spanish = TextCleanup(options: TextCleanupOptions(language: "es"))
      #expect(spanish.clean("Vamos. ¡Ah, qué bien!") == "Vamos. ¡Qué bien!")
    }

    @Test("Hands the capital of a filler that began a sentence to the next word")
    func handsOnTheCapitalOfAFiller() {
      let spanish = TextCleanup(options: TextCleanupOptions(language: "es"))
      #expect(spanish.clean("Vamos. Ah, claro que sí.") == "Vamos. Claro que sí.")
      #expect(spanish.clean("¿Vienes? Hmm, um, no sé.") == "¿Vienes? No sé.")

      let english = TextCleanup(options: Self.englishFillersOnly)
      #expect(english.clean("We left. Um, then it rained.") == "We left. Then it rained.")
      #expect(english.clean("We left. Um, iPhone sales rose.") == "We left. iPhone sales rose.")
      #expect(english.clean("We left at 5 p.m. um and slept.") == "We left at 5 p.m. and slept.")

      let withNumbers = TextCleanup(options: TextCleanupOptions(language: "en"))
      #expect(
        withNumbers.clean("We need more. Um, a hundred should do.")
          == "We need more. 100 should do.")
      #expect(withNumbers.clean("We left. Um, then it rained.") == "We left. Then it rained.")
    }

    @Test("Protects custom dictionary tokens from filler removal")
    func protectsCustomDictionaryTokensFromFillerRemoval() {
      let cleanup = TextCleanup(
        dictionary: [
          CustomWordEntry(word: "Um"),
          CustomWordEntry(word: "Er"),
        ],
        options: Self.englishFillersOnly
      )

      #expect(cleanup.clean("Um and uh Er arrived") == "Um and Er arrived")
    }

    @Test("Respects options.removeFillers == false and language-protected filler tokens")
    func respectsRemoveFillersToggleAndLanguageProtection() {
      let disabled = TextCleanup(
        options: TextCleanupOptions(
          language: "en",
          removeFillers: false,
          spokenPunctuation: false,
          normalizeText: false
        )
      )
      #expect(disabled.clean("um hello uh world") == "um hello uh world")

      let german = TextCleanup(
        options: TextCleanupOptions(
          language: "de",
          removeFillers: true,
          spokenPunctuation: false,
          normalizeText: false
        )
      )
      #expect(
        german.clean("Wir treffen uns um drei Uhr er kommt auch")
          == "Wir treffen uns um drei Uhr er kommt auch")
      #expect(german.clean("Ah, ich glaube er kommt") == "Ich glaube er kommt")

      let portuguese = TextCleanup(
        options: TextCleanupOptions(
          language: "pt",
          removeFillers: true,
          spokenPunctuation: false,
          normalizeText: false
        )
      )
      #expect(portuguese.clean("Comprei um carro novo") == "Comprei um carro novo")
    }

    // MARK: - 2. Spoken Punctuation, Symbols & Prose Guards

    @Test("Converts spoken punctuation marks, breaks, and quotes")
    func convertsSpokenPunctuationAndBreaks() {
      let cleanup = TextCleanup(options: Self.englishDefault)

      #expect(cleanup.clean("hello comma world period") == "hello, world.")
      #expect(cleanup.clean("really question mark yes exclamation point") == "really? Yes!")
      #expect(cleanup.clean("first line new line second line") == "first line\nsecond line")
      #expect(cleanup.clean("first para new paragraph second para") == "first para\n\nsecond para")
      #expect(cleanup.clean("she said open quote hello close quote") == "she said \"hello\"")
      #expect(cleanup.clean("open paren x comma close paren") == "(x,)")
    }

    @Test(
      "Respects prose guards for determiner-preceded symbols, prose slash, and ordinary-word emails"
    )
    func respectsProseGuards() {
      let cleanup = TextCleanup(options: Self.englishDefault)

      #expect(
        cleanup.clean("use an asterisk for the footnote") == "use an asterisk for the footnote")
      #expect(cleanup.clean("type a hyphen here") == "type a hyphen here")
      #expect(
        cleanup.clean("They trim packaging and slash shipping costs.")
          == "They trim packaging and slash shipping costs.")
      #expect(cleanup.clean("meet me at the chart dot com") == "meet me at the chart.com")
      #expect(cleanup.clean("email priya at northwind dot com") == "email priya@northwind.com")
      #expect(
        cleanup.clean("email priya at the rate northwind dot com") == "email priya@northwind.com")
      #expect(cleanup.clean("visit example dot com slash blog") == "visit example.com/blog")
    }

    @Test(
      "A short form does not end a sentence, and a name keeps its small letter",
      arguments: [
        "We meet at 7:15 a.m. on Monday.", "They left at 5 p.m. and slept.",
        "The U.S. economy grew.", "It is cold in the U.K. now.", "Pick one, e.g. chips.",
        "It is apples vs. oranges.", "Acme Inc. is hiring.", "Sam Hill Jr. is here.",
        "Walk down Fifth Ave. near the park.", "It takes approx. two hours.",
        "We moved. eBay too.", "Is it out? iPad sales rose.",
      ])
    func shortFormsAndNamesKeepTheirSmallLetter(sentence: String) {
      #expect(TextCleanup(options: TextCleanupOptions(language: "en")).clean(sentence) == sentence)
    }

    @Test(
      "A sentence still begins with a capital",
      arguments: [
        ("we left. then it rained", "we left. Then it rained"),
        ("is it far? yes. a mile", "is it far? Yes. A mile"),
        ("wait! he said so.\nand left", "wait! He said so.\nAnd left"),
      ])
    func sentencesStillBeginWithACapital(heard: String, typed: String) {
      #expect(TextCleanup(options: TextCleanupOptions(language: "en")).clean(heard) == typed)
    }

    @Test("Sentence capitalization, whitespace normalization, and option toggles")
    func sentenceCapitalizationWhitespaceAndOptionToggles() {
      let defaultCleanup = TextCleanup(options: Self.englishDefault)
      #expect(defaultCleanup.clean("hello.   world!   next") == "hello. World! Next")

      let punctOff = TextCleanup(
        options: TextCleanupOptions(
          language: "en",
          removeFillers: true,
          spokenPunctuation: false,
          normalizeText: true
        )
      )
      #expect(punctOff.clean("alpha comma beta period") == "alpha comma beta period")
      #expect(punctOff.clean("we counted twenty three") == "we counted 23")
      #expect(punctOff.clean("hello. world") == "hello. World")

      let normalizeOffPunctOn = TextCleanup(
        options: TextCleanupOptions(
          language: "en",
          removeFillers: true,
          spokenPunctuation: true,
          normalizeText: false
        )
      )
      #expect(
        normalizeOffPunctOn.clean("twenty three comma forty five period")
          == "twenty three, forty five.")

      let bothOff = TextCleanup(
        options: TextCleanupOptions(
          language: "en",
          removeFillers: false,
          spokenPunctuation: false,
          normalizeText: false
        )
      )
      #expect(bothOff.clean("um twenty three comma") == "um twenty three comma")
    }

    @Test(
      "A time of day and a name are not turned into a range or an amount",
      arguments: [
        ("It is 10 to 4 now.", "It is 10 to 4 now."),
        ("It's 5 to 8. We should go.", "It's 5 to 8. We should go."),
        (
          "It was almost twenty to nine when he came.", "It was almost twenty to nine when he came."
        ),
        ("We left. it's 15 to 4 now.", "We left. It's 15 to 4 now."),
        ("It is ten to four in the afternoon.", "It is ten to four in the afternoon."),
        ("50 Cent is a rapper.", "50 Cent is a rapper."),
        ("It is ten dollars and 50 Cent sings.", "It is $10 and 50 Cent sings."),
        ("It is ten dollars and fifty cents.", "It is $10.50."),
        ("It is 5 to 8 days.", "It is 5-8 days."),
        ("We won five to three.", "We won 5-3."),
        ("It cost fifty cents.", "It cost $0.50."),
        ("It cost one cent.", "It cost $0.01."),
      ])
    func timesAndNamesStayAsHeard(heard: String, typed: String) {
      #expect(TextCleanup(options: TextCleanupOptions(language: "en")).clean(heard) == typed)
    }

    // MARK: - 3. Custom Dictionary Word Matching (WordCorrector)

    @Test(
      "Custom dictionary handles exact, alias, multi-word compound, case sensitivity, and fuzzy matches"
    )
    func customDictionaryWordMatching() {
      let entries = [
        CustomWordEntry(word: "SwiftUI"),
        CustomWordEntry(word: "Visual Studio Code", aliases: ["vs code"]),
        CustomWordEntry(word: "ChatGPT", aliases: ["chat g p t"]),
        CustomWordEntry(word: "OpenAI"),
        CustomWordEntry(word: "Kubernetes"),
        CustomWordEntry(word: "EnviousWispr", aliases: ["envious wispr"]),
        CustomWordEntry(word: "iPhone", caseSensitive: true),
      ]
      let cleanup = TextCleanup(dictionary: entries, options: Self.englishFillersOnly)

      // Exact single-word casing fix (both lowercase and uppercase inputs restore canonical casing)
      #expect(cleanup.clean("I love swiftui and SWIFTUI") == "I love SwiftUI and SwiftUI")
      // Alias replacement
      #expect(cleanup.clean("I opened vs code") == "I opened Visual Studio Code")
      // Multi-word compound match (3-token Pass 0 join and 4-token alias)
      #expect(cleanup.clean("I asked open a i and Chat G P T") == "I asked OpenAI and ChatGPT")
      // Multi-word alias
      #expect(cleanup.clean("envious wispr works fast") == "EnviousWispr works fast")
      // Phonetic / fuzzy post-ASR fallback
      #expect(cleanup.clean("deployed to kuberntes") == "deployed to Kubernetes")
      // Case-sensitive canonical entry still normalizes mismatched input casing to canonical spelling
      #expect(cleanup.clean("my iphone and IPHONE") == "my iPhone and iPhone")
    }

    // MARK: - 4. Locale Normalization, Unsupported Languages & Edge Cases

    @Test("Empty/whitespace inputs and BCP-47/underscore locale normalization work cleanly")
    func emptyWhitespaceAndLocaleNormalization() {
      let englishUS = TextCleanup(
        options: TextCleanupOptions(language: "en-US", spokenPunctuation: true)
      )
      #expect(englishUS.clean("") == "")
      #expect(englishUS.clean("   \n\t  ") == "")
      #expect(englishUS.clean("um hello comma twenty three period") == "hello, 23.")

      let germanDE = TextCleanup(
        options: TextCleanupOptions(language: "de_DE", spokenPunctuation: true)
      )
      #expect(germanDE.clean("Ich glaube er kommt morgen") == "Ich glaube er kommt morgen")
      #expect(germanDE.clean("Hallo Diktiere Punkt Welt") == "Hallo. Welt")
      #expect(germanDE.clean("Hallo Punkt Welt") == "Hallo Punkt Welt")

      let spanishMX = TextCleanup(
        options: TextCleanupOptions(language: "es-MX", spokenPunctuation: true)
      )
      #expect(spanishMX.clean("um hola Añade coma mundo") == "hola, mundo")
      #expect(spanishMX.clean("hola coma mundo") == "hola coma mundo")
    }

    @Test("Unsupported and unrecognized languages never trigger English punctuation rules")
    func unsupportedLanguagesNeverTriggerEnglishRules() {
      let entries = [CustomWordEntry(word: "SwiftUI")]

      let dutch = TextCleanup(
        dictionary: entries,
        options: TextCleanupOptions(language: "nl-NL", spokenPunctuation: true)
      )
      #expect(dutch.clean("swiftui period comma") == "SwiftUI period comma")
      #expect(dutch.clean("Er is een probleem") == "Er is een probleem")

      let japanese = TextCleanup(
        dictionary: entries,
        options: TextCleanupOptions(language: "ja-JP", spokenPunctuation: true)
      )
      #expect(japanese.clean("swiftui period comma") == "SwiftUI period comma")

      let emptyLang = TextCleanup(
        dictionary: entries,
        options: TextCleanupOptions(language: "", spokenPunctuation: true)
      )
      // baseLanguage == nil -> englishVetoed: true protects er/um while stripping uh and running custom words.
      #expect(emptyLang.clean("uh swiftui er um period comma") == "SwiftUI er um period comma")
    }

    @Test("OrdinaryEnglishWords resource loads lazily via memory-mapped data")
    func ordinaryEnglishWordsLookupAndResourceContract() throws {
      let wordList = try #require(OrdinaryEnglishWords.shared)
      #expect(wordList.contains("apple"))
      #expect(wordList.contains("Apple's"))
      #expect(wordList.contains("zzzznotanordinaryenglishword") == false)
    }

    #if os(macOS)
      @Test("OrdinaryEnglishWords uses mappedIfSafe Data without an eager in-memory Set")
      func ordinaryEnglishWordsUsesLazyMmap() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
          .deletingLastPathComponent()
          .deletingLastPathComponent()
          .deletingLastPathComponent()
        let sourceURL =
          packageRoot
          .appendingPathComponent("Sources", isDirectory: true)
          .appendingPathComponent("EnviousWisprCore", isDirectory: true)
          .appendingPathComponent("TextCleanup", isDirectory: true)
          .appendingPathComponent("OrdinaryEnglishWords.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        #expect(source.contains(".mappedIfSafe"))
        #expect(source.contains("Set<String>") == false)
      }
    #endif

    @Test(
      "A word that is a hesitation only in other languages stays, in the names Apple gives them",
      arguments: [
        ("tr_TR", "Er ya da geç gelecek."), ("nb_NO", "Dette er en god idé."),
        ("nl_NL", "Er is een probleem."), ("pt_BR", "Eu tenho um livro."),
      ])
    func wordsOfOtherLanguagesStay(language: String, sentence: String) {
      let cleanup = TextCleanup(options: TextCleanupOptions(language: language))
      #expect(cleanup.clean(sentence) == sentence)
    }

    // MARK: - 5. Round 1 Regression Fixes

    @Test("Newlines are preserved across WordCorrector and FillerRemoval")
    func newlinesPreservedAcrossWordCorrectorAndFillerRemoval() {
      let correctorOnly = TextCleanup(
        dictionary: [CustomWordEntry(word: "Kubernetes")],
        options: TextCleanupOptions(
          language: "en",
          removeFillers: false,
          spokenPunctuation: false,
          normalizeText: false
        )
      )
      #expect(correctorOnly.clean("Deploy Kubernetes\nOK") == "Deploy Kubernetes\nOK")
      #expect(correctorOnly.clean("Deploy kuberntes\nOK") == "Deploy Kubernetes\nOK")

      let fillerOnly = TextCleanup(options: Self.englishFillersOnly)
      #expect(fillerOnly.clean("First item\nUm, second item") == "First item\nsecond item")
    }

    @Test("Multi-space, tab, and number-word quantities before mm and ah remain intact")
    func multiSpaceTabAndWordQuantitiesProtectUnits() {
      let cleanup = TextCleanup(options: Self.englishFillersOnly)

      #expect(cleanup.clean("5  mm of clearance") == "5 mm of clearance")
      #expect(cleanup.clean("10\tAh battery") == "10 Ah battery")
      #expect(cleanup.clean("The gap is five mm") == "The gap is five mm")
    }

    @Test(
      "Matched custom dictionary spans are protected from FillerRemoval and InverseTextNormalizer")
    func matchedCustomDictionarySpansProtectedBySentinels() {
      let commaAI = TextCleanup(
        dictionary: [CustomWordEntry(word: "Comma", aliases: ["comma ai"])],
        options: Self.englishDefault
      )
      #expect(commaAI.clean("Check comma ai tomorrow") == "Check Comma tomorrow")

      let iphone = TextCleanup(
        dictionary: [CustomWordEntry(word: "iPhone")],
        options: Self.englishDefault
      )
      #expect(iphone.clean("Great. iphone is next") == "Great. iPhone is next")
    }

    @Test(
      "Restoring custom dictionary sentinels before punctuation tightening preserves leading-dot decimals after words"
    )
    func leadingDotDecimalAfterCustomWordDoesNotMerge() {
      let figma = [CustomWordEntry(word: "Figma")]
      let spokenOnly = TextCleanup(
        dictionary: figma,
        options: TextCleanupOptions(
          language: "en",
          removeFillers: true,
          spokenPunctuation: true,
          normalizeText: false
        )
      )
      let fullCleanup = TextCleanup(
        dictionary: figma,
        options: TextCleanupOptions(
          language: "en",
          removeFillers: true,
          spokenPunctuation: true,
          normalizeText: true
        )
      )

      #expect(spokenOnly.clean("Set opacity in Figma .567") == "Set opacity in Figma .567")
      #expect(fullCleanup.clean("Set opacity in Figma .567") == "Set opacity in Figma .567")
      #expect(fullCleanup.clean("Set opacity in 20 .5") == "Set opacity in 20.5")
    }

    @Test(
      "spokenPunctuation defaults to false (#1794) while fillers, custom words, and normalization stay active"
    )
    func spokenPunctuationDefaultsToFalse() {
      let options = TextCleanupOptions(language: "en")
      #expect(options.spokenPunctuation == false)

      let cleanup = TextCleanup(
        dictionary: [CustomWordEntry(word: "SwiftUI")],
        options: options
      )

      #expect(cleanup.clean("The grace period expires.") == "The grace period expires.")
      #expect(cleanup.clean("The period was long.") == "The period was long.")
      #expect(cleanup.clean("New line.") == "New line.")
      #expect(cleanup.clean("um I used swiftui twenty three times") == "I used SwiftUI 23 times")
      #expect(cleanup.clean("voxen at northwind.com") == "voxen@northwind.com")
      #expect(cleanup.clean("voxen.gmail.com") == "voxen@gmail.com")
    }

    // MARK: - 5b. Known-Word Fuzzy Guard & Leading-Capital Restoration

    @Test("Fuzzy matching leaves known English words, names, and calendar terms untouched")
    func fuzzyGuardProtectsKnownWordsNamesAndCalendarTerms() {
      let entries = [
        CustomWordEntry(word: "Christina"),
        CustomWordEntry(word: "Danielle"),
        CustomWordEntry(word: "Marc"),
        CustomWordEntry(word: "Alexandra"),
        CustomWordEntry(word: "Qualtrics"),
        CustomWordEntry(word: "Zephyrly"),
        CustomWordEntry(word: "Saoirse"),
      ]
      let cleanup = TextCleanup(
        dictionary: entries,
        options: TextCleanupOptions(language: "en")
      )

      // Negative cases: saved word alone (no alias) never overwrites distinct known words/names.
      #expect(cleanup.clean("Please send this to Christine.") == "Please send this to Christine.")
      #expect(cleanup.clean("Daniel is here.") == "Daniel is here.")
      #expect(cleanup.clean("March is cold.") == "March is cold.")
      #expect(cleanup.clean("Alexandria is a city.") == "Alexandria is a city.")

      // Possessive guards: known names stay untouched while unknown ASR typos still repair.
      #expect(cleanup.clean("Christine's book") == "Christine's book")
      #expect(cleanup.clean("Daniel's coat") == "Daniel's coat")
      #expect(cleanup.clean("Qualtrix's report") == "Qualtrics's report")

      // Positive fuzzy cases: unknown ASR mishearings still match saved custom words.
      #expect(cleanup.clean("Qualtrix") == "Qualtrics")
      #expect(cleanup.clean("Zephyrlee") == "Zephyrly")
      #expect(cleanup.clean("Saoirsa") == "Saoirse")
    }

    @Test("CustomWordMatchStrictness overrides fuzzy matching threshold in TextCleanup")
    func customWordStrictnessOverridesFuzzyThreshold() throws {
      #expect(CustomWordMatchStrictness.loose.similarityOverride == 0.72)
      #expect(CustomWordMatchStrictness.standard.similarityOverride == nil)
      #expect(CustomWordMatchStrictness.strict.similarityOverride == 0.92)
      #expect(CustomWordMatchStrictness(similarityOverride: nil) == .standard)
      #expect(CustomWordMatchStrictness(similarityOverride: 0.72) == .loose)
      #expect(CustomWordMatchStrictness(similarityOverride: 0.92) == .strict)
      #expect(CustomWordMatchStrictness(similarityOverride: 0.85) == nil)

      let standardCleanup = TextCleanup(
        dictionary: [CustomWordEntry(word: "Zephyrly")],
        options: TextCleanupOptions(language: "en")
      )
      let looseCleanup = TextCleanup(
        dictionary: [
          CustomWordEntry(
            word: "Zephyrly",
            minSimilarityOverride: CustomWordMatchStrictness.loose.similarityOverride
          )
        ],
        options: TextCleanupOptions(language: "en")
      )
      let strictCleanup = TextCleanup(
        dictionary: [
          CustomWordEntry(
            word: "Zephyrly",
            minSimilarityOverride: CustomWordMatchStrictness.strict.similarityOverride
          )
        ],
        options: TextCleanupOptions(language: "en")
      )

      let corrector = WordCorrector()
      let looseOnlyScore = corrector.score("zefyrly", against: "zephyrly")
      let standardScore = corrector.score("zephyrli", against: "zephyrly")
      let strictScore = corrector.score("zephyrlly", against: "zephyrly")
      #expect(
        looseOnlyScore >= CustomWordStrictness.loose && looseOnlyScore < WordCorrector.threshold)
      #expect(
        standardScore >= WordCorrector.threshold && standardScore < CustomWordStrictness.strict)
      #expect(strictScore >= CustomWordStrictness.strict)

      #expect(looseCleanup.clean("zefyrly") == "Zephyrly")
      #expect(standardCleanup.clean("zefyrly") == "zefyrly")
      #expect(strictCleanup.clean("zefyrly") == "zefyrly")

      #expect(standardCleanup.clean("zephyrli") == "Zephyrly")
      #expect(strictCleanup.clean("zephyrli") == "zephyrli")

      #expect(strictCleanup.clean("zephyrlly") == "Zephyrly")
    }

    @Test(
      "Multi-word fuzzy matching protects changed known words while repairing misspelled tokens")
    func multiWordFuzzyKnownWordGuard() {
      let cleanup = TextCleanup(
        dictionary: [
          CustomWordEntry(word: "Alexandra Morgan", aliases: ["Alexandra Morgan"])
        ],
        options: TextCleanupOptions(language: "en")
      )

      #expect(
        cleanup.clean("Please send this to Alexandria Morgan.")
          == "Please send this to Alexandria Morgan."
      )
      #expect(
        cleanup.clean("Please send this to Alexandra Morgun.")
          == "Please send this to Alexandra Morgan."
      )
    }

    @Test("Exact spellings and explicit Heard-as aliases still replace known words and names")
    func exactAndAliasMatchesStillApplyToKnownWords() {
      let cleanup = TextCleanup(
        dictionary: [
          CustomWordEntry(word: "Jon", aliases: ["John"]),
          CustomWordEntry(word: "MARC"),
        ],
        options: TextCleanupOptions(language: "en")
      )

      #expect(cleanup.clean("John is here.") == "Jon is here.")
      #expect(cleanup.clean("john") == "Jon")
      #expect(cleanup.clean("marc") == "MARC")
    }

    @Test("Known-word fuzzy guard preserves lazy ordinary-words.txt loading invariants")
    func knownWordGuardPreservesLazyLoadingInvariants() {
      let swiftUICounter = OrdinaryWordsLoadCounter()
      let swiftUICleanup = TextCleanup(
        dictionary: [CustomWordEntry(word: "SwiftUI")],
        options: TextCleanupOptions(language: "en"),
        loadOrdinaryEnglishWords: { swiftUICounter.load() }
      )
      #expect(swiftUICleanup.clean("Please send this to Bob.") == "Please send this to Bob.")
      #expect(swiftUICleanup.clean("swiftui") == "SwiftUI")
      #expect(swiftUICounter.count == 0)

      // "Christine" is caught by firstNames without ever mapping ordinary-words.txt.
      let christinaCounter = OrdinaryWordsLoadCounter()
      let christinaCleanup = TextCleanup(
        dictionary: [CustomWordEntry(word: "Christina")],
        options: TextCleanupOptions(language: "en"),
        loadOrdinaryEnglishWords: { christinaCounter.load() }
      )
      #expect(
        christinaCleanup.clean("Please send this to Christine.") == "Please send this to Christine."
      )
      #expect(christinaCounter.count == 0)

      // Non-English routes protect known names via firstNames and never map ordinary-words.txt.
      let germanCounter = OrdinaryWordsLoadCounter()
      let germanCleanup = TextCleanup(
        dictionary: [CustomWordEntry(word: "Christina"), CustomWordEntry(word: "Marc")],
        options: TextCleanupOptions(language: "de-DE"),
        loadOrdinaryEnglishWords: { germanCounter.load() }
      )
      #expect(germanCleanup.clean("Bitte an Christine senden.") == "Bitte an Christine senden.")
      #expect(germanCleanup.clean("christine") == "christine")
      #expect(germanCounter.count == 0)
    }

    @Test(
      "Leading-capital restoration after filler removal respects casing, acronyms, and dictionary terms"
    )
    func leadingCapitalRestorationAfterFillerRemoval() {
      let dictionary = [
        CustomWordEntry(word: "kubectl", aliases: ["kube control"]),
        CustomWordEntry(word: "flex"),
        CustomWordEntry(word: "Marc"),
      ]
      let optionSets = [
        TextCleanupOptions(language: "en"),
        Self.englishFillersOnly,
      ]

      for options in optionSets {
        let cleanup = TextCleanup(dictionary: dictionary, options: options)

        #expect(cleanup.clean("Um, we left.") == "We left.")
        #expect(cleanup.clean("Uh, iPhone sales rose.") == "iPhone sales rose.")
        #expect(cleanup.clean("Uh, eBay is open.") == "eBay is open.")
        #expect(cleanup.clean("um we left") == "we left")
        #expect(cleanup.clean("Um, kube control runs.") == "kubectl runs.")
        #expect(cleanup.clean("Um, kubectl runs.") == "kubectl runs.")
        #expect(cleanup.clean("Um, flexibility matters.") == "Flexibility matters.")
        #expect(cleanup.clean("Um, flex matters.") == "flex matters.")
        #expect(cleanup.clean("Um, march is cold.") == "March is cold.")
        #expect(cleanup.clean("Um, alex@example.com") == "alex@example.com")
        #expect(cleanup.clean("Um, https://example.com") == "https://example.com")
        #expect(cleanup.clean("Um, package.json is missing.") == "package.json is missing.")
        #expect(cleanup.clean("Um, package.json.") == "package.json.")
        #expect(cleanup.clean("Um, src/main.swift is open.") == "src/main.swift is open.")
        #expect(cleanup.clean("Um, foo_bar runs.") == "foo_bar runs.")
        #expect(cleanup.clean("Um, k8s works.") == "k8s works.")
        #expect(cleanup.clean("Um, hello.") == "Hello.")
        #expect(cleanup.clean("Um, docker:latest is ready.") == "docker:latest is ready.")
        #expect(cleanup.clean("Um, env=prod fails.") == "env=prod fails.")
        #expect(cleanup.clean("Um, c++ is fast.") == "c++ is fast.")
        #expect(cleanup.clean("Um, note: check this.") == "Note: check this.")
        #expect(cleanup.clean("Um, we'll go.") == "We'll go.")
      }
    }

    // MARK: - 6. OrdinaryEnglishWords Lazy-Loading & Module Boundary Safeguards

    private final class OrdinaryWordsLoadCounter: @unchecked Sendable {
      private let lock = NSLock()
      private var _count = 0

      var count: Int {
        lock.withLock { _count }
      }

      func load() -> OrdinaryEnglishWords? {
        lock.withLock { _count += 1 }
        return OrdinaryEnglishWords.shared
      }
    }

    @Test("Non-English routes keep ordinary-words.txt unmapped even on email-like inputs")
    func nonEnglishRoutesDoNotLoadOrdinaryEnglishWords() {
      for language in ["de-DE", "es-MX", "ja-JP", ""] {
        let counter = OrdinaryWordsLoadCounter()
        let cleanup = TextCleanup(
          options: TextCleanupOptions(language: language),
          loadOrdinaryEnglishWords: { counter.load() }
        )
        _ = cleanup.clean("hans at beispiel.de")
        _ = cleanup.clean("hans.gmail.com")
        #expect(
          counter.count == 0, "language \(language.debugDescription) must not load ordinary words")
      }
    }

    @Test(
      "Plain English dictation without spoken-email candidates keeps ordinary-words.txt unmapped")
    func plainEnglishWithoutEmailCandidatesDoesNotLoadOrdinaryEnglishWords() {
      let counter = OrdinaryWordsLoadCounter()
      let cleanup = TextCleanup(
        options: Self.englishDefault,
        loadOrdinaryEnglishWords: { counter.load() }
      )
      #expect(cleanup.clean("um hello comma twenty three period") == "hello, 23.")
      #expect(counter.count == 0)
    }

    @Test("English spoken-email candidates load ordinary-words.txt lazily and resolve addresses")
    func englishSpokenEmailLoadsOrdinaryEnglishWordsLazily() {
      let counter = OrdinaryWordsLoadCounter()
      let cleanup = TextCleanup(
        options: Self.englishDefault,
        loadOrdinaryEnglishWords: { counter.load() }
      )
      // Cued address ("write to ...") resolves via cue without loading ordinary-words.txt.
      #expect(cleanup.clean("write to voxen at northwind.com") == "write to voxen@northwind.com")
      #expect(counter.count == 0)

      // Uncued spoken-email candidates require ordinary-word lookup and trigger lazy mmap load.
      #expect(cleanup.clean("voxen at northwind.com") == "voxen@northwind.com")
      #expect(counter.count >= 1)

      let countAfterFirst = counter.count
      #expect(cleanup.clean("voxen.gmail.com") == "voxen@gmail.com")
      #expect(counter.count >= countAfterFirst)
    }

    #if os(macOS)
      @Test(
        "Polish, Dictionary, and History sources never reference OrdinaryEnglishWords or ordinary-words"
      )
      func nonTextCleanupModulesHaveZeroOrdinaryWordsReferences() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
          .deletingLastPathComponent()
          .deletingLastPathComponent()
          .deletingLastPathComponent()
        let coreRoot =
          packageRoot
          .appendingPathComponent("Sources", isDirectory: true)
          .appendingPathComponent("EnviousWisprCore", isDirectory: true)

        for moduleFolder in ["Polish", "Dictionary", "History"] {
          let dirURL = coreRoot.appendingPathComponent(moduleFolder, isDirectory: true)
          let enumerator = try #require(
            FileManager.default.enumerator(
              at: dirURL,
              includingPropertiesForKeys: [.isRegularFileKey]
            ),
            "Missing expected source directory \(moduleFolder)"
          )

          var swiftFiles: [URL] = []
          for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
            swiftFiles.append(fileURL)
          }
          #expect(
            swiftFiles.isEmpty == false,
            "Expected Swift source files under \(moduleFolder)"
          )

          for fileURL in swiftFiles.sorted(by: { $0.path < $1.path }) {
            let source = try String(contentsOf: fileURL, encoding: .utf8)
            #expect(
              source.contains("OrdinaryEnglishWords") == false
                && source.contains("ordinary-words") == false,
              "Unexpected ordinary-words reference in \(moduleFolder)/\(fileURL.lastPathComponent)"
            )
          }
        }
      }
    #endif

    // MARK: - 7. Metadata, Spoken Final Period, and Protected Sentinels

    @Test("cleanWithMetadata reports spoken final full stop across English and non-English routes")
    func cleanWithMetadataReportsSpokenFinalFullStop() {
      let englishNormalized = TextCleanup(
        options: TextCleanupOptions(language: "en-US", spokenPunctuation: true, normalizeText: true)
      )
      let barePeriod = englishNormalized.cleanWithMetadata("hello comma world period")
      #expect(barePeriod.text == "hello, world.")
      #expect(barePeriod.spokenFinalFullStop)

      let periodBeforeBreak = englishNormalized.cleanWithMetadata("hello full stop new line")
      #expect(periodBeforeBreak.text == "hello.")
      #expect(periodBeforeBreak.spokenFinalFullStop)

      let midPeriod = englishNormalized.cleanWithMetadata("hello period world.")
      #expect(midPeriod.text == "hello. World.")
      #expect(midPeriod.spokenFinalFullStop == false)

      let englishPunctOnly = TextCleanup(
        options: TextCleanupOptions(
          language: "en-US", spokenPunctuation: true, normalizeText: false)
      )
      let punctOnlyEnd = englishPunctOnly.cleanWithMetadata("twenty three period")
      #expect(punctOnlyEnd.text == "twenty three.")
      #expect(punctOnlyEnd.spokenFinalFullStop)

      let punctOnlyMid = englishPunctOnly.cleanWithMetadata("hello period world.")
      #expect(punctOnlyMid.text == "hello. World.")
      #expect(punctOnlyMid.spokenFinalFullStop == false)

      let german = TextCleanup(
        options: TextCleanupOptions(language: "de-DE", spokenPunctuation: true, normalizeText: true)
      )
      let germanEnd = german.cleanWithMetadata("Hallo Diktiere Punkt")
      #expect(germanEnd.text == "Hallo.")
      #expect(germanEnd.spokenFinalFullStop)

      let germanMid = german.cleanWithMetadata("Hallo Diktiere Punkt welt")
      #expect(germanMid.text == "Hallo. Welt")
      #expect(germanMid.spokenFinalFullStop == false)
    }

    @Test("Non-English start-word punctuation keeps protectedSentinels untouched")
    func nonEnglishForwardsProtectedSentinels() {
      let sentinel = "ewsnip1234"
      let german = TextCleanup(
        options: TextCleanupOptions(
          language: "de-DE",
          spokenPunctuation: true,
          normalizeText: true,
          protectedSentinels: [sentinel]
        )
      )
      let result = german.cleanWithMetadata("Hallo Diktiere Punkt \(sentinel)")
      #expect(result.text == "Hallo. \(sentinel)")
      #expect(result.spokenFinalFullStop == false)
    }

    @Test("German capitalization preserves mixed-case names while capitalizing ordinary words")
    func germanPreservesMixedCaseNames() {
      let german = TextCleanup(
        options: TextCleanupOptions(language: "de-DE", spokenPunctuation: true, normalizeText: true)
      )
      #expect(
        german.clean("Das war günstig. eBay hat es auf Lager.")
          == "Das war günstig. eBay hat es auf Lager.")
      #expect(german.clean("Hallo Diktiere Punkt eBay") == "Hallo. eBay")
      #expect(german.clean("Hallo Diktiere Punkt ebay") == "Hallo. Ebay")
      #expect(german.clean("Hallo Diktiere Punkt hallo") == "Hallo. Hallo")
    }
  }

  @Test(
    "cleanWithMetadata reports onlySpokenLineBreaks for standalone English and localized breaks")
  func cleanWithMetadataReportsOnlySpokenLineBreaks() {
    for normalize in [true, false] {
      let english = TextCleanup(
        options: TextCleanupOptions(
          language: "en-US", spokenPunctuation: true, normalizeText: normalize)
      )
      for spoken in [
        "New line", "New line.", "new paragraph", "new paragraph.", "Um, new line",
        "new line, new paragraph", "new line, new paragraph.",
      ] {
        let meta = english.cleanWithMetadata(spoken)
        #expect(meta.text.isEmpty)
        #expect(meta.onlySpokenLineBreaks)
      }
      let inline = english.cleanWithMetadata("hello new line world")
      #expect(inline.text == "hello\nworld")
      #expect(!inline.onlySpokenLineBreaks)

      let commaWrappedInline = english.cleanWithMetadata("hello, new line, world")
      #expect(commaWrappedInline.text == "hello,\nworld")
      #expect(!commaWrappedInline.onlySpokenLineBreaks)

      let sentenceBreakInline = english.cleanWithMetadata("Hello there. New line. World")
      #expect(sentenceBreakInline.text == "Hello there.\nWorld")
      #expect(!sentenceBreakInline.onlySpokenLineBreaks)
    }

    let french = TextCleanup(
      options: TextCleanupOptions(language: "fr-FR", spokenPunctuation: true, normalizeText: true)
    )
    for spoken in ["Place nouvelle ligne", "Place nouvelle ligne.", "Place nouveau paragraphe"] {
      let meta = french.cleanWithMetadata(spoken)
      #expect(meta.text.isEmpty)
      #expect(meta.onlySpokenLineBreaks)
    }
    let frenchInline = french.cleanWithMetadata("Bonjour Place nouvelle ligne monde")
    #expect(frenchInline.text == "Bonjour\nMonde")
    #expect(!frenchInline.onlySpokenLineBreaks)
  }
}
