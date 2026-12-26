import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

/// A half typed word of four letters or more is offered in the strip, without taking a typing
/// mistake's correction, and the space bar leaves it as typed when the taps show care.
@MainActor
final class HalfTypedWordTests: XCTestCase {
  private var now: TimeInterval = 500

  // `onSpace` is what the space bar puts in: "stati" is one letter short of "static" too.
  private let halfTyped = [
    (before: "See you both ", typed: "tomor", wanted: "tomorrow", onSpace: "tomor"),
    (before: "At the corner by the ", typed: "libr", wanted: "library", onSpace: "libr"),
    (before: "At the corner by the ", typed: "stati", wanted: "station", onSpace: "static"),
    (before: "I can't find my keys ", typed: "anywh", wanted: "anywhere", onSpace: "anywh"),
    (before: "I think that ", typed: "restau", wanted: "restaurant", onSpace: "restau"),
  ]

  // Common English misspellings, written for this test (taken from no outside list).
  private let mistakes = [
    ("teh", "the"), ("recieve", "receive"), ("beleive", "believe"), ("definately", "definitely"),
    ("seperate", "separate"), ("occured", "occurred"), ("tommorow", "tomorrow"),
    ("tomorow", "tomorrow"), ("libary", "library"), ("statoin", "station"), ("wierd", "weird"),
    ("freind", "friend"), ("thier", "their"), ("becuase", "because"), ("wich", "which"),
    ("untill", "until"), ("adress", "address"), ("agian", "again"), ("arguement", "argument"),
    ("begining", "beginning"), ("buisness", "business"), ("comming", "coming"),
    ("goverment", "government"), ("happend", "happened"), ("neccessary", "necessary"),
    ("realy", "really"), ("remeber", "remember"), ("restaraunt", "restaurant"),
    ("suprise", "surprise"), ("truely", "truly"),
  ]

  func testAHalfTypedWordIsOfferedPastThreeLetters() throws {
    for word in halfTyped {
      let engine = try typing(word.typed, after: word.before).engine
      XCTAssertTrue(offered(engine).contains(word.wanted), "\(word.typed): \(offered(engine))")
    }
    // Past six letters too.
    let long = try typing("informat", after: "I need more ").engine
    XCTAssertTrue(offered(long).contains("information"), "\(offered(long))")
    // A word of your own that starts the same keeps its place in front of the dictionary's.
    let own = try typing("tomor", after: "See you both ", ownWords: ["Tomorrowland"]).engine
    XCTAssertEqual(offered(own).first, "Tomorrowland", "\(offered(own))")
  }

  func testTheSpaceBarKeepsAHalfTypedWordTypedWithCare() throws {
    for word in halfTyped {
      let (engine, target) = try typing(word.typed, after: word.before)
      try tap(.space, on: engine)
      XCTAssertEqual(SmartPunctuation.plain(target.text), word.before + word.onSpace + " ")
    }
  }

  /// A word no list has, every tap on the middle of its key: a name or slang, not a slip.
  func testTheSpaceBarKeepsNamesAndSlangTypedWithCare() throws {
    for (before, typed) in [
      ("We had lunch with ", "linh"), ("Say hello to ", "duc"), ("That puppy is so ", "adorbs"),
      ("The band was ", "highkey"),
    ] {
      let (engine, target) = try typing(typed, after: before)
      try tap(.space, on: engine)
      XCTAssertEqual(SmartPunctuation.plain(target.text), before + typed + " ")
    }
  }

  /// Taps that scatter as in fast typing: a neighbouring key is a slip, and is put right.
  func testTheSpaceBarStillFixesASlipInFastTyping() throws {
    for (before, typed, slip, meant) in [
      ("Turn the ", "mudic", 2, "music"), ("Pour me a ", "glasd", 4, "glass"),
      ("We need more ", "papet", 4, "paper"),
    ] {
      let (engine, target) = try typing("", after: before)
      for (i, letter) in typed.enumerated() {
        let away: CGFloat = i % 2 == 0 ? 9 : -9
        // The slip landed just over the edge of the key that was meant, from the left.
        let x: CGFloat = i == slip ? -14 : away
        try tap(.character(String(letter)), on: engine, off: CGPoint(x: x, y: -away))
      }
      try tap(.space, on: engine)
      XCTAssertEqual(SmartPunctuation.plain(target.text), before + meant + " ")
    }
  }

  func testTypingMistakesKeepTheirCorrection() throws {
    for (typed, correction) in mistakes {
      let engine = try typing(typed, after: "x ").engine
      XCTAssertTrue(offered(engine).contains(correction), "\(typed): \(offered(engine))")
    }
    // A rare word that merely starts the same takes no place.
    let engine = try typing("untill", after: "x ").engine
    XCTAssertFalse(offered(engine).contains("untilled"), "\(offered(engine))")
  }

  private func typing(_ typed: String, after before: String, ownWords: [String] = []) throws
    -> (engine: TypingEngine, target: FixtureTextTarget)
  {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    let target = FixtureTextTarget(text: before)
    let autocorrect = AutocorrectEngine()
    autocorrect.decoder = TypingDecoder(model: model)
    autocorrect.setVocabulary(ownWords)
    let engine = TypingEngine(
      suggestionExecution: .immediate, target: target, autocorrect: autocorrect)
    engine.width = 402
    engine.letterOdds = model
    engine.clock = { [unowned self] in now }
    engine.configureForField()
    for letter in typed { try tap(.character(String(letter)), on: engine) }
    return (engine, target)
  }

  private func tap(_ kind: KeyKind, on engine: TypingEngine, off: CGPoint = .zero) throws {
    let frame = try XCTUnwrap(engine.layout.key(kind)).frame
    let point = CGPoint(x: frame.midX + off.x, y: frame.midY + off.y)
    engine.touchBegan(id: 1, at: point)
    engine.touchEnded(id: 1, at: point)
    now += 0.15
  }

  /// The middle and right places of the strip.
  private func offered(_ engine: TypingEngine) -> [String] {
    engine.suggestions.dropFirst().map { SmartPunctuation.plain($0.replacement) }
  }
}
