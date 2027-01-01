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

  func testSwipeTypingOffStopsSwipesAndKeepsTapTyping() throws {
    let (onField, onPlane) = try swipeKeyboard()
    XCTAssertTrue(onPlane.engine.allowsSwipes)
    swipe("hello", on: onPlane)
    XCTAssertEqual(onField.text, "hello")

    let (offField, offPlane) = try swipeKeyboard()
    offPlane.engine.options = TypingOptions(swipes: false)
    XCTAssertFalse(offPlane.engine.allowsSwipes)
    swipe("hello", on: offPlane)
    XCTAssertFalse(offPlane.engine.isSwiping)
    XCTAssertNotEqual(offField.text, "hello")

    let (tapField, tapPlane) = try swipeKeyboard()
    tapPlane.engine.options = TypingOptions(swipes: false)
    for letter in "hi" { tap(.character(String(letter)), on: tapPlane) }
    XCTAssertEqual(tapField.text, "hi")
  }

  func testFastRollTapProtectionStaysActiveWhenSwipeTypingIsOff() throws {
    for swipesEnabled in [false, true] {
      let (field, plane) = try swipeKeyboard()
      plane.engine.options = TypingOptions(swipes: swipesEnabled)
      tap(.character("w"), on: plane, id: 1)
      tap(.character("h"), on: plane, id: 2)
      XCTAssertEqual(field.text, "wh")

      let a = try XCTUnwrap(plane.engine.layout.key(.character("a")))
      let s = try XCTUnwrap(plane.engine.layout.key(.character("s")))
      let start = CGPoint(x: a.frame.midX, y: a.frame.midY)
      let end = CGPoint(x: start.x + plane.engine.layout.swipePitch * 1.45, y: s.frame.midY)
      let steps = 8
      for i in 0...steps {
        let frac = CGFloat(i) / CGFloat(steps)
        let pt = CGPoint(
          x: start.x + (end.x - start.x) * frac, y: start.y + (end.y - start.y) * frac)
        let t = 10.0 + 0.08 * Double(frac)
        let sample = TouchSample(point: pt, timestamp: t)
        if i == 0 {
          plane.began(id: 3, sample: sample)
        } else if i < steps {
          plane.moved(id: 3, sample: sample)
        } else {
          plane.ended(id: 3, sample: sample)
        }
      }
      tap(.character("t"), on: plane, id: 4)
      XCTAssertEqual(field.text, "what", "fast-roll protection with swipes=\(swipesEnabled)")
    }
  }

  func testSmartPunctuationOffKeepsQuotesStraightAndDashesLiteral() {
    smartField(quotes: .yes, dashes: .yes)
    keys("'hi' \"yes\" a--b ")
    XCTAssertEqual(target.text, "‘hi’ “yes” a\u{2014}b ")

    smartField(quotes: .yes, dashes: .yes)
    engine.options = TypingOptions(smartPunctuation: false)
    keys("'hi' it's \"yes\" well--known ")
    type("dont ")
    XCTAssertEqual(target.text, "'hi' it's \"yes\" well--known don't ")

    type("im")
    XCTAssertTrue(
      engine.suggestions.contains { $0.displayText == "I'm" && $0.replacement == "I'm" },
      "the strip keeps straight apostrophes too")
  }
}
