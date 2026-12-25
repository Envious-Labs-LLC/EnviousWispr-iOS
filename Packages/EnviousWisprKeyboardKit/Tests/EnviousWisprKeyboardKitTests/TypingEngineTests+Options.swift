import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

/// The app's Typing page. Everything on is what every other test types with.
extension TypingEngineTests {
  func testAutocorrectOffOffersTheFixAndTypesNothingOfItsOwn() throws {
    engine.options = TypingOptions(autocorrects: false)
    type("teh")
    XCTAssertFalse(engine.suggestions.contains(where: \.willAutoReplace), "nothing is marked")
    let fix = try XCTUnwrap(engine.suggestions.first { $0.replacement == "the" })
    type(" ")
    XCTAssertEqual(target.text, "teh ", "space")
    type("teh")
    punctuate(",")
    XCTAssertEqual(target.text, "teh teh,", "a mark")
    type(" i teh")
    tap(.returnKey)
    XCTAssertEqual(target.text, "teh teh, i teh\n", "return, and no i to I")
    type("teh")
    engine.acceptSuggestion(fix)
    XCTAssertEqual(target.text, "teh teh, i teh\nthe ", "a tap on the fix still applies it")
  }

  func testAutocorrectOffStillExpandsTextReplacements() {
    engine.autocorrect.loadLexiconEntries([("omw", "On my way!")])
    engine.options = TypingOptions(autocorrects: false)
    type("omw")
    XCTAssertTrue(engine.suggestions.contains(where: \.willAutoReplace))
    type(" ")
    XCTAssertEqual(target.text, "On my way! ")
  }

  func testAutomaticCapitalsOffStartsSentencesInLowerCase() {
    target.autocapitalizationType = .sentences
    engine.configureForField()
    XCTAssertEqual(engine.shift.state, .on)
    engine.options = TypingOptions(capitalizes: false)
    engine.configureForField()
    XCTAssertEqual(engine.shift.state, .off)
    type("hi")
    punctuate(".")
    type(" so")
    XCTAssertEqual(target.text, "hi. so")
    tap(.shift)
    type(" ")
    XCTAssertEqual(target.text, "hi. so ", "shift is the person's own")

    target.autocapitalizationType = .allCharacters
    engine.configureForField()
    XCTAssertEqual(engine.shift.state, .on, "a field that asks for all capitals gets them")
  }

  func testAutomaticCapitalsOffLeavesASwipedWordInLowerCase() {
    let (field, keys) = swipeEngine("Hi.")
    field.autocapitalizationType = .sentences
    keys.configureForField()
    XCTAssertTrue(keys.swipeCapital)
    keys.options = TypingOptions(capitalizes: false)
    XCTAssertFalse(keys.swipeCapital)
  }

  func testDoubleSpacePeriodOffKeepsTwoSpaces() {
    type("hi")
    tap(.space)
    now += 0.2
    tap(.space)
    XCTAssertEqual(target.text, "hi. ")
    engine.options = TypingOptions(typesPeriodOnDoubleSpace: false)
    type("so")
    tap(.space)
    now += 0.2
    tap(.space)
    XCTAssertEqual(target.text, "hi. so  ")
  }
}
