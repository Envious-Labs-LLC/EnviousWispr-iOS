import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

@MainActor
final class AutocorrectPrecisionTests: XCTestCase {
  private var savedMajorVersion = 0

  override func setUp() async throws {
    savedMajorVersion = SystemVersion.major
    SystemVersion.major = 27
  }

  override func tearDown() async throws {
    SystemVersion.major = savedMajorVersion
  }

  func testErasingAnAutocorrectionWithBackspaceAndRetypingKeepsYourWord() throws {
    let target = FixtureTextTarget()
    target.autocapitalizationType = UITextAutocapitalizationType.none
    let autocorrect = AutocorrectEngine()
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    autocorrect.decoder = TypingDecoder(model: model)
    let engine = TypingEngine(
      suggestionExecution: .immediate, target: target, autocorrect: autocorrect)
    engine.width = 402
    var now: TimeInterval = 500
    engine.clock = { now }
    engine.configureForField()

    func tap(_ kind: KeyKind) {
      let f = engine.layout.key(kind)!.frame
      let p = CGPoint(x: f.midX, y: f.midY)
      engine.touchBegan(id: 1, at: p)
      engine.touchEnded(id: 1, at: p)
      now += 0.1
    }
    func typeWord(_ s: String) {
      for ch in s { tap(ch == " " ? .space : .character(String(ch))) }
    }

    // 1. Typing unlisted run-together "backwindow " initially splits into "back window ".
    typeWord("open ")
    typeWord("backwindow ")
    XCTAssertEqual(target.text, "open back window ")

    // 2. Deleting all of "back window " with Backspace and retyping "backwindow" (even
    //    fixing a one-letter slip mid-retype) shows no auto-replace highlight and keeps it.
    while target.text != "open " { tap(.delete) }
    typeWord("backwindoe")
    tap(.delete)
    typeWord("w")
    XCTAssertFalse(
      engine.suggestions.contains(where: \.willAutoReplace),
      "strip must not claim Space will re-apply the dismantled fix")
    tap(.space)
    XCTAssertEqual(target.text, "open backwindow ")

    // 3. Typing it again later in the same session stays suppressed too.
    typeWord("and backwindow ")
    XCTAssertEqual(target.text, "open backwindow and backwindow ")
  }

  func
    testBackspaceRetypeUndoHandlesTwoWordRevisionsLongEmojiPrefixesAndNeverLeaksAcrossSendsOrFields()
    throws
  {
    let target = FixtureTextTarget()
    target.autocapitalizationType = UITextAutocapitalizationType.none
    target.smartQuotesType = .yes
    let autocorrect = AutocorrectEngine()
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    autocorrect.contextModel = model
    autocorrect.decoder = TypingDecoder(model: model)
    let engine = TypingEngine(
      suggestionExecution: .immediate, target: target, autocorrect: autocorrect)
    engine.width = 402
    var now: TimeInterval = 800
    engine.clock = { now }
    engine.configureForField()

    func tap(_ kind: KeyKind) {
      let f = engine.layout.key(kind)!.frame
      let p = CGPoint(x: f.midX, y: f.midY)
      engine.touchBegan(id: 1, at: p)
      engine.touchEnded(id: 1, at: p)
      now += 0.1
    }
    func typeWord(_ s: String) {
      for ch in s { tap(ch == " " ? .space : .character(String(ch))) }
    }

    // 1. Two-word context revision ("well see " -> "we’ll see ") erased to empty and retyped stays
    // "well see ".
    typeWord("well see ")
    XCTAssertEqual(SmartPunctuation.plain(target.text), "we'll see ")
    while target.hasText { tap(.delete) }
    typeWord("well see ")
    XCTAssertEqual(SmartPunctuation.plain(target.text), "well see ")

    // 2. Long (>64 char) prefix with emoji + punctuation ending ("backwindow,").
    while target.hasText { target.deleteBackward() }
    let longPrefix = "🔥 " + String(repeating: "notes and open ", count: 5)
    target.insertText(longPrefix)
    engine.configureForField()
    typeWord("backwindow ")
    XCTAssertEqual(target.text, longPrefix + "back window ")
    while target.text != longPrefix { tap(.delete) }
    typeWord("backwindow")
    tap(.layerSwitch(.numbers))
    tap(.character(","))
    XCTAssertEqual(target.text, longPrefix + "backwindow,")

    // 3. Erasing an initial correction at index 0, typing something else, and clearing the
    //    field on Send (textDidChange) must NOT leak dismantled state into the next message.
    while target.hasText { target.deleteBackward() }
    engine.configureForField()
    typeWord("teh ")
    XCTAssertEqual(target.text, "the ")
    while target.hasText { tap(.delete) }
    typeWord("ok")
    while target.hasText { target.deleteBackward() }
    engine.textDidChange()
    typeWord("teh ")
    XCTAssertEqual(
      target.text, "the ", "dismantled correction must not leak after host clears field")

    // 4. Switching fields right after erasing a correction must not leak either.
    while target.hasText { tap(.delete) }
    typeWord("taht ")
    XCTAssertEqual(target.text, "that ")
    while target.hasText { tap(.delete) }
    engine.configureForField()
    typeWord("taht ")
    XCTAssertEqual(target.text, "that ", "dismantled correction must not leak across fields")
  }

  func testSystemTextCheckerInvalidatesCacheOnItsBundledWordsAndBoundsSize() throws {
    let checker = SystemTextChecker(language: "en_US")
    checker.warmUp()
    XCTAssertTrue(checker.isWordValid("orchards"))
    XCTAssertFalse(checker.isWordValid("qzxjvkq"))
    XCTAssertFalse(checker.isWordValid("aujourd'hui"))

    // Populate beyond the 2,048-entry cap and confirm subsequent lookups remain accurate.
    for i in 0..<2_200 {
      _ = checker.isWordValid("nonword\(i)qzx")
    }
    XCTAssertTrue(checker.isWordValid("orchards"))

    // Our own word list clears the cached answers.
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    let onlyOurs = try XCTUnwrap(
      (0..<model.wordCount).lazy.map(model.word).first {
        !checker.isWordValid($0) && !checker.isWordValid($0.capitalized)
      })
    checker.bundledWords = BundledWords(model: model, list: try XCTUnwrap(SortedWordList.valid))
    XCTAssertTrue(checker.isWordValid(onlyOurs))
    XCTAssertFalse(checker.isWordValid("qzxjvkq"))
  }

  func testFourToSixLetterPrefixesOfferContextualModelCompletions() throws {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    let completions = model.completions(of: "recom", after: "would", allowing: { _ in true })
    XCTAssertTrue(completions.contains("recommend"), "got \(completions)")
  }

  func testDoubleSpacePeriodNeverFiresInURLOrEmailFields() {
    XCTAssertTrue(
      DoubleSpacePeriod.shouldReplace(before: "hello ", lastSpaceAt: 10, now: 10.2, field: .text))
    XCTAssertTrue(
      DoubleSpacePeriod.shouldReplace(
        before: "hello ", lastSpaceAt: 10, now: 10.2, field: .webSearch))
    XCTAssertFalse(
      DoubleSpacePeriod.shouldReplace(
        before: "https://example.com ", lastSpaceAt: 10, now: 10.2, field: .url))
    XCTAssertFalse(
      DoubleSpacePeriod.shouldReplace(
        before: "user@example.com ", lastSpaceAt: 10, now: 10.2, field: .email))
  }

  func testValidTailAndInflectedWordsResistEdgeKeycapFalsePositives() throws {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    let decoder = TypingDecoder(model: model)
    let layout = KeyboardLayout(width: 402)
    let keys = try XCTUnwrap(TypingDecoder.Keys(layout: layout))
    let checker = SystemTextChecker()
    checker.warmUp()

    // Tapping "tallow" with a slight drift on 't' (still well inside 't's keycap) must stay nil
    // replacement.
    for word in ["tallow", "falcons", "orchards", "glaciers"] where checker.isWordValid(word) {
      var taps: [CGPoint] = []
      for (idx, ch) in word.enumerated() {
        let f = layout.key(.character(String(ch)))!.frame
        taps.append(CGPoint(x: f.midX + (idx == 0 ? 11.0 : 0), y: f.midY + (idx == 0 ? 4.0 : 0)))
      }
      let decision = decoder.decide(
        taps: taps, typed: word, previous: "the", literalIsValid: true, keys: keys)
      XCTAssertNil(
        decision?.replacement,
        "\(word) was wrongly rewritten to \(String(describing: decision?.replacement))")
    }
  }
}
