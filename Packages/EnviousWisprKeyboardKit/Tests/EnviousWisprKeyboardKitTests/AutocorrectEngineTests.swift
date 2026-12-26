import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

@MainActor
final class AutocorrectEngineTests: XCTestCase {
  private var target: FixtureTextTarget!
  private var engine: TypingEngine!
  private var now: TimeInterval = 200
  /// The layouts and dictionaries below are Apple's iOS 27 keyboard; CI's newest simulator
  /// runtime is iOS 26.5, so the version these tests describe is pinned.
  private var runningSystemMajorVersion = 0

  override func setUp() async throws {
    runningSystemMajorVersion = SystemVersion.major
    SystemVersion.major = 27
    target = FixtureTextTarget()
    target.autocapitalizationType = UITextAutocapitalizationType.none
    let autocorrect = AutocorrectEngine()
    engine = TypingEngine(suggestionExecution: .immediate, target: target, autocorrect: autocorrect)
    engine.width = 393
    engine.clock = { [unowned self] in self.now }
    engine.configureForField()
  }

  override func tearDown() async throws {
    SystemVersion.major = runningSystemMajorVersion
  }

  private func tap(_ kind: KeyKind) {
    let key = engine.layout.key(kind)!
    let center = CGPoint(x: key.frame.midX, y: key.frame.midY)
    engine.touchBegan(id: 1, at: center)
    engine.touchEnded(id: 1, at: center)
    now += 0.45
  }

  private func typeWord(_ word: String) {
    for ch in word {
      if ch.isUppercase {
        tap(.shift)
        tap(.character(ch.lowercased()))
      } else if ch == " " {
        tap(.space)
      } else {
        tap(.character(String(ch)))
      }
    }
  }

  func testFiftyWordAndContextCases() {
    engine.autocorrect.loadLexiconEntries([
      ("omw", "On my way!"),
      ("addr", "123 Market St"),
      ("Kit", "Kit"),
    ])

    // 1–25: Contractions, transpositions, shortcuts, and casing that MUST auto-replace on space.
    let replacements: [(String, String)] = [
      ("i", "I"),
      ("im", "I'm"),
      ("ive", "I've"),
      ("dont", "don't"),
      ("Dont", "Don't"),
      ("DONT", "DON'T"),
      ("cant", "can't"),
      ("wont", "won't"),
      ("didnt", "didn't"),
      ("doesnt", "doesn't"),
      ("isnt", "isn't"),
      ("youre", "you're"),
      ("theyre", "they're"),
      ("thats", "that's"),
      ("oclock", "o'clock"),
      ("teh", "the"),
      ("Teh", "The"),
      ("TEH", "THE"),
      ("taht", "that"),
      ("adn", "and"),
      ("wiht", "with"),
      ("recieve", "receive"),
      ("keybaord", "keyboard"),
      ("iphnoe", "iPhone"),
      ("omw", "On my way!"),
    ]
    for (typed, expected) in replacements {
      let actual = engine.autocorrect.replacementOnSpace(
        beforeInput: typed,
        field: .text,
        autocorrectionType: .default
      )
      XCTAssertEqual(actual?.replacement, expected, "expected \(typed) -> \(expected)")
    }

    // 26–52: Valid English words, ambiguous words, acronyms, PascalCase, shorthand, and non-prose
    // contexts that MUST stay untouched.
    let untouched: [(String, KeyboardFieldKind, UITextAutocorrectionType)] = [
      ("the", .text, .default),
      ("from", .text, .default),
      ("form", .text, .default),
      ("their", .text, .default),
      ("there", .text, .default),
      ("were", .text, .default),
      ("well", .text, .default),
      ("ill", .text, .default),
      ("its", .text, .default),
      ("lets", .text, .default),
      ("running", .text, .default),
      ("late", .text, .default),
      ("tonight", .text, .default),
      ("thx", .text, .default),
      ("pls", .text, .default),
      ("tmrw", .text, .default),
      ("tbh", .text, .default),
      ("idk", .text, .default),
      ("lmao", .text, .default),
      ("ios", .text, .default),
      ("API", .text, .default),
      ("NYC", .text, .default),
      ("MicrophoneKey", .text, .default),
      ("@teh", .text, .default),
      ("https://anoma.ly/teh", .text, .default),
      ("teh", .email, .default),
      ("teh", .url, .default),
      ("teh", .text, .no),
    ]
    for (context, field, mode) in untouched {
      let actual = engine.autocorrect.replacementOnSpace(
        beforeInput: context,
        field: field,
        autocorrectionType: mode
      )
      XCTAssertNil(
        actual,
        "expected \(context) (\(field)) to stay untouched, got \(String(describing: actual))")
    }
  }

  /// The person's own words are never autocorrected away, are spelled their way and are completed
  /// in the strip.
  func testVocabularyWordsAreKeptSpelledYourWayAndCompleted() {
    let engine = stubbed {
      $0.valid = ["deduce", "the"]
      $0.guessTable = ["dedupe": ["deduce"]]
      $0.completionTable = ["ded": ["deduce"]]
    }
    XCTAssertEqual(fix(engine, "dedupe"), "deduce", "not yet in the vocabulary")
    engine.setVocabulary(["dedupe", "GitHub", "Claude Code"])
    XCTAssertNil(fix(engine, "dedupe"))
    XCTAssertNil(fix(engine, "Dedupe"))
    XCTAssertEqual(fix(engine, "github"), "GitHub")
    XCTAssertNil(fix(engine, "GitHub"))
    XCTAssertNil(fix(engine, "GITHUB"))
    XCTAssertEqual(fix(engine, "claude"), "Claude", "a word of a phrase")
    func strip(_ typed: String) -> [String] {
      engine.suggestions(beforeInput: typed, field: .text, autocorrectionType: .default).map(
        \.replacement)
    }
    XCTAssertEqual(strip("dedupe"), ["dedupe"], "no guess for your word")
    XCTAssertEqual(
      strip("ded").dropFirst().first, "dedupe", "completed before the dictionary's words")
    XCTAssertEqual(strip("Cla").dropFirst().first, "Claude Code")
    XCTAssertTrue(engine.ownWords.contains("dedupe"), "Swipe typing reads it")
  }

  func testAmbiguousContractionsSuggestWithoutAutoReplacing() {
    let slots = engine.autocorrect.suggestions(
      beforeInput: "well",
      field: .text,
      autocorrectionType: .default
    )
    XCTAssertEqual(slots.first?.displayText, "“well”")
    XCTAssertEqual(slots.dropFirst().first?.replacement, "we'll")
    XCTAssertEqual(slots.dropFirst().first?.willAutoReplace, false)
  }

  /// Types `text` at the keys' centres into a new field, with the typing model's word pairs,
  /// and returns the field's text.
  private func typedWithContext(
    _ text: String, then: ((TypingEngine) -> Void)? = nil
  ) throws -> String {
    let field = FixtureTextTarget()
    field.autocapitalizationType = UITextAutocapitalizationType.none
    let keys = TypingEngine(
      suggestionExecution: .immediate,
      target: field,
      autocorrect: AutocorrectEngine(checker: SystemTextChecker())
    )
    keys.width = 393
    keys.clock = { [unowned self] in self.now }
    keys.letterOdds = try XCTUnwrap(TypingDecoderModel.bundled)
    keys.configureForField()
    let saved = engine
    engine = keys
    defer { engine = saved }
    typeWord(text)
    then?(keys)
    return field.text
  }

  /// A word the same letters spell
  /// with an apostrophe follows the words around it, as on Apple's keyboard: the word
  /// before decides when it is clear ("yes id" -> "yes I'd", "the id" stays), else the next
  /// word ("well see" -> "we'll see", "well done" stays).
  func testContractionsWithoutTheApostropheFollowTheWordsAroundThem() throws {
    let cases: [(String, String)] = [
      ("id like to go ", "I'd like to go "),
      ("yes id love to ", "yes I'd love to "),
      ("i think id help ", "I think I'd help "),
      ("the id in this ", "the id in this "),
      ("my id is here ", "my id is here "),
      ("ill be there ", "I'll be there "),
      ("shell be here ", "she'll be here "),
      ("the shell is ", "the shell is "),
      ("wed love to ", "we'd love to "),
      ("lets go ", "let's go "),
      ("well see ", "we'll see "),
      ("well done ", "well done "),
      ("as well as ", "as well as "),
      ("till hell freezes over ", "till hell freezes over "),
      ("hell be here ", "he'll be here "),
      ("were going home ", "we're going home "),
      ("they were going home ", "they were going home "),
      ("were you there ", "were you there "),
    ]
    for (typed, expected) in cases {
      XCTAssertEqual(try typedWithContext(typed), expected, typed)
    }
    // Without the typing model nothing changes ("ill" stays a word).
    typeWord("ill be there ")
    XCTAssertEqual(target.text, "ill be there ")
  }

  /// Where grammar allows one reading, "were" and "shed" take their apostrophe, as on Apple's
  /// keyboard, and stay words everywhere else.
  func testWereAndShedTakeTheirApostropheOnlyWhereNothingElseFits() throws {
    let cases: [(String, String)] = [
      ("were running late ", "we're running late "),
      ("were not sure ", "we're not sure "),
      ("i think were lost ", "I think we're lost "),
      ("water it while were away ", "water it while we're away "),
      ("i told him were not going ", "I told him we're not going "),
      ("guess what were having for dinner ", "guess what we're having for dinner "),
      ("she said shed call back ", "she said she'd call back "),
      ("shed rather stay ", "she'd rather stay "),
      ("were the kids asleep ", "were the kids asleep "),
      ("what were you thinking ", "what were you thinking "),
      ("how were the pancakes ", "how were the pancakes "),
      ("some of them were broken ", "some of them were broken "),
      ("people around me were shouting ", "people around me were shouting "),
      ("if i were you ", "if I were you "),
      ("the shed needs a roof ", "the shed needs a roof "),
      ("she shed a tear ", "she shed a tear "),
      ("shed some light on this ", "shed some light on this "),
      ("were all the doors locked ", "were all the doors locked "),
      ("why were shipping costs so high ", "why were shipping costs so high "),
      ("what were shipping costs ", "what were shipping costs "),
      ("the people i thought were coming ", "the people I thought were coming "),
      ("the people i told you were coming ", "the people I told you were coming "),
      ("shed just five pounds ", "shed just five pounds "),
      ("my dogs molt and shed like crazy ", "my dogs molt and shed like crazy "),
    ]
    for (typed, expected) in cases {
      XCTAssertEqual(try typedWithContext(typed), expected, typed)
    }
  }

  /// The words around its/it's, your/you're, there/their/they're and then/than choose between them
  /// when they're clear, at the word's own space or the next word's.
  func testSoundAlikeWordsFollowTheWordsAroundThem() throws {
    let cases: [(String, String)] = [
      ("its a nice day ", "it's a nice day "),
      ("i think its broken ", "I think it's broken "),
      ("the dog wagged its tail ", "the dog wagged its tail "),
      ("winter is on its way ", "winter is on its way "),
      ("your welcome ", "you're welcome "),
      ("i like your car ", "I like your car "),
      ("there going home ", "they're going home "),
      ("their is a dog ", "there is a dog "),
      ("they lost there keys ", "they lost their keys "),
      ("more then that ", "more than that "),
      ("and than we left ", "and then we left "),
      ("youre mother loves you ", "your mother loves you "),
    ]
    for (typed, expected) in cases {
      XCTAssertEqual(try typedWithContext(typed), expected, typed)
    }
    let own = try typedWithContext("you") { _ in
      self.tap(.layerSwitch(.numbers))
      self.tap(.character("'"))
      self.typeWord("re mother ")
    }
    XCTAssertEqual(own, "you're mother ", "an apostrophe you typed yourself stays")
  }

  /// The next word's space revised the word before. As on Apple's keyboard (iOS
  /// 27.2: "well see " became "We’ll see ", and after delete its bubble offered "Well see"),
  /// delete takes only the space and the strip offers both words as typed; tapping it puts
  /// them back, and the words you kept stay.
  func testDeleteAfterARevisionOffersBothWordsBack() throws {
    let revert = KeyboardSuggestion(displayText: "well see", replacement: "well see", kind: .revert)
    let text = try typedWithContext("well see ") { keys in
      XCTAssertEqual(keys.target.documentContextBeforeInput, "we'll see ")
      XCTAssertEqual(keys.suggestions.first, revert)
      keys.deleteBackward()
      XCTAssertEqual(keys.target.documentContextBeforeInput, "well see ")
      XCTAssertTrue(
        keys.suggestions.contains { $0.kind == .secondary && $0.replacement == "we'll see" })
    }
    XCTAssertEqual(text, "well see ")
  }

  /// On Apple's keyboard (iOS 27.2, a text view) delete after "becuase " takes only the space and
  /// shows "Becuase" with an undo arrow; space then keeps "Because ", a letter continues the word
  /// ("Receives"), a second delete takes a letter ("Weir"); a comma is taken like a space ("And,"
  /// -> "And"); the offer comes back when deleting brings the cursor back to the word ("With cat"
  /// -> "With").
  func testDeleteAfterAnAutocorrectionTakesOnlyItsSpaceAsOnApplesKeyboard() {
    func fresh() {
      target = FixtureTextTarget()
      target.autocapitalizationType = UITextAutocapitalizationType.none
      engine = TypingEngine(
        suggestionExecution: .immediate, target: target,
        autocorrect: AutocorrectEngine(checker: SystemTextChecker()))
      engine.width = 393
      engine.clock = { [unowned self] in self.now }
      engine.configureForField()
    }
    let revert = { (typed: String) in
      KeyboardSuggestion(displayText: typed, replacement: typed, kind: .revert)
    }
    fresh()
    typeWord("taht ")
    XCTAssertEqual(target.text, "that ")
    XCTAssertFalse(
      engine.suggestions.contains { $0.kind == .revert }, "not while the space is there")
    tap(.delete)
    XCTAssertEqual(target.text, "that")
    XCTAssertEqual(engine.suggestions.first, revert("taht"))
    tap(.space)
    XCTAssertEqual(target.text, "that ", "space keeps the fix")

    fresh()
    typeWord("recieve ")
    tap(.delete)
    typeWord("s")
    XCTAssertEqual(target.text, "receives")
    XCTAssertNotEqual(engine.suggestions.first?.kind, .revert)
    tap(.delete)
    XCTAssertEqual(engine.suggestions.first, revert("recieve"), "back at the word's end")
    tap(.delete)
    XCTAssertEqual(target.text, "receiv")
    XCTAssertNotEqual(engine.suggestions.first?.kind, .revert)

    fresh()
    typeWord("adn")
    tap(.layerSwitch(.numbers))
    tap(.character(","))
    XCTAssertEqual(target.text, "and,")
    tap(.delete)
    XCTAssertEqual(target.text, "and")
    engine.acceptSuggestion(revert("adn"))
    XCTAssertEqual(target.text, "adn", "the revert puts back neither the comma nor a space")

    fresh()
    typeWord("wiht cat")
    for _ in 0..<4 { tap(.delete) }
    XCTAssertEqual(target.text, "with")
    XCTAssertEqual(
      engine.suggestions.first, revert("wiht"), "deleting back to it brings the offer back")
  }

  func testQwertyAdjacencyPrefersPhysicalNeighbor() {
    let near = AutocorrectEngine.singleEditKeyboardCost(from: "tge", to: "the")!
    let far = AutocorrectEngine.singleEditKeyboardCost(from: "tpe", to: "the")!
    XCTAssertLessThan(near, far, "g is adjacent to h; p is across the keyboard")
    XCTAssertNil(
      AutocorrectEngine.singleEditKeyboardCost(from: "abcdef", to: "abxyef"),
      "two substitutions are rejected")
  }

  // MARK: - Split and punctuated guesses

  /// A deterministic dictionary: `UITextChecker`'s answers vary between iOS versions.
  private final class StubChecker: TextChecking {
    var valid: Set<String> = []
    /// Words the dictionary knows only with their capitals: `valid` lowercases, so it cannot say
    /// this.
    var capitalised: Set<String> = []
    var acceptsEverything = false
    var guessTable: [String: [String]] = [:]
    var completionTable: [String: [String]] = [:]
    func isWordValid(_ word: String) -> Bool {
      acceptsEverything || valid.contains(word.lowercased()) || capitalised.contains(word)
    }
    func guesses(for word: String) -> [String] { guessTable[word.lowercased()] ?? [] }
    func completions(for prefix: String) -> [String] { completionTable[prefix.lowercased()] ?? [] }
  }

  private func stubbed(_ configure: (StubChecker) -> Void) -> AutocorrectEngine {
    let checker = StubChecker()
    configure(checker)
    return AutocorrectEngine(checker: checker)
  }

  private func fix(_ engine: AutocorrectEngine, _ typed: String) -> String? {
    engine.replacementOnSpace(beforeInput: typed, field: .text, autocorrectionType: .default)?
      .replacement
  }

  func testAMissedSpaceBecomesTwoWordsNeverAHyphen() {
    let engine = stubbed {
      $0.valid = ["up", "to", "a", "lot"]
      // UITextChecker lists the hyphenated form first and the spaced one later.
      $0.guessTable = [
        "upto": ["up-to", "updo", "unto", "up to"], "alot": ["a-lot", "lot", "a lot"],
      ]
    }
    XCTAssertEqual(fix(engine, "upto"), "up to")
    XCTAssertEqual(fix(engine, "Upto"), "Up to")
    XCTAssertEqual(fix(engine, "alot"), "a lot", "English \"a\" is a word")
    let slots = engine.suggestions(beforeInput: "upto", field: .text, autocorrectionType: .default)
    XCTAssertEqual(slots.dropFirst().first?.replacement, "up to")
    XCTAssertFalse(
      slots.contains { $0.replacement.contains("-") }, "never offers a hyphen you didn't type")
  }

  func testASplitNeedsTwoWordsYourLettersAndTheSpacedForm() {
    let engine = stubbed {
      $0.valid = ["ab", "cd", "e", "mail", "xy"]
      $0.guessTable = [
        // Only the hyphenated form: the checker doesn't offer the two words.
        "abcd": ["ab-cd"],
        // "zq" isn't a word.
        "xyzq": ["xy-zq", "xy zq"],
        // One letter that isn't "a" or "I" (UITextChecker accepts every letter).
        "bmail": ["b-mail", "b mail"],
        // Not a missed space: the letters changed.
        "emial": ["e-mail", "e mail"],
      ]
    }
    for typed in ["abcd", "xyzq", "bmail", "emial"] {
      XCTAssertNil(fix(engine, typed), "\(typed) stays as typed")
    }
  }

  func testAGuessNeverAddsPunctuationYouDidntType() {
    let engine = stubbed {
      $0.valid = ["ok"]
      $0.guessTable = ["tbq": ["t.b.q", "tb-q", "tbq."], "wnot": ["w.not", "won't"]]
    }
    XCTAssertNil(fix(engine, "tbq"))
    XCTAssertEqual(fix(engine, "wnot"), "won't", "a contraction's apostrophe is part of the word")
    let slots = engine.suggestions(beforeInput: "tbq", field: .text, autocorrectionType: .default)
    XCTAssertFalse(slots.contains { $0.replacement.contains(".") || $0.replacement.contains("-") })
  }

  private func fix(_ engine: AutocorrectEngine, before: String) -> String? {
    engine.replacementOnSpace(beforeInput: before, field: .text, autocorrectionType: .default)?
      .replacement
  }

  func testTheSystemDictionarySplitsAMissedSpace() {
    // iOS 27's UITextChecker guesses "never mind" and "never-mind" for this.
    XCTAssertEqual(fix(engine.autocorrect, "nevermind"), "never mind")
    XCTAssertNotEqual(fix(engine.autocorrect, "eachother")?.contains("-"), true)
  }

  // MARK: - Completions

  private func strip(_ engine: AutocorrectEngine, _ typed: String) -> [String] {
    engine.suggestions(beforeInput: typed, field: .text, autocorrectionType: .default).map(
      \.replacement)
  }

  func testCompletionsKeepTheDictionarysFrequencyOrderAheadOfYourContacts() {
    let engine = stubbed {
      $0.valid = ["zo"]
      // Most probable first, as UITextChecker lists them; not by length or alphabet.
      $0.completionTable = ["zo": ["zone", "zoo", "zombie", "zones"]]
    }
    engine.loadLexiconEntries([
      ("Zorbin", "Zorbin"), ("Zoltrax", "Zoltrax"), ("zoeticket", "zoeticket"),
    ])
    XCTAssertEqual(strip(engine, "zo"), ["zo", "zone", "zoo"])
    XCTAssertEqual(
      strip(engine, "Zo"), ["Zo", "Zone", "Zoo"],
      "a capital at the start of a sentence still means words first")
  }

  /// A fix can bring the capital of where it came from: a guess iOS knows capitalised, or a
  /// Contacts name that is also a word ("Bell"). Apple's keyboard writes the word as the sentence
  /// needs it, and keeps the capital of a name the dictionary knows only capitalised ("Taylor").
  func testAFixBringsNoCapitalOfItsOwnMidSentence() {
    let engine = stubbed {
      $0.valid = ["hello", "hell", "bell", "belt"]
      $0.capitalised = ["Taylor"]
      $0.guessTable = ["helli": ["Hello", "hell"], "taylr": ["Taylor"]]
      $0.completionTable = ["bel": ["belt"]]
    }
    engine.loadLexiconEntries([("Bell", "Bell"), ("Kate", "Kate")])
    XCTAssertEqual(fix(engine, "myem helli"), "hello")
    XCTAssertEqual(fix(engine, "Helli"), "Hello", "a capital you typed stays")
    XCTAssertEqual(fix(engine, "so taylr"), "Taylor", "a name keeps its capital")
    XCTAssertEqual(strip(engine, "myem helli"), ["helli", "hello", "hell"])
    XCTAssertEqual(
      strip(engine, "so bel"), ["bel", "belt", "bell"], "a contact Bell, offered as the word")
    XCTAssertEqual(strip(engine, "so Bel"), ["Bel", "Belt", "Bell"])
  }

  /// Contacts names and text replacements that are also common words stay lowercase mid-sentence,
  /// while a name the dictionary knows only capitalised, a text replacement's phrase and one of the
  /// person's own words keep their capitals.
  func testCommonWordsStayLowercaseAndOwnWordsKeepTheirCapitals() {
    let engine = stubbed {
      $0.valid = ["world", "will", "swift", "thanks"]
      $0.capitalised = ["Kate"]
    }
    engine.loadLexiconEntries([
      ("World", "World"), ("Will", "Will"), ("Kate", "Kate"), ("thx", "Thanks"),
    ])
    engine.setVocabulary(["Swift"])
    XCTAssertEqual(engine.withoutStrayCapital("Swift", typed: ""), "Swift")
    XCTAssertEqual(engine.withoutStrayCapital("World", typed: ""), "world")
    XCTAssertEqual(engine.withoutStrayCapital("Kate", typed: ""), "Kate")
    XCTAssertEqual(strip(engine, "so wor"), ["wor", "world"])
    XCTAssertEqual(strip(engine, "so thx"), ["thx", "Thanks"])
    XCTAssertEqual(fix(engine, "so swift"), "Swift")
  }

  func testNamesComeLastUnlessYouTypedACapital() {
    let engine = stubbed {
      $0.valid = ["qu"]
      $0.completionTable = ["qu": ["Quilla", "quip", "quiz"]]
    }
    engine.loadLexiconEntries([("Quorvent", "Quorvent"), ("qubitly", "qubitly")])
    XCTAssertEqual(strip(engine, "qu"), ["qu", "quip", "quiz"])
    XCTAssertEqual(
      strip(engine, "Qu"), ["Qu", "Quilla", "Quip"], "you typed a capital: names keep their place")

    // With fewer dictionary words, your own lowercase word comes before a name.
    let few = stubbed {
      $0.valid = ["qu"]
      $0.completionTable = ["qu": ["Quilla", "quip"]]
    }
    few.loadLexiconEntries([("Quorvent", "Quorvent"), ("qubitly", "qubitly")])
    XCTAssertEqual(strip(few, "qu"), ["qu", "quip", "qubitly"])
    XCTAssertEqual(strip(few, "Qu"), ["Qu", "Quilla", "Quip"])
    // Nothing else: a contact's name is still offered.
    let names = stubbed { $0.valid = ["qu"] }
    names.loadLexiconEntries([("Quorvent", "Quorvent")])
    XCTAssertEqual(strip(names, "qu"), ["qu", "Quorvent"])
  }

  func testTheStripNeverRepeatsWhatYouTyped() {
    let engine = stubbed {
      $0.valid = ["k", "kay"]
      $0.completionTable = ["k": ["k", "know", "keep"], "kay": ["kay", "kayak"]]
    }
    XCTAssertEqual(strip(engine, "k"), ["k", "know", "keep"], "one letter gets completions too")
    XCTAssertEqual(strip(engine, "kay"), ["kay", "kayak"])
    XCTAssertEqual(strip(engine, "Kay"), ["Kay", "Kayak"])
    XCTAssertEqual(
      strip(engine, "kq"), ["kq"], "nothing to offer: only the left slot, not a second copy")
    XCTAssertEqual(
      engine.suggestions(beforeInput: "kq", field: .text, autocorrectionType: .default).map(\.kind),
      [.keepLiteral]
    )
  }

  func testTheSystemDictionaryRanksCommonWordsFirst() {
    // iOS 27's UITextChecker lists "b" as but, be, because… and "th" as the, they, that's….
    XCTAssertEqual(Array(strip(engine.autocorrect, "b").dropFirst()), ["but", "be"])
    XCTAssertEqual(strip(engine.autocorrect, "th").dropFirst().first, "the")
    XCTAssertEqual(strip(engine.autocorrect, "Th").dropFirst().first, "The")
  }

  func testShortCompletionsFollowThePhraseAndKeepTheTypedCase() throws {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    for (prefix, expected) in [("I would li", "like"), ("I would Li", "Like")] {
      let strip = engine.autocorrect.suggestions(
        beforeInput: prefix, field: .text, autocorrectionType: .default, predictionModel: model
      )
      XCTAssertEqual(strip.dropFirst().first?.replacement, expected)
      XCTAssertFalse(strip.contains { $0.willAutoReplace })
    }
  }

  // MARK: - Spatial autocorrect (the bundled models)

  private func useDecoder() throws {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    engine.autocorrect.decoder = TypingDecoder(model: model)
  }

  private func tap(at point: CGPoint) {
    engine.touchBegan(id: 1, at: point)
    engine.touchEnded(id: 1, at: point)
    now += 0.2
  }

  /// Types `word` at the keys' centres, except an "o" written as "^" lands low, just inside
  /// the k key (where hurried o taps go astray), then a space.
  private func typeTaps(_ word: String) {
    for ch in word {
      if ch == "^" {
        let o = engine.layout.key(.character("o"))!.frame
        let k = engine.layout.key(.character("k"))!.frame
        let point = CGPoint(x: o.midX - 8, y: k.minY + 4)
        XCTAssertEqual(engine.layout.hitTest(point)?.kind, .character("k"))
        tap(at: point)
      } else {
        let key = engine.layout.key(.character(String(ch)))!.frame
        tap(at: CGPoint(x: key.midX, y: key.midY))
      }
    }
    tap(.space)
  }

  /// A slash takes one of Spatial autocorrect's readings only when the taps landed near
  /// enough the fix's keys to have meant them: a tap squarely on a key may be a name.
  func testASlashTakesAReadingOnlyWhenItsTapsLandedNearItsKeys() throws {
    try useDecoder()
    func typed(_ word: String, slip: (index: Int, toward: Character, by: CGFloat)? = nil) -> String
    {
      while target.hasText { target.deleteBackward() }
      engine.configureForField()
      for (i, ch) in word.enumerated() {
        let key = engine.layout.key(.character(String(ch)))!.frame
        var point = CGPoint(x: key.midX, y: key.midY)
        if let slip, slip.index == i {
          let other = engine.layout.key(.character(String(slip.toward)))!.frame
          point = CGPoint(
            x: point.x + (other.midX - point.x) * slip.by,
            y: point.y + (other.midY - point.y) * slip.by)
        }
        tap(at: point)
      }
      tap(.layerSwitch(.numbers))
      tap(.character("/"))
      return target.text
    }
    XCTAssertEqual(typed("wotk", slip: (2, "r", 0.45)), "work/", "the t tap landed almost on r")
    XCTAssertEqual(typed("wotk"), "wotk/", "squarely on t")
    XCTAssertEqual(typed("src"), "src/")
    XCTAssertEqual(typed("usr"), "usr/", "never a letter added")
    XCTAssertEqual(typed("alot"), "alot/", "never a missed space")
    XCTAssertEqual(typed("teh"), "the/", "English's own table of sure fixes still applies")
    XCTAssertEqual(typed("dont"), "don't/")
  }

  /// A misspelling typed as it was meant: the letter meant is nowhere near the one typed, so
  /// no reading of the taps is a word, and the dictionary's first guess, one letter changed
  /// and a common word, goes in. Short words, names and words near no common word stay.
  func testSpatialAutocorrectHandsAMisspellingItCantReadToTheDictionary() throws {
    try useDecoder()
    /// `off`: how far from their keys' centres the letters' taps land, in points.
    func typed(_ text: String, off: CGFloat = 0) -> String {
      while target.hasText { target.deleteBackward() }
      engine.configureForField()
      for ch in text {
        // Marks come from the 123 page; a space after one goes back to the letters.
        let onLetters = ch.isLetter || ch == " "
        if onLetters, engine.layout.layer != .letters, ch != " " { tap(.layerSwitch(.letters)) }
        if !onLetters, engine.layout.layer == .letters { tap(.layerSwitch(.numbers)) }
        if ch.isLetter, off != 0 {
          if ch.isUppercase { tap(.shift) }
          let frame = engine.layout.key(.character(ch.lowercased()))!.frame
          tap(at: CGPoint(x: frame.midX + off, y: frame.midY + off))
        } else if onLetters {
          typeWord(String(ch))
        } else {
          tap(.character(String(ch)))
        }
      }
      return target.text
    }
    XCTAssertEqual(typed("independant "), "independent ")
    XCTAssertEqual(typed("irrelivant "), "irrelevant ")
    // A sentence's first word, cased as typed: its taps a point off their keys' centres, as
    // a thumb's are. Dead on the centres a capitalised word nothing knows is read as a name
    // you meant, and stays (`TypingDecoder.areCentered`).
    XCTAssertEqual(typed("Independant ", off: 1), "Independent ", "cased as typed")
    XCTAssertEqual(typed("Independant "), "Independant ", "a precise unknown name")
    XCTAssertEqual(typed("so (independant "), "so (independent ", "after an opening mark too")
    // Nothing near a common word: left as typed, as before.
    XCTAssertEqual(typed("zorblatix "), "zorblatix ")
    XCTAssertEqual(typed("kubectl "), "kubectl ")
    // Under eight letters a word has too many neighbours, and so has a name: left alone.
    XCTAssertEqual(typed("fadil "), "fadil ")
    XCTAssertEqual(typed("casilda "), "casilda ")
    XCTAssertEqual(
      typed("see Independant "), "see Independant ",
      "a capital typed by hand mid-sentence says a name")
    // Glued to a mark before it, it may be part of something else.
    XCTAssertEqual(typed("ok,independant "), "ok,independant ")
    // Kept once: never again this session.
    XCTAssertEqual(typed("independant "), "independent ")
    tap(.delete)
    engine.acceptSuggestion(engine.suggestions[0])
    tap(.space)
    XCTAssertEqual(target.text, "independant ")
    typeWord("independant ")
    XCTAssertEqual(target.text, "independant independant ", "kept: left alone for the session")
  }
  func testSpatialAutocorrectReadsTapsWithTheWordBefore() throws {
    try useDecoder()
    for word in ["we", "need", "t^"] { typeTaps(word) }
    XCTAssertEqual(target.text, "we need to ", "a two-letter slip after \"need\"")
    for word in ["and", "seeh^w"] { typeTaps(word) }
    XCTAssertEqual(target.text, "we need to and see how ", "a missed space with a slip inside")
  }

  func testSpatialAutocorrectLeavesWordsTypedRight() throws {
    try useDecoder()
    for word in ["come", "and", "miss", "the", "quiz"] { typeTaps(word) }
    XCTAssertEqual(target.text, "come and miss the quiz ")
  }

  func testACommonBigramDoesNotSwallowADistinctWellAimedTap() throws {
    engine.width = 402
    try useDecoder()
    engine.letterOdds = engine.autocorrect.decoder?.model
    target.insertText("I promised ")
    // These three taps read "tom". "Promised to" is common, but the m was neither a
    // repeat nor a touch between the neighbouring keys.
    for (letter, dx, dy) in [("t", -7.2, 6.6), ("o", 14.5, 12.5), ("m", -10.0, 3.9)] {
      let key = try XCTUnwrap(engine.layout.key(.character(letter)))
      tap(at: CGPoint(x: key.frame.midX + dx, y: key.frame.midY + dy))
    }
    tap(.space)
    XCTAssertEqual(target.text.lowercased(), "i promised tom ")
  }

  /// The models' word lists are lowercase: a name or day typed in lowercase is still a
  /// word, capitalised as the dictionary path does, never "may" or "money".
  func testSpatialAutocorrectCapitalisesANameTypedInLowercase() throws {
    try useDecoder()
    for word in ["see", "mary", "on", "monday", "in", "boston"] { typeTaps(word) }
    XCTAssertEqual(target.text, "see Mary on Monday in Boston ")
  }

  func testSpatialAutocorrectKnowsYourOwnWords() throws {
    try useDecoder()
    engine.autocorrect.loadLexiconEntries([("Zorbix", "Zorbix")])
    typeTaps("zorbiz")
    typeTaps("zorbix")
    XCTAssertEqual(
      target.text, "Zorbix zorbix ", "a slip in a name from Contacts, and the name typed right")
  }

  /// "i'm", "i'll", "i've" and "i'd" typed with the apostrophe take their capital on space, as "im"
  /// and "id" do, with smart quotes too (their ’ ends a token).
  func testPronounContractionsTypedWithTheirApostropheTakeTheirCapital() {
    func type(_ text: String) {
      for ch in text {
        if ch == "'" {
          tap(.layerSwitch(.numbers))
          tap(.character("'"))
          if engine.layout.layer != .letters { tap(.layerSwitch(.letters)) }
        } else {
          typeWord(String(ch))
        }
      }
    }
    type("so i'm in and i'd go ")
    target.smartQuotesType = .default
    type("i'll say i've ")
    XCTAssertEqual(target.text, "so I'm in and I'd go I\u{2019}ll say I\u{2019}ve ")
  }

  /// A word of someone's own in capitals ("DONT", from Contacts) is offered by the strip and never
  /// put in by space for a lowercase slip: space puts in the next reading that clears the margin
  /// ("don't") or leaves what was typed. Names and your vocabulary's spellings still go in.
  func testSpatialAutocorrectOffersYourWordsInCapitalsWithoutPuttingThemIn() throws {
    try useDecoder()
    engine.autocorrect.loadLexiconEntries([
      ("DONT", "DONT"), ("ZORBIX", "ZORBIX"), ("Quorvent", "Quorvent"),
    ])
    for letter in "dpnt" { tapCentre(letter) }
    XCTAssertTrue(engine.suggestions.contains { $0.replacement == "DONT" }, "offered in the strip")
    tap(.space)
    for word in ["zorbiz", "quorvemt"] { typeTaps(word) }
    XCTAssertEqual(target.text, "don't zorbiz Quorvent ")
    let autocorrect = engine.autocorrect
    XCTAssertTrue(autocorrect.isOwnCapitals("McQuorv", typed: "mcquorc"), "capitals inside")
    XCTAssertFalse(autocorrect.isOwnCapitals("DONT", typed: "DPNT"), "typed in capitals")
    autocorrect.setVocabulary(["GitHub"])
    XCTAssertFalse(
      autocorrect.isOwnCapitals("GitHub", typed: "githib"), "your vocabulary's spelling")
  }

  /// The other side of the same slip: the next word's first letter hit the space bar.
  func testAFirstLetterOnTheSpaceBarComesBackWithTheDoubleSpacePeriodOff() throws {
    try useDecoder()
    engine.letterOdds = engine.autocorrect.decoder?.model
    engine.options = TypingOptions(typesPeriodOnDoubleSpace: false)
    let space = engine.layout.key(.space)!
    let c = engine.layout.key(.character("c"))!.frame
    for ch in "grab" { tapCentre(ch) }
    tap(at: CGPoint(x: space.frame.midX, y: space.frame.midY))
    tap(at: CGPoint(x: c.midX, y: space.hitFrame.minY + 1))
    XCTAssertEqual(target.text, "grab  ")
    for ch in "offee" { tapCentre(ch) }
    tap(at: CGPoint(x: space.frame.midX, y: space.frame.midY))
    XCTAssertEqual(target.text, "grab coffee ")
  }

  /// A letter that hit the space bar goes back to its word only with Autocorrect on, with or
  /// without the double space period.
  func testTheTypingSwitchesAroundALetterOnTheSpaceBar() throws {
    try useDecoder()
    engine.letterOdds = engine.autocorrect.decoder?.model
    let space = engine.layout.key(.space)!
    // "agai", an n that hit the space bar's top edge, then a real space.
    func typeAgain() {
      for ch in "try" { tapCentre(ch) }
      tap(at: CGPoint(x: space.frame.midX, y: space.frame.midY))
      for ch in "agai" { tapCentre(ch) }
      let n = engine.layout.key(.character("n"))!.frame
      tap(at: CGPoint(x: n.midX, y: space.hitFrame.minY + 1))
      tap(at: CGPoint(x: space.frame.midX, y: space.frame.midY))
      now += 1
    }
    engine.options = TypingOptions(typesPeriodOnDoubleSpace: false)
    typeAgain()
    XCTAssertEqual(target.text, "try again ")
    engine.options = TypingOptions(autocorrects: false)
    typeAgain()
    XCTAssertEqual(target.text, "try again try agai. ")
    engine.options = TypingOptions(autocorrects: false, typesPeriodOnDoubleSpace: false)
    typeAgain()
    XCTAssertEqual(target.text, "try again try agai. try agai  ")
  }

  private func tapCentre(_ letter: Character) {
    let key = engine.layout.key(.character(String(letter)))!.frame
    tap(at: CGPoint(x: key.midX, y: key.midY))
  }

  /// A space tapped as the b, n, v or c above the space bar is read as one wherever on the key it
  /// lands (the system keyboard turns "ofbthe" into "of the" at the key's centre too), and a missed
  /// space splits the words, with "i" a capital.
  func testASpaceTappedAsALetterAboveTheSpaceBarOrMissedSplitsTheWords() throws {
    try useDecoder()
    typeTaps("is")
    typeTaps("this")
    for letter in ["b", "n", "v", "c"] {
      for dy: CGFloat in [0, -8, 10] {
        for ch in "of" { tapCentre(ch) }
        let key = engine.layout.key(.character(letter))!.frame
        let point = CGPoint(x: key.midX, y: key.midY + dy)
        XCTAssertEqual(engine.layout.hitTest(point)?.kind, .character(letter))
        tap(at: point)
        typeTaps("the")
        XCTAssertTrue(target.text.hasSuffix(" of the "), "\(letter) \(dy): \(target.text)")
      }
    }
    typeTaps("iwant")
    XCTAssertTrue(target.text.hasSuffix(" I want "), target.text)
    typeTaps("lookat")
    XCTAssertTrue(target.text.hasSuffix(" look at "), target.text)
    // A closing mark from the 123 page reads the word's taps as space does.
    for ch in "ofthe" { tapCentre(ch) }
    tap(.layerSwitch(.numbers))
    tap(.character("."))
    XCTAssertTrue(target.text.hasSuffix(" of the."), target.text)
    tap(.space)
    // A word with a bottom-row letter stays one word.
    for word in ["number", "cabin", "seven", "become"] { typeTaps(word) }
    XCTAssertTrue(target.text.hasSuffix(" number cabin seven become "), target.text)
  }

  /// A letter that hits the space bar's top edge right after or before the real space goes back into
  /// its word instead of making a period ("grab. offee" is "grab coffee"). Two spaces tapped well inside
  /// the bar always make one.
  func testALetterOnTheSpaceBarNextToASpaceMakesNoPeriod() throws {
    try useDecoder()
    engine.letterOdds = engine.autocorrect.decoder?.model
    let space = engine.layout.key(.space)!
    func edgeSpace(under letter: Character) {
      let key = engine.layout.key(.character(String(letter)))!.frame
      tap(at: CGPoint(x: key.midX, y: space.hitFrame.minY + 1))
    }
    // `typeTaps` pauses after a word for longer than the double-space shortcut allows.
    func type(_ text: String) {
      for ch in text {
        if ch == " " {
          tap(at: CGPoint(x: space.frame.midX, y: space.frame.midY))
        } else {
          tapCentre(ch)
        }
      }
    }
    type("grab ")
    edgeSpace(under: "c")
    XCTAssertEqual(target.text, "grab. ")
    type("offee ")
    XCTAssertEqual(target.text, "grab coffee ")
    tap(.delete)
    engine.acceptSuggestion(engine.suggestions[0])
    XCTAssertEqual(target.text, "grab. offee", "the revert puts back what was typed")

    type(" we ")
    edgeSpace(under: "c")
    type("ant ")
    XCTAssertTrue(target.text.hasSuffix(" we can't "), target.text)

    type("agai")
    edgeSpace(under: "n")
    type(" ")
    XCTAssertTrue(target.text.hasSuffix(" can't again "), target.text)
    tap(.delete)
    engine.acceptSuggestion(engine.suggestions[0])
    XCTAssertTrue(target.text.hasSuffix(" can't agai"), "the revert: \(target.text)")

    type(" your  all ")
    XCTAssertTrue(target.text.hasSuffix(" your. all "), "two real spaces: \(target.text)")

    // A word of its own after a period stays, unless the two words often go together.
    type("hurts ")
    edgeSpace(under: "c")
    type("ant ")
    XCTAssertTrue(target.text.hasSuffix(" hurts. ant "), target.text)
    type("call ")
    edgeSpace(under: "b")
    type("ack ")
    XCTAssertTrue(target.text.hasSuffix(" call back "), target.text)

    // Inside a word too, when autocorrect already changed the first half ("look g", "than ks").
    type("looki")
    edgeSpace(under: "n")
    type("g ")
    XCTAssertTrue(target.text.hasSuffix(" looking "), target.text)
    XCTAssertNil(engine.finishedWord?.tapped, "the g's key alone isn't the whole word's")
    type("tha")
    edgeSpace(under: "n")
    type("ks ")
    XCTAssertTrue(target.text.hasSuffix(" thanks "), target.text)
    type("ofthe ")
    XCTAssertTrue(target.text.hasSuffix(" of the "), target.text)
    XCTAssertNil(engine.finishedWord?.tapped, "the keys of two words aren't the second's")

    // The slip is forgotten once its space is deleted, even when another takes its place.
    type("grab ")
    edgeSpace(under: "c")
    tap(.delete)
    type(" offee ")
    XCTAssertFalse(target.text.hasSuffix(" grab coffee "), target.text)
  }

  /// A space tapped at the space bar's top edge, under a letter the word needed, joins the words at
  /// the next word's space, as the system keyboard does ("deli ate" -> "delicate"); one tapped well
  /// inside the bar never does, and the strip's revert puts back both words.
  func testASpaceTappedAtTheSpaceBarsEdgeForALetterJoinsTheWords() throws {
    try useDecoder()
    engine.letterOdds = engine.autocorrect.decoder?.model
    let space = engine.layout.key(.space)!
    func edgeSpace(under letter: Character) {
      let key = engine.layout.key(.character(String(letter)))!.frame
      let point = CGPoint(x: key.midX, y: space.hitFrame.minY + 1)
      XCTAssertEqual(engine.layout.hitTest(point)?.kind, .space)
      tap(at: point)
    }
    typeTaps("the")
    for ch in "deli" { tapCentre(ch) }
    edgeSpace(under: "c")
    typeTaps("ate")
    XCTAssertEqual(target.text, "the delicate ")
    tap(.delete)
    XCTAssertEqual(target.text, "the delicate", "delete takes only the space")
    XCTAssertEqual(engine.suggestions.first?.kind, .revert)
    engine.acceptSuggestion(engine.suggestions[0])
    XCTAssertEqual(target.text, "the deli ate", "the revert puts back both words")

    tap(.space)
    typeTaps("so")
    for ch in "ha" { tapCentre(ch) }
    edgeSpace(under: "n")
    typeTaps("ded")
    XCTAssertTrue(target.text.hasSuffix(" so handed "), target.text)

    for ch in "deli" { tapCentre(ch) }
    tap(.space)
    typeTaps("ate")
    XCTAssertTrue(target.text.hasSuffix(" deli ate "), "a space inside the bar: \(target.text)")

    // Two words space would fix on their own stay two ("i dkdnt" is "I didn't", never one word).
    tapCentre("i")
    edgeSpace(under: "b")
    typeTaps("didnt")
    XCTAssertTrue(target.text.hasSuffix(" I didn't "), target.text)
  }

  /// A missed space with a slip in the second word, when the whole run is no word and no
  /// dictionary's: the fallback reads the rest alone ("specialchsracter" -> "special
  /// character").
  func testAMissedSpaceWithASlipInTheSecondWordStillSplits() throws {
    try useDecoder()
    for (typed, fixed) in [
      ("specialchsracter", "special character "),
      ("goodmotning", "good morning "),
      ("nextwerk", "next week "),
      ("lookingforwsrd", "looking forward "),
      ("emailaddtess", "email address "),
    ] {
      typeTaps(typed)
      XCTAssertEqual(target.text, fixed, typed)
      while target.hasText { target.deleteBackward() }
      engine.configureForField()
    }
  }

  /// Three or more words typed with no spaces are read as words, every one spelled as
  /// typed ("seeyoutomorrow").
  func testWordsTypedWithNoSpacesAreReadAsWords() throws {
    try useDecoder()
    for (typed, fixed) in [
      ("seeyoutomorrow", "see you tomorrow "),
      ("thankyouverymuch", "thank you very much "),
      ("haveaniceday", "have a nice day "),
      ("inthemorning", "in the morning "),
    ] {
      typeTaps(typed)
      XCTAssertEqual(target.text, fixed, typed)
      while target.hasText { target.deleteBackward() }
      engine.configureForField()
    }
  }

  /// The fallback never turns a word the decoder already reads as one back into two
  /// ("understsnd" -> "understand").
  func testAOneWordTypoStaysOneWord() throws {
    try useDecoder()
    for (typed, fixed) in [("understsnd", "understand "), ("informstion", "information ")] {
      typeTaps(typed)
      XCTAssertEqual(target.text, fixed, typed)
      while target.hasText { target.deleteBackward() }
      engine.configureForField()
    }
  }

  /// A run the dictionary knows is never split by the fallback, even when its words alone
  /// cost less than the valid literal would: "in the morning" costs 20.5 without its
  /// spaces, under the 22.5 a valid unknown word costs, so only the guard keeps
  /// "inthemorning" as typed.
  func testTheFallbackNeverSplitsAWordTheDictionaryAccepts() throws {
    let checker = StubChecker()
    checker.valid = ["inthemorning"]
    target = FixtureTextTarget()
    target.autocapitalizationType = UITextAutocapitalizationType.none
    engine = TypingEngine(
      suggestionExecution: .immediate,
      target: target,
      autocorrect: AutocorrectEngine(checker: checker)
    )
    engine.width = 393
    engine.clock = { [unowned self] in self.now }
    engine.configureForField()
    try useDecoder()
    typeTaps("inthemorning")
    XCTAssertEqual(target.text, "inthemorning ")
  }

  /// A one-word typo is not read as a word and a rare one ("tommorow" as "tom morrow"):
  /// without the missed spaces the two words are less likely than the run, so the fallback
  /// declines. The keyboard's deterministic fix still puts "tomorrow" in.
  func testTheFallbackDoesNotSplitAOneWordTypo() throws {
    try useDecoder()
    let decoder = try XCTUnwrap(engine.autocorrect.decoder)
    let keys = try XCTUnwrap(TypingDecoder.Keys(layout: engine.layout))
    let taps = try "tommorow".map { try XCTUnwrap(keys.centres[$0]) }
    let decision = try XCTUnwrap(
      decoder.decide(
        taps: taps, typed: "tommorow", previous: nil, literalIsValid: false, keys: keys)
    )
    XCTAssertNil(decision.replacement)
    XCTAssertFalse(decision.readings.contains { $0.text == "tom morrow" })
    typeTaps("tommorow")
    XCTAssertFalse(target.text.contains("tom morrow"))
    XCTAssertEqual(target.text, "tomorrow ")
  }

  /// A reading that only missed the margin still says what the taps read: the fallback
  /// ("the her on") may not overrule the likelier "the heron" just because it failed by
  /// less than the margin.
  func testTheFallbackDoesNotOverruleALikelierReading() throws {
    try useDecoder()
    let decoder = try XCTUnwrap(engine.autocorrect.decoder)
    let keys = try XCTUnwrap(TypingDecoder.Keys(layout: engine.layout))
    let taps = try "theheron".map { try XCTUnwrap(keys.centres[$0]) }
    let decision = try XCTUnwrap(
      decoder.decide(
        taps: taps, typed: "theheron", previous: nil, literalIsValid: false, keys: keys)
    )
    XCTAssertNil(decision.replacement)
    XCTAssertEqual(decision.readings.first?.text, "the heron")
    XCTAssertFalse(decision.readings.contains { $0.text == "the her on" })
  }

  /// The strip offers a fallback reading before space puts it in.
  func testTheStripOffersTheFallbackReading() throws {
    try useDecoder()
    XCTAssertTrue(stripAfterTaps("specialchsracter").contains("special character"))
  }

  func testSpatialAutocorrectReadsAnETappedHighOnTheStripAsThe() throws {
    try useDecoder()
    typeTaps("on")
    for letter in ["t", "h"] {
      let key = engine.layout.key(.character(letter))!.frame
      engine.touchBegan(id: 1, at: CGPoint(x: key.midX, y: key.midY))
      engine.touchEnded(id: 1, at: CGPoint(x: key.midX, y: key.midY))
      now += 0.1
    }
    let e = engine.layout.key(.character("e"))!.frame
    let aimedHigh = CGPoint(x: e.midX, y: engine.layout.stripFrame.maxY - 6)
    XCTAssertTrue(engine.takesStripTouch(at: aimedHigh))
    tap(at: aimedHigh)
    tap(.space)
    XCTAssertEqual(target.text, "on the ")
  }

  // MARK: - Offensive words

  func testTheBundledListLeavesAnatomyAlone() {
    let words = OffensiveWords.bundled
    for word in ["fuck", "damn", "Shit"] { XCTAssertTrue(words.blocks(word)) }
    for word in ["penis", "vagina", "anus", "sex", "suck", "rape", "escort", "scat", "xx"] {
      XCTAssertFalse(
        words.blocks(word), "\(word) is an everyday, anatomy, medical or reporting word")
    }
    XCTAssertTrue(words.blocks("blow job"), "an expression")
    XCTAssertTrue(words.blocks("job", after: "blow"), "an expression's second word after its first")
    XCTAssertFalse(words.blocks("blow"), "an expression's words alone are fine")
    XCTAssertFalse(words.blocks("job", after: "a"))
    XCTAssertTrue(words.blocks("the shit"), "a listed word inside a split")
  }

  func testAnExpressionIsBlockedOnlyAfterItsFirstWord() {
    let autocorrect = stubbed {
      $0.valid = ["blow", "a", "jo", "job", "joke"]
      $0.completionTable = ["jo": ["job", "joke"]]
    }
    XCTAssertEqual(Array(strip(autocorrect, "blow jo").dropFirst()), ["joke"])
    XCTAssertEqual(Array(strip(autocorrect, "a jo").dropFirst()), ["job", "joke"])
  }

  func testSwearWordsAreNeverGuessedOrCompleted() {
    let autocorrect = stubbed {
      $0.valid = ["ship", "duck", "fuchsia"]
      $0.guessTable = ["shiy": ["shit", "ship"]]
      $0.completionTable = ["fuc": ["fuck", "fucking", "fuchsia"]]
    }
    XCTAssertEqual(fix(autocorrect, "shiy"), "ship", "shit is a closer key, but never offered")
    XCTAssertFalse(strip(autocorrect, "shiy").contains("shit"))
    XCTAssertEqual(Array(strip(autocorrect, "fuc").dropFirst()), ["fuchsia"])
  }

  func testAnOffensiveWordTypedInFullIsNeverCorrected() {
    let words = OffensiveWords.bundled.entries.filter { !$0.contains(" ") }
    let autocorrect = stubbed { checker in
      for word in words { checker.guessTable[word] = ["duck", "bigger"] }
    }
    for word in words {
      XCTAssertNil(fix(autocorrect, word), "UITextChecker may not know it, but you typed it")
      XCTAssertFalse(strip(autocorrect, word, contains: \.willAutoReplace))
    }
  }

  private func strip(
    _ engine: AutocorrectEngine, _ typed: String, contains condition: (KeyboardSuggestion) -> Bool
  ) -> Bool {
    engine.suggestions(beforeInput: typed, field: .text, autocorrectionType: .default).contains(
      where: condition)
  }

  /// Each listed word the typing model knows, with its last letter slipped onto the next key, and
  /// without it.
  private func nearMisses() throws -> [String] {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    let neighbour = Dictionary(
      uniqueKeysWithValues: zip("qwertyuioasdfghjkzxcvbnpl", "wertyuiopsdfghjklxcvbnmok"))
    return OffensiveWords.bundled.entries.sorted()
      .filter { $0.count >= 4 && !$0.contains(" ") && model.index(of: $0) != nil }
      .flatMap { word -> [String] in
        let stem = String(word.dropLast())
        return [stem] + (neighbour[word.last!].map { [stem + String($0)] } ?? [])
      }
  }

  func testYourOwnContactsAndReplacementsAreStillOffered() {
    let autocorrect = stubbed { $0.completionTable = ["dic": ["dick", "dictionary"]] }
    autocorrect.loadLexiconEntries([("Dick", "Dick"), ("wtf", "what the fuck")])
    XCTAssertEqual(Array(strip(autocorrect, "Dic").dropFirst()), ["Dick", "Dictionary"])
    XCTAssertEqual(fix(autocorrect, "wtf"), "what the fuck")
  }

  /// Whatever iOS's own dictionary guesses for a near-miss, the strip and space never pass it on.
  func testTheSystemDictionarysOffensiveGuessesNeverReachTheStrip() throws {
    let words = OffensiveWords.bundled
    let probes = try nearMisses()
    XCTAssertGreaterThan(probes.count, 100)
    for typed in probes where !words.blocks(typed) {
      for item in strip(engine.autocorrect, typed).dropFirst() {
        XCTAssertFalse(words.blocks(item), "\(typed) offered \(item)")
      }
      if let replacement = fix(engine.autocorrect, typed) {
        XCTAssertFalse(words.blocks(replacement), "\(typed) corrected to \(replacement)")
      }
    }
  }

  /// Types `word` at the keys' centres, no space, and returns the strip's words.
  private func stripAfterTaps(_ word: String, after before: [String] = []) -> [String] {
    for previous in before { typeTaps(previous) }
    for ch in word {
      let key = engine.layout.key(.character(String(ch)))!.frame
      tap(at: CGPoint(x: key.midX, y: key.midY))
    }
    return engine.suggestions.dropFirst().map(\.replacement)
  }

  func testSpatialAutocorrectNeverReadsTapsAsAnOffensiveWord() throws {
    try useDecoder()
    let words = OffensiveWords.bundled
    for probe in try nearMisses() where !words.blocks(probe) && probe.allSatisfy(\.isLetter) {
      while target.hasText { target.deleteBackward() }
      engine.configureForField()
      for item in stripAfterTaps(probe, after: ["what", "a"]) {
        XCTAssertFalse(words.blocks(item), "\(probe) offered \(item)")
      }
      tap(.space)
      let typed = target.text.split(separator: " ").last.map(String.init) ?? ""
      XCTAssertFalse(words.blocks(typed), "\(probe) became \(typed)")
    }
  }

  func testSpatialAutocorrectKeepsAnOffensiveWordTypedInFull() throws {
    try useDecoder()
    for word in ["what", "the", "fuck", "you", "bitch"] { typeTaps(word) }
    XCTAssertEqual(target.text, "what the fuck you bitch ")
  }

  /// Text replacements go in on space or ".", unless the field has autocorrection off.
  func testTextReplacementsFollowTheFieldsAutocorrection() {
    engine.autocorrect.loadLexiconEntries([("omw", "On my way!"), ("addr", "123 Market St")])
    typeWord("omw")
    XCTAssertEqual(engine.suggestions.dropFirst().first?.replacement, "On my way!")
    XCTAssertTrue(engine.suggestions.dropFirst().first?.willAutoReplace == true)
    tap(.space)
    XCTAssertEqual(target.text, "On my way! ")
    tap(.delete)
    XCTAssertEqual(target.text, "On my way!", "delete takes the space, never the replacement")

    while target.hasText { target.deleteBackward() }
    engine.configureForField()
    typeWord("addr")
    tap(.layerSwitch(.numbers))
    tap(.character("."))
    XCTAssertEqual(target.text, "123 Market St.", "a closing mark applies it too")

    while target.hasText { target.deleteBackward() }
    target.autocorrectionType = .no
    engine.configureForField()
    typeWord("addr ")
    XCTAssertEqual(
      target.text, "addr ", "a field without autocorrection gets none, as with Apple's")
  }

  /// Chat shorthand the keyboard leaves alone ("brb", "idk") still takes your own text replacement,
  /// as Apple's keyboard applies every text replacement.
  func testYourTextReplacementWinsOverShorthand() {
    engine.autocorrect.loadLexiconEntries([("brb", "be right back"), ("omg", "oh my god")])
    typeWord("brb")
    XCTAssertEqual(engine.suggestions.dropFirst().first?.replacement, "be right back")
    XCTAssertTrue(engine.suggestions.dropFirst().first?.willAutoReplace == true)
    typeWord(" idk ")
    XCTAssertEqual(target.text, "be right back idk ", "shorthand without a replacement stays")

    typeWord("omg")
    XCTAssertEqual(engine.suggestions.dropFirst().first?.replacement, "oh my god")
    tap(.space)
    XCTAssertEqual(target.text, "be right back idk oh my god ")
    tap(.delete)
    XCTAssertEqual(
      target.text, "be right back idk oh my god", "delete takes the space, never the replacement")
  }

  /// Types `text` on the keys, switching between the letters and 123 pages as needed.
  private func typeKeys(_ text: String) {
    for ch in text {
      if ch == " " {
        tap(.space)
        continue
      }
      if ch == "\n" {
        tap(.returnKey)
        continue
      }
      let kind = KeyKind.character(String(ch))
      if engine.layout.key(kind) == nil {
        tap(.layerSwitch(engine.layout.layer == .letters ? .numbers : .letters))
      }
      tap(kind)
    }
  }

  /// Apple's keyboard (iOS 27.2) puts a text replacement in on space, a closing mark or return;
  /// after a bracket or a comma; for a shortcut with a digit or a dot, or one that is a word;
  /// delete right after takes only the space; and keeping the shortcut, however often, never turns
  /// it off.
  func testTextReplacementsGoInAsOnApplesKeyboard() {
    engine.autocorrect.loadLexiconEntries([
      ("myem", "jason@example.com"), ("ad2", "second address"), ("s.o", "significant other"),
      ("home", "at my house"),
    ])
    typeKeys("hi myem")
    XCTAssertEqual(engine.suggestions.first?.displayText, "“myem”")
    XCTAssertEqual(engine.suggestions.dropFirst().first?.replacement, "jason@example.com")
    XCTAssertTrue(engine.suggestions.dropFirst().first?.willAutoReplace == true)
    tap(.space)
    XCTAssertEqual(target.text, "hi jason@example.com ")
    tap(.delete)
    XCTAssertEqual(
      target.text, "hi jason@example.com", "delete takes the space, not the replacement")
    tap(.delete)
    XCTAssertEqual(target.text, "hi jason@example.co")

    for (typed, strip, expected) in [
      ("ad2", "second address", "second address"),
      ("s.o", "significant other", "significant other"),
      ("home", "at my house", "at my house"),
      ("ok (myem", "jason@example.com", "ok (jason@example.com"),
      ("hi,myem", "jason@example.com", "hi,jason@example.com"), ("xmyem", nil, "xmyem"),
    ] {
      while target.hasText { target.deleteBackward() }
      engine.configureForField()
      typeKeys(typed)
      if let strip {
        XCTAssertEqual(
          engine.suggestions.dropFirst().first?.replacement, strip, "the strip shows it: \(typed)")
      }
      typeKeys(" ")
      XCTAssertEqual(target.text, expected + " ", typed)
    }

    for (ending, expected) in [(".", "jason@example.com."), ("\n", "jason@example.com\n")] {
      while target.hasText { target.deleteBackward() }
      engine.configureForField()
      typeKeys("myem" + ending)
      XCTAssertEqual(target.text, expected, "a closing mark and return put it in too")
    }

    // Keeping the shortcut, twice, and its word for the session: it still goes in.
    for _ in 0..<2 {
      typeKeys(" myem")
      engine.acceptSuggestion(engine.suggestions[0])
    }
    XCTAssertTrue(target.text.hasSuffix(" myem myem "))
    engine.autocorrect.suppressAndKeep("myem")
    typeKeys("myem ")
    XCTAssertTrue(target.text.hasSuffix(" myem myem jason@example.com "), target.text)

    // Picked from the strip, a shortcut with a digit goes in whole.
    typeKeys("ad2")
    engine.acceptSuggestion(engine.suggestions[1])
    XCTAssertTrue(target.text.hasSuffix(" jason@example.com second address "), target.text)
  }

  /// A text replacement's case, as Apple's keyboard writes it (iOS 27.2): a
  /// leading capital, typed or auto-capitalised ("Brb"), capitalises its first letter; a
  /// shortcut in lowercase or all caps ("BRB") gets it as stored; stored capitals stay.
  func testTextReplacementsTakeTheShortcutsLeadingCapital() {
    engine.autocorrect.loadLexiconEntries([
      ("brb", "be right back"), ("omw", "On my way!"), ("mip", "My iPhone"),
    ])
    typeWord("Brb")
    XCTAssertEqual(engine.suggestions.dropFirst().first?.replacement, "Be right back")
    for (typed, expected) in [
      ("Brb", "Be right back"), ("brb", "be right back"), ("BRB", "be right back"),
      ("omw", "On my way!"), ("OMW", "On my way!"), ("mip", "My iPhone"),
      ("Mip", "My iPhone"), ("MIP", "My iPhone"),
    ] {
      while target.hasText { target.deleteBackward() }
      engine.configureForField()
      typeWord("ok " + typed + " ")
      XCTAssertEqual(target.text, "ok \(expected) ", typed)
    }

    target.autocapitalizationType = .sentences
    while target.hasText { target.deleteBackward() }
    engine.configureForField()
    typeWord("brb ")
    XCTAssertEqual(target.text, "Be right back ", "auto-capitalised at a sentence start")
  }
}

extension AutocorrectEngineTests {

  func testTheDecodersReplacementCheckAgreesWithItsDecision() throws {
    try useDecoder()
    let decoder = try XCTUnwrap(engine.autocorrect.decoder)
    let keys = try XCTUnwrap(TypingDecoder.Keys(layout: engine.layout))
    for (typed, previous, valid) in [
      ("thw", "see", false), ("teh", nil, false), ("bat", "the", true), ("helo", "say", false),
      ("ypu", "thank", false),
    ] {
      let taps = typed.map { keys.centres[$0]! }
      let decision = try XCTUnwrap(
        decoder.decide(
          taps: taps, typed: typed, previous: previous, literalIsValid: valid, keys: keys))
      if let replacement = decision.replacement, !replacement.contains(" ") {
        XCTAssertEqual(
          decoder.replaces(
            with: replacement, taps: taps, typed: typed, previous: previous, literalIsValid: valid,
            keys: keys), true, typed)
      }
      let margin =
        valid || decoder.model.index(of: typed) != nil
        ? decoder.parameters.validMargin : decoder.parameters.autoMargin
      for reading in decision.readings where !reading.text.contains(" ") {
        XCTAssertEqual(
          decoder.replaces(
            with: reading.text, taps: taps, typed: typed, previous: previous, literalIsValid: valid,
            keys: keys),
          decision.literalCost - reading.cost - reading.doubt >= margin,
          "\(typed) → \(reading.text)"
        )
      }
    }
  }
}

extension AutocorrectEngineTests {

  /// Return finishes the word before it as space does: a typo and a missing-apostrophe
  /// contraction are corrected before the new line goes in.
  func testReturnFinishesTheWordBeforeTheNewLine() {
    typeWord("im")
    tap(.returnKey)
    XCTAssertEqual(target.text, "I'm\n")

    typeWord("teh")
    tap(.returnKey)
    XCTAssertEqual(target.text, "I'm\nthe\n")
  }

  /// "shed" keeps itself and offers "she'd".
  func testShedOffersItsContraction() {
    typeWord("shed")
    XCTAssertTrue(engine.suggestions.contains { $0.replacement == "she'd" }, "shed offers she'd")
  }

  func testEnglishContractionTyposFallThroughToCheckerAndTrailingApostropheSuggestsContractions() {
    XCTAssertEqual(AutocorrectEngine.currentToken(in: "don'"), "don'")
    XCTAssertEqual(AutocorrectEngine.currentToken(in: "I don'"), "don'")
    XCTAssertEqual(AutocorrectEngine.currentToken(in: "'hi'"), "hi")
    XCTAssertEqual(AutocorrectEngine.currentToken(in: "say 'don't'"), "don't")

    let en = stubbed {
      $0.valid = ["don't", "didn't", "can't", "dogs"]
      $0.guessTable = [
        "dom't": ["don’t", "dome"],
        "didm't": ["didn’t"],
        "cam't": ["can't", "came"],
        "dogs'": ["dogs", "dog's"],
      ]
    }
    XCTAssertEqual(
      en.replacementOnSpace(beforeInput: "dom't", field: .text, autocorrectionType: .default)?
        .replacement, "don't")
    XCTAssertEqual(
      en.replacementOnSpace(beforeInput: "didm't", field: .text, autocorrectionType: .default)?
        .replacement, "didn't")
    XCTAssertEqual(
      en.replacementOnSpace(beforeInput: "cam't", field: .text, autocorrectionType: .default)?
        .replacement, "can't")
    XCTAssertNil(
      en.replacementOnSpace(beforeInput: "dogs'", field: .text, autocorrectionType: .default),
      "plural possessive stays untouched on space")

    let trailing = en.suggestions(beforeInput: "don'", field: .text, autocorrectionType: .default)
    XCTAssertFalse(trailing.isEmpty)
    XCTAssertTrue(
      trailing.contains { $0.replacement == "don't" },
      "trailing apostrophe populates contraction completion")
  }
}
