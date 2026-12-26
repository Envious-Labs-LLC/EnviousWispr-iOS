import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

/// Undo for a dictation: what the keys say they typed, and taking it back.
extension TypingEngineTests {
  private func box(_ text: String, cursor: Int? = nil) {
    target = FixtureTextTarget(text: text)
    target.autocapitalizationType = UITextAutocapitalizationType.none
    engine = TypingEngine(
      suggestionExecution: .immediate, target: target, autocorrect: AutocorrectEngine())
    engine.width = 393
    engine.clock = { [unowned self] in self.now }
    engine.configureForField()
    if let cursor { target.adjustTextPosition(byCharacterOffset: cursor - text.count) }
  }

  func testInsertingSaysWhatWentInAndWhetherASpaceFollows() {
    box("Hello")
    let end = engine.insertFromHost({ _ in " there" }, spacing: { _, _ in true })
    XCTAssertEqual(
      end, HostInsertion(words: " there", separator: false, before: "Hello", after: ""))

    box("Helloworld", cursor: 5)
    let middle = engine.insertFromHost({ _ in " big" }, spacing: { _, _ in true })
    XCTAssertEqual(target.text, "Hello big world")
    XCTAssertEqual(
      middle, HostInsertion(words: " big", separator: true, before: "Hello", after: "world"))
  }

  func testTakingBackDeletesAsMuchAsItIsTold() {
    box("Hello")
    engine.insertFromHost({ _ in " 👨‍👩‍👧 there" }, spacing: { _, _ in true })
    engine.takeBack(" 👨‍👩‍👧 there".count)
    XCTAssertEqual(target.text, "Hello")
    // No space is held after words that are gone.
    type("s")
    XCTAssertEqual(target.text, "Hellos")
  }

  func testTheSpaceAfterADictationCanBeHeldAgain() {
    box("")
    engine.insertFromHost({ _ in "one" }, spacing: { _, _ in true })
    // As a question to iOS about the box leaves things.
    engine.forgetTypingContext()
    engine.forgetWords()
    engine.holdSpaceAgain(by: { _, _ in true })
    type("a")
    XCTAssertEqual(target.text, "one a")
  }

  func testUndoTakesTheLeftSlotFromTheSuggestions() {
    let words = ["a", "b", "c"].map {
      KeyboardSuggestion(displayText: $0, replacement: $0, kind: .nextWord)
    }
    XCTAssertEqual(SuggestionStripView.slots(for: words), [0, 1, 2])
    XCTAssertEqual(SuggestionStripView.slots(for: words, besideUndo: true), [1, 2])
    XCTAssertEqual(SuggestionStripView.slots(for: [words[0]], besideUndo: true), [1])
    XCTAssertEqual(SuggestionStripView.slots(for: [], besideUndo: true), [])
  }
}
