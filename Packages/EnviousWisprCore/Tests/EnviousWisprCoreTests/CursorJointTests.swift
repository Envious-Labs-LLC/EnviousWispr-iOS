import Foundation
import NaturalLanguage
import Testing
import os

@testable import EnviousWisprCore

@Suite("Dictated words meeting the text at the cursor")
struct CursorJointTests {
  private func joint(
    _ words: String, after before: String?, then after: String = "", spellings: [String] = [],
    language: String? = "en", keepStart: Bool = false, keepEnd: Bool = false,
    isOrdinaryLowercaseWord: ContinuationCasing.OrdinaryWordOracle? = nil
  ) -> String {
    CursorJoint.text(
      words, before: before, after: after, spellings: spellings, language: language,
      keepStart: keepStart, keepEnd: keepEnd, isOrdinaryLowercaseWord: isOrdinaryLowercaseWord)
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

  @Test("Language tag normalization accepts the 12 casing languages and rejects others")
  func languageNormalization() {
    #expect(
      ContinuationCasing.supportedLanguages == [
        "da", "de", "en", "es", "fi", "fr", "it", "nl", "pt", "ru", "sv", "tr",
      ])
    #expect(ContinuationCasing.normalizeLanguage("es-MX") == "es")
    #expect(ContinuationCasing.normalizeLanguage("es_MX") == "es")
    #expect(ContinuationCasing.normalizeLanguage("de-AT") == "de")
    #expect(ContinuationCasing.normalizeLanguage("EN_GB") == "en")
    #expect(ContinuationCasing.normalizeLanguage("pt-BR") == "pt")
    for unsupported in [nil, "", "und", "ja", "zh", "zh-Hans", "ko", "ar", "pl"] {
      #expect(ContinuationCasing.normalizeLanguage(unsupported) == nil)
    }
  }

  @Test("All 12 supported languages and BCP-47 region tags lower ordinary continuations")
  func allTwelveLanguagesAndRegionTags() {
    let rows:
      [(language: String, before: String, words: String, expected: String, oracleWord: String)] =
        [
          ("da", "Han bor ", "I København.", "i København.", "i"),
          ("de", "Ich komme ", "Später nach Hause.", "später nach Hause.", "später"),
          ("de-AT", "Ich komme ", "Später nach Hause.", "später nach Hause.", "später"),
          ("en", "Can you ", "Ask them later.", "ask them later.", ""),
          ("EN_GB", "Can you ", "Ask them later.", "ask them later.", ""),
          ("es", "Tenemos que ", "Ir hoy.", "ir hoy.", "ir"),
          ("es_MX", "Tenemos que ", "Ir hoy.", "ir hoy.", "ir"),
          ("es-MX", "Tenemos que ", "Ir hoy.", "ir hoy.", "ir"),
          ("fi", "Haluan ", "Mennä kotiin.", "mennä kotiin.", "mennä"),
          ("fr", "Nous devons ", "Aller vite.", "aller vite.", "aller"),
          ("it", "Dobbiamo ", "Andare via.", "andare via.", "andare"),
          ("nl", "Dat is ", "Mijn fiets.", "mijn fiets.", "mijn"),
          ("pt-BR", "Eu quero ", "Fazer isso hoje.", "fazer isso hoje.", "fazer"),
          ("ru", "Мне нужно ", "Сделать это.", "сделать это.", "сделать"),
          ("sv", "Vi ska ", "Gå hem nu.", "gå hem nu.", "gå"),
          ("tr", "Bu ", "İnsan iyi.", "insan iyi.", "insan"),
        ]
    for row in rows {
      let base = ContinuationCasing.normalizeLanguage(row.language)
      let actual = joint(
        row.words, after: row.before, language: row.language,
        isOrdinaryLowercaseWord: { word, lang in
          lang == base && word == row.oracleWord
        })
      let expected: String =
        switch base {
        case "de":
          NLTagger.availableTagSchemes(for: .word, language: .german)
            .contains(where: { $0 == .nameType })
            && NLTagger.availableTagSchemes(for: .word, language: .german)
              .contains(where: { $0 == .lexicalClass })
            ? row.expected : row.words
        case "fr":
          NLTagger.availableTagSchemes(for: .word, language: .french).contains(.nameType)
            ? row.expected : row.words
        case "it":
          NLTagger.availableTagSchemes(for: .word, language: .italian).contains(.nameType)
            ? row.expected : row.words
        default:
          row.expected
        }
      #expect(actual == expected, "language=\(row.language)")
    }
  }

  @Test("Turkish I lowercases to dotless ı for both lookup and output")
  func turkishDotlessI() {
    let queriedWords = OSAllocatedUnfairLock(initialState: [String]())
    let result = CursorJoint.text(
      "Işıkları kapat.",
      before: "Yarın ",
      after: "",
      spellings: [],
      language: "tr",
      isOrdinaryLowercaseWord: { word, lang in
        queriedWords.withLock { $0.append("\(lang):\(word)") }
        return lang == "tr" && word == "ışıkları"
      })
    #expect(result == "ışıkları kapat.")
    #expect(queriedWords.withLock { $0 } == ["tr:ışıkları"])
  }

  @Test("German nouns and polite forms keep their capitals")
  func germanNounsAndPoliteForms() {
    let allowAll: ContinuationCasing.OrdinaryWordOracle = { _, _ in true }
    #expect(
      joint(
        "Haus am See.", after: "Das ist das ", language: "de",
        isOrdinaryLowercaseWord: allowAll) == "Haus am See.")
    #expect(
      joint(
        "Essen heute.", after: "Das ist das ", language: "de",
        isOrdinaryLowercaseWord: allowAll) == "Essen heute.")
    for polite in ["Sie", "Ihr", "Ihnen", "Ihre", "Ihrer", "Ihres", "Ihrem", "Ihren"] {
      #expect(
        joint(
          "\(polite) dort?", after: "Siehst du ", language: "de",
          isOrdinaryLowercaseWord: allowAll) == "\(polite) dort?")
    }
  }

  @Test("Swedish polite pronouns keep their capitals")
  func swedishPoliteForms() {
    let allowAll: ContinuationCasing.OrdinaryWordOracle = { _, _ in true }
    for polite in ["Ni", "Er", "Ert", "Era"] {
      #expect(
        joint(
          "\(polite) här?", after: "Har ", language: "sv",
          isOrdinaryLowercaseWord: allowAll) == "\(polite) här?")
    }
  }

  @Test(
    "Dutch IJ digraph lowers as two characters while standalone IJ and acronyms stay capitalized")
  func dutchIJDigraph() {
    let allowAll: ContinuationCasing.OrdinaryWordOracle = { _, _ in true }
    #expect(
      joint(
        "IJs eten.", after: "Ik wil graag ", language: "nl",
        isOrdinaryLowercaseWord: { word, lang in lang == "nl" && word == "ijs" }) == "ijs eten.")
    #expect(
      joint(
        "IJ naar Amsterdam.", after: "We varen over het ", language: "nl",
        isOrdinaryLowercaseWord: allowAll) == "IJ naar Amsterdam.")
    #expect(
      joint(
        "IJsland morgen.", after: "Ik ga naar ", language: "nl",
        isOrdinaryLowercaseWord: { word, lang in lang == "nl" && word != "ijsland" })
        == "IJsland morgen.")
    #expect(
      joint(
        "USA.", after: "Van de ", language: "nl",
        isOrdinaryLowercaseWord: allowAll) == "USA.")
  }

  @Test(
    "Named entities, acronyms, spellings, unavailable dictionaries, and unsupported languages keep capitals"
  )
  func nonEnglishGuardsAndFailClosed() {
    let allowAll: ContinuationCasing.OrdinaryWordOracle = { _, _ in true }

    // Realistic dictionary oracle keeps "Carlos hoy." even when .nameType is absent.
    #expect(
      joint(
        "Carlos hoy.", after: "Hablo con ", language: "es",
        isOrdinaryLowercaseWord: { word, _ in word == "ir" }) == "Carlos hoy.")
    // NLTagger protects personal and place names even when the oracle would allow them.
    if NLTagger.availableTagSchemes(for: .word, language: .spanish).contains(.nameType) {
      #expect(
        joint(
          "Carlos hoy.", after: "Hablo con ", language: "es",
          isOrdinaryLowercaseWord: allowAll) == "Carlos hoy.")
    }
    #expect(
      joint(
        "Pierre demain.", after: "Je parle avec ", language: "fr",
        isOrdinaryLowercaseWord: allowAll) == "Pierre demain.")
    #expect(
      joint(
        "Roma domani.", after: "Vado a ", language: "it",
        isOrdinaryLowercaseWord: allowAll) == "Roma domani.")

    // Acronyms, mixed case, digits, and user spellings stay intact.
    #expect(
      joint(
        "GitHub hoy.", after: "Usa ", language: "es",
        isOrdinaryLowercaseWord: allowAll) == "GitHub hoy.")
    #expect(
      joint(
        "V2 works.", after: "Version ", language: "de",
        isOrdinaryLowercaseWord: allowAll) == "V2 works.")
    #expect(
      joint(
        "Aller vite.", after: "Nous devons ", spellings: ["Aller"], language: "fr",
        isOrdinaryLowercaseWord: allowAll) == "Aller vite.")

    // Nil or false oracle fails closed for every non-English supported language.
    for (lang, before, words) in [
      ("da", "Han bor ", "I København."),
      ("de", "Ich komme ", "Später nach Hause."),
      ("es", "Tenemos que ", "Ir hoy."),
      ("fi", "Haluan ", "Mennä kotiin."),
      ("fr", "Nous devons ", "Aller vite."),
      ("it", "Dobbiamo ", "Andare via."),
      ("nl", "Dat is ", "Mijn fiets."),
      ("pt", "Eu quero ", "Fazer isso hoje."),
      ("ru", "Мне нужно ", "Сделать это."),
      ("sv", "Vi ska ", "Gå hem nu."),
      ("tr", "Yarın ", "Işıkları kapat."),
    ] {
      #expect(joint(words, after: before, language: lang, isOrdinaryLowercaseWord: nil) == words)
      #expect(
        joint(words, after: before, language: lang, isOrdinaryLowercaseWord: { _, _ in false })
          == words)
    }

    // Unsupported languages never lowercase even with a permissive oracle.
    for unsupported in ["ja", "zh", "ko", "ar", "pl", nil] as [String?] {
      #expect(
        joint(
          "The folder.", after: "I will bring ", language: unsupported,
          isOrdinaryLowercaseWord: allowAll) == "The folder.")
    }
  }

  @Test("Ordinary word query extracts normalized candidate only when pre-checks allow")
  func ordinaryWordQueryExtraction() {
    #expect(
      ContinuationCasing.ordinaryWordQuery(for: "Işıkları kapat.", language: "tr") == "ışıkları")
    #expect(ContinuationCasing.ordinaryWordQuery(for: "IJs eten.", language: "nl") == "ijs")
    #expect(ContinuationCasing.ordinaryWordQuery(for: "Sie dort?", language: "de") == nil)
    #expect(ContinuationCasing.ordinaryWordQuery(for: "Ni här?", language: "sv") == nil)
    #expect(ContinuationCasing.ordinaryWordQuery(for: "GitHub hoy.", language: "es") == nil)
    #expect(ContinuationCasing.ordinaryWordQuery(for: "Ask them.", language: "en") == nil)
    #expect(ContinuationCasing.ordinaryWordQuery(for: "Hello.", language: "pl") == nil)
    #expect(ContinuationCasing.ordinaryWordQuery(for: ".IJs", language: "nl") == nil)
    #expect(ContinuationCasing.ordinaryWordQuery(for: ",IJs", language: "nl") == nil)
    #expect(ContinuationCasing.ordinaryWordQuery(for: ".Haus", language: "de") == nil)
  }

  @Test("Leading edge punctuation keeps capitals intact and never corrupts Dutch IJ")
  func leadingEdgePunctuationPreservesCapital() {
    let allowAll: ContinuationCasing.OrdinaryWordOracle = { _, _ in true }
    #expect(
      joint(
        ".IJs", after: "Ik wil graag ", language: "nl",
        isOrdinaryLowercaseWord: allowAll) == ".IJs")
    #expect(
      joint(
        ",IJs", after: "Ik wil graag ", language: "nl",
        isOrdinaryLowercaseWord: allowAll) == ",IJs")
    #expect(
      joint(
        ".Haus", after: "Ich sehe ", language: "de",
        isOrdinaryLowercaseWord: allowAll) == ".Haus")
    #expect(
      joint(
        ".The folder.", after: "I will bring ", language: "en",
        isOrdinaryLowercaseWord: allowAll) == ".The folder.")
    #expect(
      joint(
        "IJs,", after: "Ik wil graag ", language: "nl",
        isOrdinaryLowercaseWord: { word, lang in lang == "nl" && word == "ijs" }) == "ijs,")
  }

  @Test("A repeated word at the right seam is typed once, including at field and line starts")
  func rightSeamDoubled() {
    #expect(joint("Send it to.", after: "", then: "to the office") == "Send it")
    #expect(joint("Send it to", after: "", then: "to the office") == "Send it")
    #expect(joint("Send it to.", after: "", then: " to the office") == "Send it")
    #expect(joint("Send it to.", after: "", then: "to.") == "Send it")
    #expect(joint("Send it to.", after: "", then: "to\nthe office") == "Send it")
    #expect(joint("Send it to ", after: "", then: "to the office") == "Send it")
    #expect(joint("Send it to. ", after: "", then: "to the office") == "Send it")

    for start in ["", "   ", "Hello\n", "Done. ", "Shopping:\n- "] {
      #expect(joint("Send it to.", after: start, then: "to the office") == "Send it")
    }
    // Continuation lowering still applies when before is continuing, and both seams can deduplicate.
    #expect(joint("Send it to.", after: "can you ", then: "to the office") == "send it")
    #expect(joint("Send it to.", after: "can you", then: " to the office") == "send it")
    #expect(joint("Send it to.", after: "can you send ", then: "to the office") == "it")
    #expect(joint("Send it.", after: "", then: ".") == "Send it")
    #expect(joint("Send it.", after: "Hello\n", then: ".") == "Send it")

    // Unreported before still refuses all edits.
    #expect(joint("Send it to.", after: nil, then: "to the office") == "Send it to.")
  }

  @Test("Right-seam deduplication preserves keepEnd snippets and non-period terminal punctuation")
  func rightSeamKeepEndAndPunctuation() {
    #expect(
      joint("Send it to.", after: "", then: "to the office", keepEnd: true) == "Send it to.")
    #expect(
      joint(
        "Send it to.", after: "can you ", then: "to the office", keepStart: false, keepEnd: true)
        == "send it to.")
    #expect(
      joint(
        "Send it to.", after: "can you ", then: "to the office", keepStart: true, keepEnd: false)
        == "Send it")

    for protected in [
      "Send it to?",
      "Send it to!",
      "Send it to...",
      "Send it to..",
      "Send it to,",
      "Send it to .",
      "Send it to\u{2026}",
      "Send it to.\n",
    ] {
      #expect(joint(protected, after: "", then: "to the office") == protected)
    }
  }

  @Test(
    "Right-seam deduplication refuses truncated prefixes, single words, joiners, and line breaks")
  func rightSeamRefusesAmbiguousOrSingleWordCases() {
    // Truncated right-window prefixes without a trailing delimiter, or different words.
    for after in [
      "to", " to", "tomorrow", "tomorrow morning", "today.", "to-day ", "to' ", "to- ",
      "'t stop", "-bar baz", "_bar baz", "\nto the office", "  \nto the office", ", to the office",
    ] {
      #expect(joint("Send it to.", after: "", then: after) == "Send it to.")
    }

    // Single-word dictations, non-word prefixes, or newline before trailing word are never emptied.
    for words in [
      "To.", "To", "  To.", "- to.", "Send it\nto.", "Send it\n to.", "Send it.\n- to.",
    ] {
      #expect(joint(words, after: "", then: "to the office") == words)
    }

    // Period-terminated sentence before an uppercase or numeric sentence keeps its period and word.
    #expect(joint("I said no.", after: "", then: "No one listened.") == "I said no.")
    #expect(joint("I said no.", after: "Earlier, ", then: "No one listened.") == "I said no.")
    #expect(joint("Tell them no.", after: "can you ", then: "No one listened.") == "tell them no.")
    #expect(
      joint("The final count was 10.", after: "", then: "10 people signed up.")
        == "The final count was 10.")
    #expect(
      joint("The final count was 10.", after: "Earlier, ", then: "10 people signed up.")
        == "The final count was 10.")
    #expect(joint("The count was 10", after: "", then: "10 more arrived") == "The count was")

    // Left-seam dedup leaving a single word must not be emptied by right-seam dedup.
    #expect(joint("Send to.", after: "can you send ", then: "to the office") == "to.")

    // Dotted abbreviations stay intact when the prefix before the final letter is not whitespace.
    #expect(joint("Send it U.S.", after: "", then: "S today") == "Send it U.S.")
    #expect(joint("Send it U.S.", after: "", then: "U.S. policy") == "Send it U.S.")
  }

  @Test("Right-seam deduplication matches case-insensitively and normalizes apostrophes")
  func rightSeamApostrophesAndCasing() {
    #expect(joint("We can\u{2019}t.", after: "", then: "can't wait") == "We")
    #expect(joint("We can't", after: "", then: "Can\u{2019}t wait") == "We")
    #expect(joint("Send it TO.", after: "", then: "to the office") == "Send it")
    #expect(joint("We can\u{2019}t.", after: "", then: "can't") == "We can\u{2019}t.")
  }
}
