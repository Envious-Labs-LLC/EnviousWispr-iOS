import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

/// A field that reports what the test says, whatever it holds: behind our edits, or with the text
/// after the cursor cut where its sentence ends.
@MainActor
private final class ReportingField: FixtureTextTarget {
  var reportedBefore: String?
  var reportedAfter: String?

  override var documentContextBeforeInput: String? {
    reportedBefore ?? super.documentContextBeforeInput
  }

  override var documentContextAfterInput: String? {
    reportedAfter ?? super.documentContextAfterInput
  }
}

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
    keyboard: UIKeyboardType = .default, field: FixtureTextTarget? = nil
  ) {
    target = field ?? FixtureTextTarget(text: text)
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

  /// The cursor in front of `text`, which the field already holds.
  private func cursorBefore(
    _ text: String, capitals: UITextAutocapitalizationType = .none,
    keyboard: UIKeyboardType = .default, field: FixtureTextTarget? = nil
  ) {
    emptyField(text, capitals: capitals, keyboard: keyboard, field: field)
    target.adjustTextPosition(byCharacterOffset: -text.count)
    engine.textDidChange()
  }

  func testASpaceGoesBetweenADictationAndAWordOrNumberAfterIt() {
    for next in ["fox", "7"] {
      cursorBefore(next)
      dictate("one.")
      XCTAssertEqual(target.text, "one. " + next, next)
      XCTAssertEqual(target.cursorIndex, 4, "the cursor stays after the dictation")
    }
  }

  func testTwoDictationsInARowBeforeAWordHaveOneSpaceAtEachPlace() {
    let field = ReportingField(text: "Fox")
    cursorBefore("Fox", field: field)
    dictate("First.")
    field.reportedAfter = " "
    engine.textDidChange()
    // The keyboard's own rule puts a space before a dictation that follows a sentence.
    engine.insertFromHost(
      { $0?.last?.isWhitespace == false ? " Second." : "Second." }, spacing: { _, _ in true })
    XCTAssertEqual(target.text, "First. Second. Fox")
    XCTAssertEqual(target.cursorIndex, 14)
    engine.textDidChange()
    type("a")
    XCTAssertEqual(target.text, "First. Second. a Fox")
  }

  func testTypingOnBeforeThatWordMakesNoSecondSpace() {
    for spaceBar in [false, true] {
      cursorBefore("fox")
      dictate("one")
      engine.textDidChange()
      if spaceBar { tap(.space) }
      XCTAssertEqual(target.text, "one fox", "\(spaceBar)")
      type("a")
      XCTAssertEqual(target.text, "one a fox", "\(spaceBar)")
    }
  }

  func testReturnAfterADictationKeepsItsSpaceOnTheFirstLine() {
    for spaceBar in [false, true] {
      cursorBefore("Fox")
      dictate("Done.")
      engine.textDidChange()
      if spaceBar { tap(.space) }
      tap(.returnKey)
      XCTAssertEqual(target.text, "Done. \nFox", "\(spaceBar)")
      XCTAssertEqual(target.cursorIndex, 7, "\(spaceBar)")
    }
    // A space the field already had is left where it is.
    cursorBefore(" Fox")
    dictate("Done.")
    tap(.returnKey)
    XCTAssertEqual(target.text, "Done.\n Fox")
  }

  func testNoSpaceBeforeAnythingButAWordOrANumber() {
    for next in ["", " fox", "\nfox", ", fox", ".", ")", "\u{201D}", "(fox)"] {
      cursorBefore(next)
      dictate("one")
      XCTAssertEqual(target.text, "one" + next, next)
    }
    // A writing system that puts no space there.
    cursorBefore("\u{6B21}")
    dictate("\u{5B8C}", space: { _, _ in false })
    XCTAssertEqual(target.text, "\u{5B8C}\u{6B21}")
  }

  func testNoSpaceInAFieldThatTakesNoWords() {
    for keyboard: UIKeyboardType in [.emailAddress, .URL, .numberPad, .decimalPad] {
      cursorBefore("fox", keyboard: keyboard)
      dictate("one")
      XCTAssertEqual(target.text, "onefox", "\(keyboard.rawValue)")
    }
    let password = FixtureTextTarget(text: "fox")
    password.isSecureTextEntry = true
    cursorBefore("fox", field: password)
    dictate("one")
    XCTAssertEqual(target.text, "onefox")
  }

  /// iOS reports the text after the cursor only as far as its sentence ends (measured on 27.2),
  /// so the field gives our own space back without the word after it.
  func testTheHeldSpaceOutlivesAReportCutAtTheSentence() {
    let field = ReportingField(text: "Fox")
    cursorBefore("Fox", capitals: .sentences, field: field)
    dictate("One.")
    field.reportedAfter = " "
    engine.textDidChange()
    engine.textDidChange()
    XCTAssertTrue(engine.isUppercase)
    type("a")
    XCTAssertEqual(target.text, "One. A Fox")
  }

  func testAnotherChangeAfterTheCursorStillDropsTheHeldSpace() {
    let field = ReportingField(text: "fox")
    cursorBefore("fox", field: field)
    dictate("one")
    field.reportedAfter = " cat"
    engine.textDidChange()
    type("a")
    XCTAssertEqual(target.text, "onea fox", "after a dictation that typed the space")

    // A dictation that typed none is judged as before.
    let end = ReportingField(text: "")
    emptyField(field: end)
    dictate("one")
    end.reportedAfter = " "
    engine.textDidChange()
    type("a")
    XCTAssertEqual(target.text, "onea")
  }

  func testALaggingFieldIsStillReadAsHavingTheCursorBeforeTheSpace() {
    let field = ReportingField(text: "fox")
    cursorBefore("fox", field: field)
    field.reportedBefore = ""
    field.reportedAfter = "fox"
    dictate("one")
    type("a")
    XCTAssertEqual(target.text, "one a fox")
  }
}
