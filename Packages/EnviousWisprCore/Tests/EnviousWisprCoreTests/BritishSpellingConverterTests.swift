import Foundation
import Testing

@testable import EnviousWisprCore

/// English (UK) American-to-British spelling converter over the shipped VarCon table.
extension TextCleanupSharedCacheTests {
  @Suite("BritishSpellingConverter", .serialized)
  struct BritishSpellingConverterTests {
    struct Case: Sendable, CustomTestStringConvertible {
      let input: String
      let expected: String
      let swaps: Int
      var testDescription: String { input.isEmpty ? "(empty input)" : input }
    }

    static let corpus: [Case] = [
      Case(
        input: "the organization needs to prioritize the review",
        expected: "the organisation needs to prioritise the review", swaps: 2),
      Case(
        input: "can you center the logo and change the color to gray",
        expected: "can you centre the logo and change the colour to grey", swaps: 3),
      Case(
        input: "I realized the analysis was favorable",
        expected: "I realised the analysis was favourable", swaps: 2),
      Case(
        input: "we traveled to the theater on Tuesday",
        expected: "we travelled to the theatre on Tuesday", swaps: 2),
      Case(input: "my mom's neighbor", expected: "my mum's neighbour", swaps: 2),
      Case(
        input: "The organization moved its color printer to the center of the room.",
        expected: "The organisation moved its colour printer to the centre of the room.", swaps: 3),
      Case(
        input: "quick note the defense team apologized for the delay",
        expected: "quick note the defence team apologised for the delay", swaps: 2),
      Case(
        input: "session notes patient reports behavior changes and elevated anxiety",
        expected: "session notes patient reports behaviour changes and elevated anxiety", swaps: 1),
      Case(
        input: "the pediatric ward uses aluminum trays",
        expected: "the paediatric ward uses aluminium trays", swaps: 2),
      Case(
        input: "we canceled the catalog order and labeled the boxes",
        expected: "we cancelled the catalogue order and labelled the boxes", swaps: 3),
      Case(
        input: "that was a humorous rumor about the harbor",
        expected: "that was a humorous rumour about the harbour", swaps: 2),
      Case(input: "my favorite flavors", expected: "my favourite flavours", swaps: 2),
      Case(
        input: "standardize on the hook version in the next refactor",
        expected: "standardise on the hook version in the next refactor", swaps: 1),
      Case(
        input: "the jewelry was in the gray drawer",
        expected: "the jewellery was in the grey drawer", swaps: 2),
      // Sense-dependent words stay as transcribed: the table excludes them.
      Case(
        input: "please check the program and practice the license test",
        expected: "please check the program and practice the license test", swaps: 0),
      Case(
        input: "the meter on the tire and the story of the draft",
        expected: "the meter on the tire and the story of the draft", swaps: 0),
      Case(
        input: "among the things I learned and spelled",
        expected: "among the things I learned and spelled", swaps: 0),
      // Names in mid-sentence stay; the same word at a sentence start converts.
      Case(
        input: "We met at the Kennedy Center on Labor Day.",
        expected: "We met at the Kennedy Center on Labor Day.", swaps: 0),
      Case(
        input: "Color me impressed. Center stage!",
        expected: "Colour me impressed. Centre stage!", swaps: 2),
      Case(
        input: "hello there\nColor matters here",
        expected: "hello there\nColour matters here", swaps: 1),
      Case(input: "Is it Gray or gray?", expected: "Is it Gray or grey?", swaps: 1),
      // Quotations and brackets.
      Case(
        input: "\"Color\" she said. (Center)", expected: "\"Colour\" she said. (Centre)", swaps: 2),
      Case(
        input: "she said \u{201C}color\u{201D} twice",
        expected: "she said \u{201C}colour\u{201D} twice", swaps: 1),
      Case(input: "I love the color.", expected: "I love the colour.", swaps: 1),
      Case(input: "what color? that color!", expected: "what colour? that colour!", swaps: 2),
      Case(
        input: "it said \"the color.\" then", expected: "it said \"the colour.\" then", swaps: 1),
      // Hyphen compounds are prose.
      Case(
        input: "it's color-coded and well-organized",
        expected: "it's colour-coded and well-organised", swaps: 2),
      Case(input: "the gray-blue sky", expected: "the grey-blue sky", swaps: 1),
      // Possessives and apostrophes.
      Case(input: "the organization's plans", expected: "the organisation's plans", swaps: 1),
      Case(
        input: "The neighbor\u{2019}s favorite colors.",
        expected: "The neighbour\u{2019}s favourite colours.", swaps: 3),
      // List items and headings start a sentence.
      Case(
        input: "Plan:\n- Color choices\n* Center the logo\n+ Favorite fonts\n\u{2022} Gray tones",
        expected:
          "Plan:\n- Colour choices\n* Centre the logo\n+ Favourite fonts\n\u{2022} Grey tones",
        swaps: 4),
      Case(
        input: "1) Color first\n2. Center next", expected: "1) Colour first\n2. Centre next",
        swaps: 2),
      Case(input: "## Color guide", expected: "## Colour guide", swaps: 1),
      // A dash or bracket inside a line is not a list marker: the name stays.
      Case(
        input: "we met - Kennedy Center staff", expected: "we met - Kennedy Center staff", swaps: 0),
      Case(input: "see (a) Color Street", expected: "see (a) Color Street", swaps: 0),
      // Case the converter must refuse.
      Case(input: "COLOR and CoLoR stay", expected: "COLOR and CoLoR stay", swaps: 0),
      // Code, paths, addresses, numbers.
      Case(
        input: "open color.js and self.color and my_color",
        expected: "open color.js and self.color and my_color", swaps: 0),
      Case(
        input: "see https://center.io/color for details",
        expected: "see https://center.io/color for details", swaps: 0),
      Case(
        input: "20colors #color $color a=color <color> user@color",
        expected: "20colors #color $color a=color <color> user@color", swaps: 0),
      Case(input: "set color:red then", expected: "set color:red then", swaps: 0),
      Case(input: "the color: here it is", expected: "the colour: here it is", swaps: 1),
      Case(input: "caf\u{00E9}Color stays", expected: "caf\u{00E9}Color stays", swaps: 0),
      // Nothing to convert: identical output.
      Case(
        input: "running fifteen minutes late got stuck on the client call",
        expected: "running fifteen minutes late got stuck on the client call", swaps: 0),
      Case(input: "", expected: "", swaps: 0),
      Case(input: "   ", expected: "   ", swaps: 0),
    ]

    @Test("bundled british-spelling.json resource resolves in Bundle.module")
    func bundledResourceResolves() throws {
      let url = try #require(BritishSpellingConverter.bundledTableURLForDiagnostics)
      #expect(FileManager.default.fileExists(atPath: url.path))
      let converter = try BritishSpellingConverter.load()
      #expect(converter.entryCount > 5_000)
    }

    @Test("strict UK locale matching accepts only en-GB and en_GB")
    func strictUKLocaleMatching() {
      #expect(BritishSpellingConverter.isUKLocale("en-GB"))
      #expect(BritishSpellingConverter.isUKLocale("en_GB"))
      #expect(BritishSpellingConverter.isUKLocale("en-Latn-GB"))
      #expect(BritishSpellingConverter.isUKLocale("  en-GB "))
      #expect(BritishSpellingConverter.isUKLocale(Locale(identifier: "en_GB")))

      #expect(!BritishSpellingConverter.isUKLocale("en-US"))
      #expect(!BritishSpellingConverter.isUKLocale("en_US"))
      #expect(!BritishSpellingConverter.isUKLocale("en-AU"))
      #expect(!BritishSpellingConverter.isUKLocale("en-CA"))
      #expect(!BritishSpellingConverter.isUKLocale("en"))
      #expect(!BritishSpellingConverter.isUKLocale("fr-FR"))
      #expect(!BritishSpellingConverter.isUKLocale("cy-GB"))
      #expect(!BritishSpellingConverter.isUKLocale(""))
      #expect(!BritishSpellingConverter.isUKLocale(nil))
    }

    @Test(
      "labelled corpus produces exact British output without harmful changes", arguments: corpus)
    func corpusCase(_ testCase: Case) throws {
      let converter = try BritishSpellingConverter.load()
      let result = converter.convert(testCase.input)
      #expect(result.text == testCase.expected)
      #expect(result.swaps == testCase.swaps)
    }

    @Test("unchanged text comes back byte for byte and British text is idempotent")
    func unchangedAndIdempotent() throws {
      let converter = try BritishSpellingConverter.load()
      let input = "Plain words, nothing to convert.\n\tTabs  and  spaces stay."
      let result = converter.convert(input)
      #expect(result.swaps == 0)
      #expect(Array(result.text.utf8) == Array(input.utf8))

      let british = "The organisation moved its colour printer to the centre."
      let second = converter.convert(british)
      #expect(second.swaps == 0)
      #expect(second.text == british)
    }

    @Test("custom words and multi-word entries protect matching words while others convert")
    func customWordsProtected() throws {
      let converter = try BritishSpellingConverter.load()
      let entries = [
        CustomWordEntry(word: "Colorize"),
        CustomWordEntry(word: "Kennedy Center"),
        CustomWordEntry(word: "Mom\u{2019}s"),
      ]
      let protected = BritishSpellingConverter.protectedWords(from: entries)
      #expect(protected.contains("colorize"))
      #expect(protected.contains("kennedy center"))
      #expect(protected.contains("center"))
      #expect(protected.contains("mom's"))

      let result = converter.convert(
        "Use Colorize at the center with my mom's favorite color.",
        protectedWords: protected
      )
      #expect(result.text == "Use Colorize at the center with my mom's favourite colour.")
      #expect(result.swaps == 2)
    }

    @Test("protected spans keep snippet sentinels byte for byte including overlapping spans")
    func protectedSpansPreserved() throws {
      let converter = try BritishSpellingConverter.load()
      let sentinel = "EWSNIPcolorab12cd34"
      let result = converter.convert(
        "the color \(sentinel) color",
        protectedSpans: [sentinel]
      )
      #expect(result.text == "the colour \(sentinel) colour")
      #expect(result.swaps == 2)

      let overlapping = converter.convert(
        "x color and color",
        protectedSpans: ["x ", " color"]
      )
      #expect(overlapping.text == "x color and color")
      #expect(overlapping.swaps == 0)
    }

    @Test("non-UK locales load zero entries and en-GB lazy cache evicts on rest")
    func lazyLoadAndRestEviction() {
      BritishSpellingConverter.forgetCache()
      #expect(!BritishSpellingConverter.isDictionaryLoaded)

      for locale in ["en-US", "en_US", "en-AU", "en-CA", "en", "fr-FR"] {
        let cleanup = TextCleanup(options: TextCleanupOptions(language: locale))
        #expect(cleanup.clean("the color at the center") == "the color at the center")
        #expect(!BritishSpellingConverter.isDictionaryLoaded)
      }

      let uk = TextCleanup(options: TextCleanupOptions(language: "en-GB"))
      #expect(uk.clean("the color at the center") == "the colour at the centre")
      #expect(BritishSpellingConverter.isDictionaryLoaded)

      BritishSpellingConverter.forgetCache()
      #expect(!BritishSpellingConverter.isDictionaryLoaded)

      #expect(uk.clean("the favorite flavor") == "the favourite flavour")
      #expect(BritishSpellingConverter.isDictionaryLoaded)
      TextCleanup.rest()
      #expect(!BritishSpellingConverter.isDictionaryLoaded)
    }

    @Test("TextCleanup applies UK spelling after ITN and even when cleanup switches are off")
    func textCleanupIntegrationAndPackBehavior() {
      let userWords = [
        CustomWordEntry(word: "Colorize"),
        CustomWordEntry(word: "Kennedy Center"),
      ]
      let packWords = [
        CustomWordEntry(word: "offense")
      ]

      let active = TextCleanup(
        dictionary: userWords,
        packWords: packWords,
        options: TextCleanupOptions(
          language: "en-GB",
          removeFillers: true,
          spokenPunctuation: true,
          normalizeText: true,
          protectedSentinels: ["EWSNIPcolor01"]
        )
      )
      #expect(
        active.clean(
          "Um, five kilometers from the center for an offense with Colorize EWSNIPcolor01 and favorite color period"
        )
          == "5 kilometres from the center for an offence with Colorize EWSNIPcolor01 and favourite colour."
      )
      #expect(
        active.clean("email john at center dot com about the color")
          == "email john@center.com about the colour"
      )

      let switchesOff = TextCleanup(
        dictionary: userWords,
        packWords: packWords,
        options: TextCleanupOptions(
          language: "en_GB",
          removeFillers: false,
          spokenPunctuation: false,
          normalizeText: false
        )
      )
      #expect(
        switchesOff.clean("Um, five kilometers of favorite color with Colorize and offense.")
          == "Um, five kilometres of favourite colour with Colorize and offence."
      )

      BritishSpellingConverter.forgetCache()
    }

    @Test("protects entire URL, email, file path, and dotted literal tokens")
    func urlEmailPathAndDottedLiteralsProtected() throws {
      let converter = try BritishSpellingConverter.load()
      let input =
        "Check https://example.com/new-color-preview, jane-color-news@example.com, and /tmp/new-color-preview.txt for the favorite color."
      let result = converter.convert(input)
      #expect(
        result.text
          == "Check https://example.com/new-color-preview, jane-color-news@example.com, and /tmp/new-color-preview.txt for the favourite colour."
      )
      #expect(result.swaps == 2)
    }

    @Test("protects Custom Word possessives and plurals across smart and straight apostrophes")
    func customWordPossessivesAndPluralsProtected() throws {
      let converter = try BritishSpellingConverter.load()
      let protected = BritishSpellingConverter.protectedWords(from: [
        CustomWordEntry(word: "Color"),
        CustomWordEntry(word: "Catalog"),
      ])
      let input =
        "Color\u{2019}s account is ready. Check Color's settings, Colors, and Catalogs, plus my favorite flavor."
      let result = converter.convert(input, protectedWords: protected)
      #expect(
        result.text
          == "Color\u{2019}s account is ready. Check Color's settings, Colors, and Catalogs, plus my favourite flavour."
      )
      #expect(result.swaps == 2)
    }

    @Test("protects surnames after abbreviated titles while converting true sentence-start words")
    func abbreviatedTitlesProtectFollowingSurname() throws {
      let converter = try BritishSpellingConverter.load()
      #expect(
        converter.convert("I spoke with Mr. Gray yesterday").text
          == "I spoke with Mr. Gray yesterday"
      )
      #expect(converter.convert("Dr. Gray called").text == "Dr. Gray called")
      #expect(
        converter.convert("It is cool. Gray clouds rolled in.").text
          == "It is cool. Grey clouds rolled in."
      )
      #expect(
        converter.convert("He said \"it.\" Gray clouds rolled in.").text
          == "He said \"it.\" Grey clouds rolled in."
      )
    }

    @Test(
      "preserves sentence-start Title Case proper noun compounds while converting ordinary starts"
    )
    func sentenceStartProperNounCompoundsPreserved() throws {
      let converter = try BritishSpellingConverter.load()
      #expect(
        converter.convert("Labor Day is a holiday for our US team.").text
          == "Labor Day is a holiday for our US team."
      )
      #expect(
        converter.convert("Color Factory makes displays.").text
          == "Color Factory makes displays."
      )
      #expect(converter.convert("Gray Anderson called.").text == "Gray Anderson called.")
      #expect(converter.convert("Gray O'Brien called.").text == "Gray O'Brien called.")
      #expect(converter.convert("Mom I'm running late.").text == "Mum I'm running late.")
      #expect(converter.convert("Color matters here.").text == "Colour matters here.")
    }

    @Test(
      "sentence-start compound rule handles boundaries and converts before acronyms or pronoun I"
    )
    func sentenceStartCompoundBoundariesAndAcronyms() throws {
      let converter = try BritishSpellingConverter.load()
      // Boundaries that should already preserve or convert properly:
      #expect(converter.convert("Honor Roll students.").text == "Honor Roll students.")
      #expect(converter.convert("Color. Something").text == "Colour. Something")
      #expect(converter.convert("Color\nDay").text == "Colour\nDay")
      #expect(converter.convert("Color's role matters.").text == "Colour's role matters.")
      #expect(converter.convert("Gray's Anatomy aired.").text == "Gray's Anatomy aired.")

      // Sentence-start words followed by ALL-CAPS acronyms or pronoun "I" should convert:
      #expect(converter.convert("Color TV is broken.").text == "Colour TV is broken.")
      #expect(converter.convert("Favorite TV show aired.").text == "Favourite TV show aired.")
      #expect(converter.convert("Mom I am running late.").text == "Mum I am running late.")
      #expect(converter.convert("Analyze SQL queries first.").text == "Analyse SQL queries first.")
      #expect(converter.convert("Organize PDFs by date.").text == "Organise PDFs by date.")
    }
  }
}
