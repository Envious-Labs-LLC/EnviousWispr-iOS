import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

/// Dictated and inserted words, then the keys: the next word gets one space, held until it starts.
extension TypingEngineTests {
  /// Puts `words` in as dictation does. `space` is the keyboard's rule for whether a space goes
  /// before the next text.
  private func dictate(
    _ words: String, space: @escaping (String, String?) -> Bool = { _, _ in true }
  ) {
    engine.insertFromHost({ _ in words }, spacing: space)
  }

  private func emptyField(
    _ text: String = "", capitals: UITextAutocapitalizationType = .none,
    keyboard: UIKeyboardType = .default
  ) {
    target = FixtureTextTarget(text: text)
    target.autocapitalizationType = capitals
    target.keyboardType = keyboard
    engine = TypingEngine(
      suggestionExecution: .immediate, target: target, autocorrect: AutocorrectEngine())
    engine.width = 393
    engine.clock = { [unowned self] in self.now }
    engine.configureForField()
  }

  func testTheNextWordAfterDictationGetsOneSpace() {
    dictate("one.")
    XCTAssertEqual(target.text, "one.", "nothing is left behind in the field")
    engine.textDidChange()
    type("a")
    XCTAssertEqual(target.text, "one. a", "also after the field reports our own words")
    type("b")
    XCTAssertEqual(target.text, "one. ab")
  }

  func testTheSpaceBarAfterDictationTypesOneSpace() {
    dictate("one")
    type(" ")
    XCTAssertEqual(target.text, "one ")
    type("two")
    XCTAssertEqual(target.text, "one two")

    emptyField()
    dictate("one")
    tap(.space)
    now += 0.1
    tap(.space)
    XCTAssertEqual(target.text, "one. ", "two quick spaces still make a full stop")
  }

  func testAMarkGoesAgainstTheDictatedWord() {
    for mark in [".", ",", "?", "!", ":", ")"] {
      emptyField()
      dictate("one")
      punctuate(mark)
      XCTAssertEqual(target.text, "one" + mark, mark)
    }
  }

  func testADigitAfterADictatedWordGetsASpace() {
    dictate("one")
    punctuate("5")
    XCTAssertEqual(target.text, "one 5")
  }

  /// The held space is not typed before a second dictation, whose own joining adds the only one.
  func testTwoDictationsInARowHaveOneSpaceBetweenThem() {
    dictate("one")
    var seen: String?
    engine.insertFromHost(
      {
        seen = $0
        return " two"
      }, spacing: { _, _ in true })
    XCTAssertEqual(seen, "one", "nothing was left behind")
    XCTAssertEqual(target.text, "one two")
    type("a")
    XCTAssertEqual(target.text, "one two a")
  }

  func testNoSpaceWhereTheRuleSaysNone() {
    dictate("(", space: { _, before in before?.last != "(" })
    type("a")
    XCTAssertEqual(target.text, "(a")

    emptyField()
    dictate("50", space: { next, _ in next != "%" })
    tap(.layerSwitch(.numbers))
    tap(.layerSwitch(.symbols))
    tap(.character("%"))
    XCTAssertEqual(target.text, "50%")
  }

  /// A space bar press before a space that already follows is held: delete takes it back, not a
  /// letter.
  func testDeleteTakesBackASpaceTypedAfterDictation() {
    emptyField(" next")
    target.adjustTextPosition(byCharacterOffset: -5)
    dictate("one")
    tap(.space)
    tap(.delete)
    XCTAssertEqual(target.text, "one next")
  }

  /// A held space shows its capital at once, so a shift you turn off stays off.
  func testShiftStaysOffForAHeldSpace() {
    emptyField(" next", capitals: .sentences)
    target.adjustTextPosition(byCharacterOffset: -5)
    dictate("Done.")
    tap(.space)
    tap(.shift)
    type("a")
    XCTAssertEqual(target.text, "Done. a next", "dictated, then the space bar")

    emptyField(" next", capitals: .sentences)
    target.adjustTextPosition(byCharacterOffset: -5)
    engine.textDidChange()
    type("done")
    punctuate(".")
    tap(.space)
    XCTAssertTrue(engine.isUppercase)
    tap(.shift)
    type("a")
    XCTAssertEqual(target.text, "Done. a next", "typed")
  }

  func testDeleteAfterDictationDeletesACharacterAndDropsTheSpace() {
    dictate("one.")
    tap(.delete)
    XCTAssertEqual(target.text, "one")
    type("a")
    XCTAssertEqual(target.text, "onea")
  }

  func testANewLineDropsTheSpace() {
    dictate("one")
    tap(.returnKey)
    type("a")
    XCTAssertEqual(target.text, "one\na")
  }

  func testMovingTheCursorDropsTheSpace() {
    dictate("one")
    target.adjustTextPosition(byCharacterOffset: -3)
    engine.textDidChange()
    target.adjustTextPosition(byCharacterOffset: 3)
    engine.textDidChange()
    type("a")
    XCTAssertEqual(target.text, "onea")
  }

  /// Delete that takes back a held space takes its capital with it.
  func testDeleteTakesTheHeldSpaceCapitalWithIt() {
    emptyField(" next", capitals: .sentences)
    target.adjustTextPosition(byCharacterOffset: -5)
    engine.textDidChange()
    type("done")
    punctuate(".")
    tap(.space)
    tap(.delete)
    XCTAssertFalse(engine.isUppercase)
    type("com")
    XCTAssertEqual(target.text, "Done.com next")
  }

  func testASwipeAfterDictationGetsOneSpace() {
    dictate("one.")
    down(1, .character("h"))
    engine.beginSwipe(touchID: 1)
    engine.endSwipe(typing: ["hello"])
    XCTAssertEqual(target.text, "one. hello")
  }

  func testAPickAfterDictationGetsOneSpace() throws {
    engine.letterOdds = try XCTUnwrap(TypingDecoderModel.bundled)
    dictate("thank")
    let you = try XCTUnwrap(engine.suggestions.first { $0.replacement == "you" })
    XCTAssertEqual(you.kind, .nextWord)
    engine.acceptSuggestion(you)
    XCTAssertEqual(target.text, "thank you ")
  }

  /// Mid-sentence the space after the cursor already stands: the next word still gets its own.
  func testDictationInTheMiddleOfASentence() {
    for spaceBar in [false, true] {
      emptyField("the fox")
      target.adjustTextPosition(byCharacterOffset: -4)
      dictate(" brown")
      if spaceBar { tap(.space) }
      XCTAssertEqual(target.text, "the brown fox", "\(spaceBar)")
      type("a")
      XCTAssertEqual(target.text, "the brown a fox", "\(spaceBar)")
    }
  }

  func testAFieldThatTakesNoWordsGetsNoSpace() {
    emptyField(keyboard: .emailAddress)
    dictate("john")
    type("x")
    XCTAssertEqual(target.text, "johnx")
  }

  func testAfterADictatedSentenceTheKeysShowACapitalThatShiftTurnsOff() {
    emptyField(capitals: .sentences)
    dictate("One.")
    XCTAssertTrue(engine.isUppercase)
    type("a")
    XCTAssertEqual(target.text, "One. A")

    emptyField(capitals: .sentences)
    dictate("One.")
    tap(.shift)
    XCTAssertFalse(engine.isUppercase)
    type("a")
    XCTAssertEqual(target.text, "One. a")

    emptyField(capitals: .sentences)
    dictate("one")
    XCTAssertFalse(engine.isUppercase)
  }
}
