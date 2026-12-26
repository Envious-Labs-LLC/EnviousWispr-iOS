import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

extension TypingEngineTests {
  func testNextWordSuggestionsAppendOnlyOnAPickInTheSameWordGap() throws {
    engine.letterOdds = try XCTUnwrap(TypingDecoderModel.bundled)
    type("thank ")
    let you = try XCTUnwrap(engine.suggestions.first { $0.replacement == "you" })
    XCTAssertEqual(you.kind, .nextWord)
    XCTAssertFalse(you.willAutoReplace)
    XCTAssertEqual(target.text, "thank ")
    engine.acceptSuggestion(you)
    XCTAssertEqual(target.text, "thank you ")
    type("f")
    engine.acceptSuggestion(you)
    XCTAssertEqual(target.text, "thank you f")
  }

  func testNextWordPredictionsRespectBoundaries() throws {
    engine.letterOdds = try XCTUnwrap(TypingDecoderModel.bundled)
    type("thank ")
    XCTAssertFalse(engine.suggestions.isEmpty)
    XCTAssertTrue(engine.suggestions.allSatisfy { $0.kind == .nextWord })
    for context in ["@thank ", "todo/thank ", "thank  "] {
      XCTAssertTrue(
        engine.autocorrect.suggestions(
          beforeInput: context, field: .text,
          autocorrectionType: .default, predictionModel: engine.letterOdds
        ).isEmpty, context)
    }
    for context in ["thanks. ", "hello\n"] {
      XCTAssertEqual(
        engine.autocorrect.suggestions(
          beforeInput: context, field: .text,
          autocorrectionType: .default, predictionModel: engine.letterOdds
        ).map(\.replacement), ["I", "the", "I'm"], context)
    }
    target.autocorrectionType = .no
    engine.refreshSuggestions()
    XCTAssertTrue(engine.suggestions.isEmpty)
  }

  /// An empty field and a new sentence offer three first words, capitalized as shift would
  /// be (not in a field without auto capitals); after a word the three slots are always filled.
  func testSentenceStartersAndNextWordsFillAllThreeSlots() throws {
    target.autocapitalizationType = .sentences
    engine.configureForField()
    engine.letterOdds = try XCTUnwrap(TypingDecoderModel.bundled)
    engine.refreshSuggestions()
    XCTAssertEqual(engine.suggestions.map(\.replacement), ["I", "The", "I'm"])
    XCTAssertTrue(engine.suggestions.allSatisfy { $0.kind == .nextWord && !$0.willAutoReplace })
    engine.acceptSuggestion(engine.suggestions[1])
    XCTAssertEqual(target.text, "The ")
    type("hi ")
    XCTAssertEqual(engine.suggestions.count, 3, "\(engine.suggestions.map(\.replacement))")
    XCTAssertTrue(engine.suggestions.allSatisfy { $0.kind == .nextWord })
    XCTAssertTrue(
      engine.suggestions.allSatisfy {
        $0.replacement.first?.isLowercase == true || $0.replacement == "I"
      })

    let model = engine.letterOdds
    func words(_ before: String, capitalized: Bool) -> [String] {
      engine.autocorrect.suggestions(
        beforeInput: before, field: .text, autocorrectionType: .default,
        predictionModel: model, capitalizesNext: capitalized
      ).map(\.replacement)
    }
    for context in ["Done. ", "Really? ", "Wow! ", "Hi\n", ""] {
      XCTAssertEqual(words(context, capitalized: true), ["I", "The", "I'm"], context)
    }
    XCTAssertEqual(
      words("zzqx ", capitalized: false), ["the", "to", "and"],
      "an unknown word: the commonest words")
    XCTAssertEqual(
      words("Running late, ", capitalized: false), ["I", "but", "and"],
      "after a comma, words that start a clause")
    XCTAssertEqual(words("at 7 ", capitalized: false), [], "not after a number")
    XCTAssertEqual(words("Done.", capitalized: true), [], "no space after the period yet")
    XCTAssertEqual(
      words("Done. ", capitalized: false), ["I", "the", "I'm"],
      "a field without auto capitals adds none")
  }

  /// A suggestion types its word and a space, so a space pressed right after it (a pick,
  /// then space out of habit) is swallowed, as on Apple's keyboard:
  /// a word, what was typed, or an emoji picked, then space.
  func testASpaceRightAfterASuggestionIsSwallowed() {
    type("prett")
    engine.acceptSuggestion(suggestion("pretty"))
    XCTAssertEqual(target.text, "pretty ")
    now += 0.15
    tap(.space)
    XCTAssertEqual(target.text, "pretty ", "one space, not two")
    type("good")
    XCTAssertEqual(target.text, "pretty good")

    type(" is th")
    engine.acceptSuggestion(suggestion("th", .keepLiteral))
    now += 0.15
    tap(.space)
    XCTAssertEqual(target.text, "pretty good is th ", "what you typed, kept from the left slot")

    engine.acceptSuggestion(suggestion("😡", .emoji))
    now += 0.7
    tap(.space)
    XCTAssertEqual(target.text, "pretty good is th 😡 ", "an emoji for the word before")
    now += 0.7
    tap(.space)
    XCTAssertEqual(target.text, "pretty good is th 😡  ", "a second press is a space you asked for")
  }

  func testTheSwallowedSpaceStillCountsTowardsAPeriod() {
    type("prett")
    engine.acceptSuggestion(suggestion("pretty"))
    now += 0.1
    tap(.space)
    now += 0.2
    tap(.space)
    XCTAssertEqual(target.text, "pretty. ")
  }

  func testASpaceAfterTheCursorMovedIsTyped() {
    type("prett")
    engine.acceptSuggestion(suggestion("pretty"))
    target.adjustTextPosition(byCharacterOffset: -7)
    engine.textDidChange()
    tap(.space)
    XCTAssertEqual(target.text, " pretty ")

    let field = FixtureTextTarget()
    field.autocapitalizationType = UITextAutocapitalizationType.none
    let keys = TypingEngine(
      suggestionExecution: .immediate, target: field, autocorrect: AutocorrectEngine())
    keys.width = 393
    keys.configureForField()
    let p = keys.layout.key(.character("p"))!.frame
    keys.touchBegan(id: 1, at: CGPoint(x: p.midX, y: p.midY))
    keys.touchEnded(id: 1, at: CGPoint(x: p.midX, y: p.midY))
    keys.acceptSuggestion(suggestion("pretty"))
    keys.textDidChange()
    let space = keys.layout.key(.space)!.frame
    keys.touchBegan(id: 2, at: CGPoint(x: space.midX, y: space.midY))
    keys.touchEnded(id: 2, at: CGPoint(x: space.midX, y: space.midY))
    XCTAssertEqual(
      field.text, "pretty ", "a host that reports the keys' own edit leaves it swallowed")
  }

  /// Typing over a selected word mid-sentence and then a space: the space already there is enough.
  /// A second press asks for one more, and the next word goes in after it.
  func testTheFirstSpaceMidSentenceIsHeldForTheNextWordAndASecondPressTypesIt() {
    typeOverBrown()
    type("black ")
    XCTAssertEqual(target.text, "the quick black fox", "one space, not two")
    type("cat")
    XCTAssertEqual(target.text, "the quick black cat fox", "the next word gets the space")
    tap(.space)
    XCTAssertEqual(target.text, "the quick black cat fox")
    tap(.space)
    XCTAssertEqual(target.text, "the quick black cat  fox", "a second press is one you asked for")
    for _ in 0..<5 { tap(.delete) }
    XCTAssertEqual(target.text, "the quick black fox")
    tap(.space)
    tap(.space)
    type("cat")
    XCTAssertEqual(target.text, "the quick black cat fox", "the next word gets the space")
    tap(.space)
    punctuate(",")
    XCTAssertEqual(target.text, "the quick black cat, fox", "a mark goes against the word")

    target.adjustTextPosition(byCharacterOffset: 4)
    engine.textDidChange()
    type(" jumps")
    target.adjustTextPosition(byCharacterOffset: -5)
    engine.textDidChange()
    tap(.space)
    XCTAssertEqual(
      target.text, "the quick black cat, fox  jumps", "after a space, a space you asked for")
  }

  /// Mid-sentence every press of the space bar after the held one types one space, however quick,
  /// and never a full stop. Delete takes back the last one and nothing else.
  func testEachFurtherSpaceMidSentenceTypesOneAndNeverAFullStop() {
    for pause in [0.1, 1] {
      let field = FixtureTextTarget(text: "Hello world")
      field.adjustTextPosition(byCharacterOffset: -6)
      let keys = TypingEngine(
        suggestionExecution: .immediate, target: field, autocorrect: AutocorrectEngine())
      keys.width = 393
      keys.clock = { [unowned self] in now }
      keys.configureForField()
      func press(_ kind: KeyKind) {
        let key = keys.layout.key(kind)!.frame
        now += pause
        keys.touchBegan(id: 1, at: CGPoint(x: key.midX, y: key.midY))
        keys.touchEnded(id: 1, at: CGPoint(x: key.midX, y: key.midY))
      }
      press(.space)
      XCTAssertEqual(field.text, "Hello world", "held, \(pause)")
      press(.space)
      XCTAssertEqual(field.text, "Hello  world", "\(pause)")
      press(.space)
      press(.space)
      XCTAssertEqual(field.text, "Hello    world", "\(pause)")
      press(.delete)
      press(.delete)
      XCTAssertEqual(field.text, "Hello  world", "\(pause)")
      for letter in ["b", "i", "g"] { press(.character(letter)) }
      XCTAssertEqual(field.text, "Hello big world", "\(pause)")

      press(.space)
      press(.space)
      press(.delete)
      XCTAssertEqual(field.text, "Hello big world", "delete takes the second press's, \(pause)")
      press(.delete)
      XCTAssertEqual(field.text, "Hello bi world", "and leaves none held, \(pause)")
    }
  }

  /// After a pick mid-sentence the first press is the one pressed out of habit; the next types.
  func testASecondSpaceAfterAPickMidSentenceIsTyped() {
    typeOverBrown()
    type("blac")
    engine.acceptSuggestion(suggestion("black"))
    now += 0.15
    tap(.space)
    XCTAssertEqual(target.text, "the quick black fox")
    now += 0.15
    tap(.space)
    XCTAssertEqual(target.text, "the quick black  fox")
    type("cat")
    XCTAssertEqual(target.text, "the quick black cat fox")
  }

  /// A held space reads as a typed one for the strip and the keys' page: the strip offers the
  /// next word (never the finished word's completions), a pick goes in after the held space
  /// rather than in the finished word's place, and 123 goes back to ABC.
  func testAHeldSpaceOffersTheNextWordAndGoesBackToLetters() throws {
    typeOverBrown()
    engine.letterOdds = try XCTUnwrap(TypingDecoderModel.bundled)
    type("thank ")
    XCTAssertEqual(target.text, "the quick thank fox")
    XCTAssertTrue(
      engine.suggestions.allSatisfy { $0.kind == .nextWord },
      "\(engine.suggestions.map(\.replacement))")
    let you = try XCTUnwrap(engine.suggestions.first { $0.replacement == "you" })
    engine.acceptSuggestion(you)
    XCTAssertEqual(target.text, "the quick thank you fox")
    XCTAssertTrue(
      engine.suggestions.allSatisfy { $0.kind == .nextWord },
      "\(engine.suggestions.map(\.replacement))")

    tap(.layerSwitch(.numbers))
    tap(.character("7"))
    tap(.space)
    XCTAssertEqual(target.text, "the quick thank you 7 fox")
    XCTAssertEqual(
      engine.layout.layer, .letters, "a held space goes back to ABC as a typed one does")
  }

  func testAnAutocorrectionMidSentenceHoldsItsSpaceAndDeleteStillOffersTheRevert() {
    type("see  ok")
    target.adjustTextPosition(byCharacterOffset: -3)
    engine.textDidChange()
    type("teh ")
    XCTAssertEqual(target.text, "see the ok")
    XCTAssertNotEqual(
      engine.suggestions.first?.kind, .revert, "not before delete, as after a typed space")
    tap(.delete)
    XCTAssertEqual(target.text, "see the ok", "delete takes the held space")
    XCTAssertEqual(engine.suggestions.first?.kind, .revert)
    engine.acceptSuggestion(engine.suggestions[0])
    XCTAssertEqual(target.text, "see teh ok", "the strip puts back what was typed")
    tap(.space)
    XCTAssertEqual(target.text, "see teh ok", "space keeps it, with no second space")
  }

  /// The strip's emoji tapped while the word is typed takes the word's place, with a space as any
  /// suggestion, as on Apple's keyboard; after the space it goes after the word. Delete then takes
  /// the space and the strip offers the word back, as after an autocorrection.
  func testAnEmojiTappedForTheWordBeingTypedTakesItsPlaceAndDeleteOffersTheWordBack() {
    let smile = KeyboardSuggestion(displayText: "😊", replacement: "😊", kind: .emoji)
    let pizza = KeyboardSuggestion(displayText: "🍕", replacement: "🍕", kind: .emoji)

    type("we smile")
    engine.acceptSuggestion(smile)
    XCTAssertEqual(target.text, "we 😊 ", "in the word's place, with its space")
    XCTAssertNotEqual(
      engine.suggestions.first?.kind, .revert, "not before delete, as after an autocorrection")
    tap(.delete)
    XCTAssertEqual(target.text, "we 😊", "delete takes the space")
    XCTAssertEqual(
      engine.suggestions.first, suggestion("smile", .revert), "and the strip offers the word back")
    engine.acceptSuggestion(engine.suggestions[0])
    XCTAssertEqual(target.text, "we smile")

    type(" pizza ")
    engine.acceptSuggestion(pizza)
    XCTAssertEqual(target.text, "we smile pizza 🍕 ", "after the space, after the word")
  }

  func testAPickedSuggestionMidSentenceTypesNoSecondSpace() {
    typeOverBrown()
    type("blac")
    engine.acceptSuggestion(suggestion("black"))
    XCTAssertEqual(target.text, "the quick black fox")
    now += 0.15
    tap(.space)
    XCTAssertEqual(target.text, "the quick black fox", "the space after the cursor is the one")
    type("cat")
    XCTAssertEqual(target.text, "the quick black cat fox")

    target.adjustTextPosition(byCharacterOffset: 4)
    engine.textDidChange()
    type(" jumps")
    punctuate(".")
    target.adjustTextPosition(byCharacterOffset: -1)
    engine.textDidChange()
    engine.acceptSuggestion(suggestion("jumped"))
    XCTAssertEqual(target.text, "the quick black cat fox jumped.", "no space before a closing mark")
    for mark in [",", "!", "?", ";", ":", ")", "\"", "'", "’", "”"] {
      let field = FixtureTextTarget(text: "word" + mark)
      field.adjustTextPosition(byCharacterOffset: -1)
      let keys = TypingEngine(
        suggestionExecution: .immediate, target: field, autocorrect: AutocorrectEngine())
      XCTAssertTrue(keys.textAfterSeparates, mark)
    }
  }

  /// "th", then the e aimed a few points high 80 ms later, on the strip's lower half under
  /// its left slot. As a pick it would type "th" and a space. While you type, the keys take it.
  func testATapOnTheStripsLowerHalfWhileTypingTypesTheKeyBelow() {
    type("on t")
    tap(.character("h"))
    let e = engine.layout.key(.character("e"))!
    let strip = engine.layout.stripFrame
    let aimedHigh = CGPoint(x: e.frame.midX, y: strip.maxY - 6)
    XCTAssertLessThan(
      aimedHigh.y, engine.layout.touchAreaFrame.minY, "on the strip, above the keys' touch area")
    now += 0.08
    XCTAssertTrue(engine.takesStripTouch(at: aimedHigh))
    XCTAssertFalse(
      engine.takesStripTouch(at: CGPoint(x: aimedHigh.x, y: strip.minY + 6)),
      "the upper half stays the strip's")
    XCTAssertEqual(engine.key(at: aimedHigh)?.kind, .character("e"))
    engine.touchBegan(id: 9, at: aimedHigh)
    engine.touchEnded(id: 9, at: aimedHigh)
    XCTAssertEqual(target.text, "on the")
    now += 0.1
    tap(.space)
    XCTAssertEqual(target.text, "on the ")

    now += 0.3
    XCTAssertFalse(engine.takesStripTouch(at: aimedHigh), "after a pause a pick is a pick")
    down(1, .character("a"))
    XCTAssertTrue(engine.takesStripTouch(at: aimedHigh), "while a key is down")
    up(1, .character("a"))
  }

  /// The same through the view: the key plane lies over the strip and claims its lower half
  /// while you type, so the suggestions never see the touch.
  func testTheKeysTakeTheStripsLowerHalfWhileTyping() {
    let view = TypingKeyboardView.upright(target)
    var clock: TimeInterval = 50
    view.engine.clock = { clock }
    view.frame = CGRect(x: 0, y: 0, width: 402, height: 262)
    view.layoutIfNeeded()
    let layout = view.engine.layout
    let e = layout.key(.character("e"))!
    let aimedHigh = CGPoint(x: e.frame.midX, y: layout.stripFrame.maxY - 6)
    XCTAssertFalse(view.hitTest(aimedHigh, with: nil) === view.plane, "the strip's, before typing")

    for (id, letter) in ["t", "h"].enumerated() {
      let key = layout.key(.character(letter))!
      let sample = TouchSample(point: CGPoint(x: key.frame.midX, y: key.frame.midY), timestamp: 0)
      view.plane.began(id: id + 1, sample: sample)
      view.plane.ended(id: id + 1, sample: sample)
      clock += 0.1
    }
    XCTAssertTrue(view.hitTest(aimedHigh, with: nil) === view.plane)
    let sample = TouchSample(point: aimedHigh, timestamp: 0)
    view.plane.began(id: 3, sample: sample)
    view.plane.ended(id: 3, sample: sample)
    XCTAssertEqual(target.text, "the")

    let p = layout.key(.character("p"))!
    let overP = CGPoint(x: p.frame.midX, y: layout.stripBarFrame.maxY - 5)
    let microphoneCentre = CGPoint(x: view.microphone.frame.midX, y: layout.metrics.stripTextCenter)
    XCTAssertTrue(
      view.hitTest(overP, with: nil) === view.plane,
      "a high P mid-word is the keys', not the microphone's")
    XCTAssertTrue(
      view.hitTest(microphoneCentre, with: nil) === view.microphone,
      "the capsule's centre is still the microphone's")

    clock += 1
    XCTAssertFalse(
      view.hitTest(aimedHigh, with: nil) === view.plane, "the strip's again after a pause")
    XCTAssertTrue(
      view.hitTest(overP, with: nil) === view.microphone,
      "after a pause the microphone has its full height again")
  }

  /// Holding the space bar still starts the trackpad, as Apple's does, so letting go types
  /// nothing: a hold meant to move the cursor typed a space beside the one already there.
  func testHoldingSpaceStillStartsTheTrackpadAndTypesNoSpace() {
    type("hello ")
    let space = point(.space)
    engine.touchBegan(id: 1, at: space)
    engine.holdSpace(forTouch: 1)
    XCTAssertTrue(engine.isTrackpadActive)
    engine.touchEnded(id: 1, at: space)
    XCTAssertEqual(target.text, "hello ")

    engine.touchBegan(id: 2, at: space)
    engine.holdSpace(forTouch: 2)
    let left = CGPoint(
      x: space.x - TypingEngine.trackpadWidth(" ") - TypingEngine.trackpadWidth("o") - 1, y: space.y
    )
    engine.touchMoved(id: 2, to: left)
    engine.touchEnded(id: 2, at: left)
    XCTAssertEqual(target.text, "hello ")
    XCTAssertEqual(target.cursorIndex, 4, "sliding after the hold moves the cursor")
  }

  func testTheSpaceBarsHoldTimerStartsTheTrackpad() {
    type("hi ")
    let plane = KeyboardKeyPlaneView(engine: engine)
    let sample = TouchSample(point: point(.space), timestamp: 0)
    plane.began(id: 1, sample: sample)
    plane.ended(id: 1, sample: sample)
    XCTAssertEqual(target.text, "hi  ", "a tap types a space")

    plane.began(id: 2, sample: sample)
    // settle: the hold timer has no other signal than its own clock.
    RunLoop.main.run(until: Date().addingTimeInterval(TypingEngine.trackpadHoldDelay + 0.15))
    XCTAssertTrue(engine.isTrackpadActive)
    plane.ended(id: 2, sample: sample)
    XCTAssertEqual(target.text, "hi  ", "a hold types none")
  }
}
