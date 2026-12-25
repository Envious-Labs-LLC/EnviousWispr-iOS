import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("TextCleanup Pipeline")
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
    #expect(cleanup.clean("Um, the gap is 5 mm.") == "the gap is 5 mm.")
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
    #expect(german.clean("Ah, ich glaube er kommt") == "ich glaube er kommt")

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
    "Respects prose guards for determiner-preceded symbols, prose slash, and ordinary-word emails")
  func respectsProseGuards() {
    let cleanup = TextCleanup(options: Self.englishDefault)

    #expect(cleanup.clean("use an asterisk for the footnote") == "use an asterisk for the footnote")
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

  @Test("Plain English dictation without spoken-email candidates keeps ordinary-words.txt unmapped")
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
}
