import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

/// Issue #34: everyday sentences typed through the keyboard, half that need the apostrophe and
/// half that don't, and the change to a word two back with its delete and revert.
@MainActor
final class ContractionTests: XCTestCase {
  private var savedMajorVersion = 0

  override func setUp() async throws {
    savedMajorVersion = SystemVersion.major
    SystemVersion.major = 27
  }

  override func tearDown() async throws {
    SystemVersion.major = savedMajorVersion
  }

  private static let needTheApostrophe = [
    "we're all set", "we'll figure it out", "it's freezing outside", "wait we're missing someone",
    "we're going to be late", "we'll see you there", "it's been a long day",
    "I'll be there in ten minutes", "I'd love to join you", "we'd love to have you over",
    "it's not a big deal", "we're almost there", "I'll let you know", "I'd like a coffee please",
    "I think we're good", "hope it's okay", "we'll call you tonight", "we're on our way",
    "it's your turn", "I'll send it over", "I don't know if we're ready", "it's going to rain",
    "we're so happy for you", "we'll be right back", "sorry we're closed today",
    "I'll take care of it", "it's all good", "we'll talk later", "I'd rather not",
    "we're still at the office", "let's go get lunch", "it's time to go", "yeah we're coming",
    "we're having dinner", "it's too late now", "we'll pick you up at eight",
    "I'll text you when I land", "we're out of milk", "it's such a nice day",
    "I guess we'll find out", "it's cold and rainy", "it's funny how", "it's weird that",
    "it's late so", "can you believe it's already december",
    "it's good to see you", "i thought we're all set",
  ]

  private static let needNone = [
    "they were all set", "were you there last night", "the kids were asleep",
    "we were going to be late", "were they able to come", "what were you thinking",
    "i did it as well", "she sings well enough", "well done everyone", "well that was fun",
    "the dog wagged its tail", "the company lost its way", "its color is fading",
    "he has been ill all week", "i felt ill after dinner", "please show your id at the door",
    "the user id is wrong", "they wed in june", "were there any problems",
    "how were the pancakes", "the people we met were so nice", "things were going well",
    "all of us were tired", "the app crashed and its logs are gone",
    "the team and its coach arrived", "he lets me borrow his car",
    "the shop sells shell necklaces", "that was a hell of a game", "the shed behind the house",
    "your keys were on the table", "i wish you were here", "if i were you i would wait",
    "if it were up to me", "as well as the other one", "the well ran dry",
    "he is doing really well", "where were we", "we were on our way",
    "they were still at the office", "its own rules apply", "every child has its right to exist",
    "the company keeps its cool when asked", "the sink and its hot and cold taps",
    "the report and its present findings", "the team did its best to win",
    "the band saved its best for last", "i think its good points outweigh the bad",
    "the people we thought were all set needed more time",
  ]

  func testSentencesThatNeedTheApostropheGetIt() throws {
    for sentence in Self.needTheApostrophe {
      let rig = try Rig()
      rig.type(sentence.filter { $0 != "'" }.lowercased() + " ")
      XCTAssertEqual(rig.plain.lowercased(), sentence.lowercased() + " ")
    }
  }

  func testSentencesThatNeedNoneStayAsTyped() throws {
    for sentence in Self.needNone {
      let rig = try Rig()
      rig.type(sentence + " ")
      XCTAssertEqual(rig.plain.lowercased(), sentence + " ")
    }
  }

  func testWordTwoBackChangesAtTheThirdWordAndDeleteAndRevertPutItBack() throws {
    let rig = try Rig()
    rig.type("were all ")
    XCTAssertEqual(rig.plain, "Were all ")
    rig.type("set ")
    XCTAssertEqual(rig.plain, "We're all set ")

    rig.tap(.delete)
    XCTAssertEqual(rig.plain, "Were all set ")
    let reapply = try XCTUnwrap(
      rig.engine.suggestions.first { $0.kind == .secondary && $0.replacement == "We're all set" })
    rig.engine.acceptSuggestion(reapply)
    XCTAssertEqual(rig.plain, "We're all set ")
    let revert = try XCTUnwrap(rig.engine.suggestions.first { $0.kind == .revert })
    XCTAssertEqual(revert.replacement, "Were all set")
    rig.engine.acceptSuggestion(revert)
    XCTAssertEqual(rig.plain, "Were all set ")
  }

  func testItsWaitsForTheThirdWord() throws {
    let rig = try Rig()
    rig.type("its going ")
    XCTAssertEqual(rig.plain, "Its going ")
    rig.type("well ")
    XCTAssertEqual(rig.plain, "It's going well ")
  }

  func testWordTwoBackChangesWhileTheThirdIsCorrected() throws {
    let rig = try Rig()
    rig.type("its like teh ")
    XCTAssertEqual(rig.plain, "It's like the ")
    rig.tap(.delete)
    XCTAssertEqual(rig.plain, "Its like the ")
  }

  func testPunctuationSettlesIts() throws {
    let rig = try Rig()
    rig.type("its fine.")
    XCTAssertEqual(rig.plain, "It's fine.")
  }

  func testAutocorrectOffLeavesTheWordTwoBack() throws {
    let rig = try Rig()
    rig.engine.options = TypingOptions(autocorrects: false)
    rig.type("were all set ")
    XCTAssertEqual(rig.plain, "Were all set ")
  }

  func testWordFoundInTheFieldIsNeverChangedFromTwoWordsOn() throws {
    for (found, typed) in [("Were ", "all set "), ("Were", " all set ")] {
      let rig = try Rig(holding: found)
      rig.type(typed)
      XCTAssertEqual(rig.plain, "Were all set ", found.debugDescription)
    }
  }

  @MainActor
  private struct Rig {
    let target = FixtureTextTarget()
    let engine: TypingEngine
    private let advance: () -> Void

    init(holding text: String = "") throws {
      target.documentIdentifier = UUID()
      if !text.isEmpty { target.insertText(text) }
      let model = try XCTUnwrap(TypingDecoderModel.bundled)
      let checker = SystemTextChecker()
      checker.warmUp()
      let autocorrect = AutocorrectEngine(checker: checker)
      autocorrect.decoder = TypingDecoder(model: model)
      engine = TypingEngine(
        suggestionExecution: .immediate, target: target, autocorrect: autocorrect)
      engine.width = 402
      engine.letterOdds = model
      var now: TimeInterval = 500
      engine.clock = { now }
      advance = { now += 0.15 }
      engine.configureForField()
    }

    /// The field's text with straight apostrophes.
    var plain: String { SmartPunctuation.plain(target.text) }

    /// Types letters and spaces on the letters, and punctuation on the numbers page.
    func type(_ text: String) {
      for character in text {
        if character == " " {
          tap(.space)
        } else if character.isLetter {
          tap(.character(String(character).lowercased()))
        } else {
          tap(.layerSwitch(.numbers))
          tap(.character(String(character)))
        }
      }
    }

    func tap(_ kind: KeyKind) {
      let frame = engine.layout.key(kind)!.frame
      let point = CGPoint(x: frame.midX, y: frame.midY)
      engine.touchBegan(id: 1, at: point)
      engine.touchEnded(id: 1, at: point)
      advance()
    }
  }
}
