import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

/// Misspellings typed as they were meant, each tap on the middle of its key: the taps can't say
/// what was wanted, the consonants can. Sentences made up for this test.
@MainActor
final class MisspellingTests: XCTestCase {
  private var now: TimeInterval = 500

  func testTheSpaceBarFixesAWordSpelledWithTheSameConsonants() throws {
    for (before, typed, meant) in [
      ("She gave a short ", "speach", "speech"),
      ("My sister runs a ", "restaraunt", "restaurant"),
      ("I forgot my driving ", "lisence", "license"),
      ("Lend me the ", "vaccum", "vacuum"),
      ("The bridge is barely ", "visable", "visible"),
      ("The rain should ", "dissapear", "disappear"),
      ("My uncle is too ", "buisy", "busy"),
      ("Clap along to the ", "rythm", "rhythm"),
    ] {
      XCTAssertEqual(try afterSpace(typed, after: before), before + meant + " ")
    }
  }

  func testNamesBrandsAndHalfTypedWordsAreNotSpellingMistakes() throws {
    // Each has a common word near it, some with the same consonants.
    for (before, typed) in [
      ("We planned it all in ", "trello"), ("Coffee from ", "dunkin"), ("Send it with ", "zapier"),
      ("I had lunch with ", "haruto"), ("The parcel comes on ", "monda"), ("Stop ", "drivi"),
      ("Restart it with ", "kubectl"),
    ] {
      XCTAssertEqual(try afterSpace(typed, after: before), before + typed + " ")
    }
  }

  func testAShortWordNeedsOneCommonWordOneEditAway() {
    func fix(_ typed: String, _ words: [(text: String, cost: Double)]) -> String? {
      AutocorrectEngine.misspelled(typed, among: words)
    }
    XCTAssertEqual(fix("buisy", [("busy", 9)]), "busy")
    XCTAssertNil(fix("buisy", [("busy", 13)]), "too rare for so short a word")
    XCTAssertNil(fix("sieze", [("size", 9), ("seize", 13)]), "two words as near")
    XCTAssertNil(fix("monda", [("monday", 9)]), "the start of a longer word")
    XCTAssertNil(fix("dunkin", [("duncan", 11)]), "two edits")
    XCTAssertEqual(fix("lisence", [("silence", 9), ("license", 10)]), "license")
    XCTAssertNil(fix("balence", [("valence", 13)]), "other consonants")
    XCTAssertNil(fix("lisence", [("license", 15)]), "a rare word")
  }

  func testEditsCountsASwapOnce() {
    XCTAssertEqual(AutocorrectEngine.edits(from: "sieze", to: "seize"), 1)
    XCTAssertEqual(AutocorrectEngine.edits(from: "rythm", to: "rhythm"), 1)
    XCTAssertEqual(AutocorrectEngine.edits(from: "lisence", to: "license"), 2)
    XCTAssertEqual(AutocorrectEngine.edits(from: "", to: "abc"), 3)
  }

  private func afterSpace(_ typed: String, after before: String) throws -> String {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    let target = FixtureTextTarget(text: before)
    let autocorrect = AutocorrectEngine()
    autocorrect.decoder = TypingDecoder(model: model)
    let engine = TypingEngine(
      suggestionExecution: .immediate, target: target, autocorrect: autocorrect)
    engine.width = 402
    engine.letterOdds = model
    engine.clock = { [unowned self] in now }
    engine.configureForField()
    for key in typed.map({ KeyKind.character(String($0)) }) + [.space] {
      let frame = try XCTUnwrap(engine.layout.key(key)).frame
      let point = CGPoint(x: frame.midX, y: frame.midY)
      engine.touchBegan(id: 1, at: point)
      engine.touchEnded(id: 1, at: point)
      now += 0.15
    }
    return SmartPunctuation.plain(target.text)
  }
}
