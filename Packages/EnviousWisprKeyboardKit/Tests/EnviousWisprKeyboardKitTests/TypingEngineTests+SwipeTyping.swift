import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

extension TypingEngineTests {
  /// The person's own words reach Swipe typing: a word no dictionary or model has
  /// ("zephyrterm") is swiped once it's in the list.
  func testSwipeTypesYourVocabularyWords() throws {
    let (before, beforePlane) = try swipeKeyboard()
    swipe("zephyrterm", on: beforePlane)
    XCTAssertNotEqual(before.text, "zephyrterm", "not a word Swipe typing knows")
    let (field, plane) = try swipeKeyboard()
    plane.engine.autocorrect.setVocabulary(["zephyrterm"])
    swipe("zephyrterm", on: plane)
    XCTAssertEqual(field.text, "zephyrterm")
  }

  /// A word of someone's own in capitals never takes a swiped word's place.
  /// "HELO" from Contacts outranks the model's "hello" (rarer in its books than your own words
  /// cost), and "THE" takes the place of "the"; the swipe types "hello" and "the", the strip
  /// offers "HELO", and caps lock still swipes it.
  func testASwipeTypesTheOrdinaryWordAndOffersYourWordInCapitals() throws {
    let (field, plane) = try swipeKeyboard()
    plane.engine.autocorrect.loadLexiconEntries([("HELO", "HELO"), ("THE", "THE")])
    swipe("hello", on: plane)
    XCTAssertEqual(field.text, "hello")
    XCTAssertTrue(
      plane.engine.suggestions.contains { $0.replacement == "HELO" }, "offered in the strip")
    swipe("the", on: plane)
    XCTAssertEqual(field.text, "hello the")
    let (locked, capsKeys) = try swipeKeyboard()
    capsKeys.engine.autocorrect.loadLexiconEntries([("HELO", "HELO")])
    tap(.shift, on: capsKeys)
    tap(.shift, on: capsKeys)
    swipe("hello", on: capsKeys)
    XCTAssertEqual(locked.text, "HELO", "caps lock")
  }

  func testKeyFeedbackFiresOnceOnTouchDownBeforeTheKeyTypes() {
    target.autocorrectionType = .no
    let plane = KeyboardKeyPlaneView(engine: engine)
    var downs: [(kind: KeyKind, text: String)] = []
    plane.onKeyDown = { [unowned self] kind in downs.append((kind, self.target.text)) }

    // Rollover: the second letter ticks as it goes down, before either letter is typed.
    plane.began(id: 1, sample: sample(point(.character("t"))))
    plane.began(id: 2, sample: sample(point(.character("h"))))
    XCTAssertEqual(downs.map(\.kind), [.character("t"), .character("h")])
    XCTAssertEqual(downs.map(\.text), ["", ""], "the tick comes before the rollover types t")
    plane.ended(id: 1, sample: sample(point(.character("t"))))
    plane.ended(id: 2, sample: sample(point(.character("h"))))
    XCTAssertEqual(target.text, "th")
    XCTAssertEqual(downs.count, 2, "lifting a key never ticks")

    // Every other key ticks once on the way down, before it acts.
    downs.removeAll()
    let kinds: [KeyKind] = [.space, .delete, .shift, .returnKey, .layerSwitch(.numbers)]
    for kind in kinds { tap(kind, on: plane) }
    XCTAssertEqual(downs.map(\.kind), kinds)
    XCTAssertEqual(downs.map(\.text), ["th", "th ", "th", "th", "th\n"])
  }

  func testASwipeTypesItsWordAndTheNextOneASpaceLater() throws {
    let (field, plane) = try swipeKeyboard()
    swipe("hello", on: plane)
    XCTAssertEqual(field.text, "hello", "no space before the first word, none after it")
    XCTAssertFalse(plane.engine.isSwiping)
    swipe("world", on: plane)
    XCTAssertEqual(field.text, "hello world")
    tap(.space, on: plane)
    swipe("keyboard", on: plane)
    XCTAssertEqual(field.text, "hello world keyboard", "no second space after one typed")
  }

  /// In a field that capitalises sentences, swiping "this" and "is", then tapping "a" (or sliding
  /// on it a little, or a little too far and back), then swiping "test" types "This is a test";
  /// after a full stop the next swipe starts the sentence with a capital.
  func testThisIsATestSwipedWithASingleLetterBetween() throws {
    for step in ["tap", "small slide", "slide out and back"] {
      let (field, plane) = try swipeKeyboard()
      field.autocapitalizationType = .sentences
      plane.engine.refreshAutoCapitalization()
      swipe("this", on: plane)
      swipe("is", on: plane)
      let key = try XCTUnwrap(plane.engine.layout.key(.character("a")))
      let a = CGPoint(x: key.frame.midX, y: key.frame.midY)
      switch step {
      case "tap":
        tap(.character("a"), on: plane)
      case "small slide":
        swipe(points: [a, CGPoint(x: a.x + 4, y: a.y), CGPoint(x: a.x + 8, y: a.y + 2)], on: plane)
      default:
        // Past the swipe threshold (a key's pitch), so it is read as a swipe.
        let far = plane.engine.layout.swipePitch * 1.3
        let out = stride(from: 0, through: far, by: 3).map { CGPoint(x: a.x + $0, y: a.y) }
        swipe(points: out + out.reversed().dropFirst(), on: plane)
      }
      swipe("test", on: plane)
      XCTAssertEqual(field.text, "This is a test", step)
    }

    let (field, plane) = try swipeKeyboard()
    field.autocapitalizationType = .sentences
    plane.engine.refreshAutoCapitalization()
    for word in ["this", "is"] { swipe(word, on: plane) }
    tap(.character("a"), on: plane)
    swipe("test", on: plane)
    tap(.layerSwitch(.numbers), on: plane)
    tap(.character("."), on: plane)
    tap(.layerSwitch(.letters), on: plane)
    swipe("it", on: plane)
    swipe("works", on: plane)
    XCTAssertEqual(field.text, "This is a test. It works")

    // A word a swipe back to its first key can mean ("lol" on l) still reads as itself.
    XCTAssertTrue(SwipeTyping.word("lol", startsAndEndsWith: "l"))
    XCTAssertFalse(SwipeTyping.word("as", startsAndEndsWith: "a"))
  }

  // MARK: - The host's update after our own insert

  /// A host reports `textDidChange` for the keys' own edits, on the next runloop in
  /// some apps: the echo leaves the swipe's pending space and its word alone.
  func testAHostEchoAfterASwipeKeepsItsPendingSpace() throws {
    let (field, plane) = try swipeKeyboard()
    field.autocapitalizationType = .sentences
    plane.engine.refreshAutoCapitalization()
    swipe("this", on: plane)
    plane.engine.textDidChange()
    swipe("is", on: plane)
    plane.engine.textDidChange()
    tap(.character("a"), on: plane)
    swipe("test", on: plane)
    XCTAssertEqual(field.text, "This is a test")
  }

  /// A host whose proxy lags `insertText` sends `textDidChange` while still
  /// reporting the text from before it, nothing, or an empty string: word boundaries and
  /// casing read what the keys typed, so the space and the lowercase stay right.
  func testALaggingHostKeepsThePendingSpaceAndAddsNoStrayCapital() throws {
    for lag in LaggingField.Lag.allCases {
      let field = LaggingField()
      field.lag = lag
      let (_, plane) = try swipeKeyboard(target: field)
      field.autocapitalizationType = .sentences
      plane.engine.refreshAutoCapitalization()
      swipe("this", on: plane)
      plane.engine.textDidChange()
      swipe("is", on: plane)
      plane.engine.textDidChange()
      tap(.character("a"), on: plane)
      swipe("test", on: plane)
      XCTAssertEqual(field.text, "This is a test", "\(lag)")
    }
  }

  /// A host that stays behind longer than the keys believe one (`typingContextLifetime`)
  /// is read as it reports, so the swipe's pending space is no longer trusted.
  func testAHostStillBehindAfterTheLifetimeIsNoLongerBelieved() throws {
    let field = LaggingField()
    field.lag = .nothing
    let (_, plane) = try swipeKeyboard(target: field)
    plane.engine.clock = { [unowned self] in self.now }
    swipe("hello", on: plane)
    now += TypingEngine.typingContextLifetime + 1
    plane.engine.textDidChange()
    tap(.character("w"), on: plane)
    XCTAssertEqual(field.text, "hellow", "read as the host reports")
  }

  /// Text changed elsewhere, or a cursor move, is not our own echo: it still takes the
  /// swipe's pending space, and casing reads where the cursor now is.
  func testAChangeFromElsewhereOrACursorMoveDropsThePendingSpace() throws {
    for change in ["host edit", "cursor move"] {
      let (field, plane) = try swipeKeyboard()
      field.autocapitalizationType = .sentences
      plane.engine.refreshAutoCapitalization()
      swipe("hello", on: plane)
      XCTAssertEqual(field.text, "Hello")
      if change == "host edit" {
        field.insertText("x")
      } else {
        field.adjustTextPosition(byCharacterOffset: -field.cursorIndex)
      }
      plane.engine.textDidChange()
      XCTAssertEqual(
        plane.engine.isUppercase, change == "cursor move", "a cursor at the field's start")
      tap(.character("w"), on: plane)
      XCTAssertEqual(field.text, change == "host edit" ? "Helloxw" : "WHello", change)
    }
  }

  /// A delete slide right after a swipe (inside the short window a lagging host is believed)
  /// takes the swiped word's pending space with it: the next tap starts a new word.
  func testADeleteSlideRightAfterASwipeTakesItsPendingSpace() throws {
    let (field, plane) = try swipeKeyboard()
    field.autocapitalizationType = .sentences
    plane.engine.refreshAutoCapitalization()
    swipe("this", on: plane)
    swipe("test", on: plane)
    XCTAssertEqual(field.text, "This test")

    let step = plane.engine.layout.letterWidth
    let slide = DeleteWordSwipe(engine: plane.engine, touchID: 1, startX: 0)
    slide.move(to: -step * 1.2)
    XCTAssertEqual(field.text, "This ")
    tap(.character("a"), on: plane)
    XCTAssertEqual(field.text, "This a", "one space, not two")
  }

  /// Safari's address bar (a `.webSearch` field) types words exactly as a text field does: the
  /// same swipe, autocorrection on space and next-word suggestions. Only its `.` key is new.
  func testAWebSearchFieldTypesWordsAsATextFieldDoes() throws {
    func typing(in keyboardType: UIKeyboardType) throws -> (
      swipes: Bool, text: String, suggestions: [String]
    ) {
      let field = FixtureTextTarget()
      field.keyboardType = keyboardType
      let (_, plane) = try swipeKeyboard(target: field)
      plane.engine.letterOdds = try XCTUnwrap(TypingDecoderModel.bundled)
      let swipes = plane.engine.allowsSwipes
      swipe("hello", on: plane)
      for letter in "teh" { tap(.character(String(letter)), on: plane) }
      tap(.space, on: plane)
      return (swipes, field.text, plane.engine.suggestions.map(\.replacement))
    }
    let text = try typing(in: .default)
    let search = try typing(in: .webSearch)
    XCTAssertTrue(search.swipes)
    XCTAssertEqual(search.text, "hello the ", "swiped, then autocorrected on space")
    XCTAssertEqual(search.text, text.text)
    XCTAssertFalse(search.suggestions.isEmpty)
    XCTAssertEqual(search.suggestions, text.suggestions)
  }

  /// An autocorrection on space, with a host that still reports the text from before it: the
  /// next swipe reads the corrected text, so it adds no second space.
  func testAnAutocorrectionOnSpaceBehindAHostThenASwipeAddsNoSecondSpace() throws {
    let field = StaleField()
    let (_, plane) = try swipeKeyboard(target: field)
    for letter in "teh" { tap(.character(String(letter)), on: plane) }
    tap(.space, on: plane)
    XCTAssertEqual(field.text, "the ", "autocorrected on space")
    field.stale = "teh"
    plane.engine.textDidChange()
    swipe("world", on: plane)
    XCTAssertEqual(field.text, "the world", "no second space")
  }

  /// A field cleared from somewhere else (a send) takes the swipe's pending space with it:
  /// the next tap starts an empty field, capital and all.
  func testAFieldClearedAfterASwipeTakesThePendingSpaceWithIt() throws {
    let (field, plane) = try swipeKeyboard()
    field.autocapitalizationType = .sentences
    plane.engine.refreshAutoCapitalization()
    swipe("hello", on: plane)
    XCTAssertEqual(field.text, "Hello")
    while !field.text.isEmpty { field.deleteBackward() }
    plane.engine.textDidChange()
    XCTAssertTrue(plane.engine.isUppercase, "an empty field starts a sentence")
    tap(.character("a"), on: plane)
    XCTAssertEqual(field.text, "A", "no space and a capital")
  }

  /// A swipe whose word carries an apostrophe goes in with a smart quote, while the keys read
  /// the host's straight one: the echo still matches, so the pending space stays.
  func testASmartQuoteSwipeKeepsItsPendingSpaceAcrossAnEcho() throws {
    let (field, plane) = try swipeKeyboard()
    field.smartQuotesType = .yes
    let key = try XCTUnwrap(plane.engine.layout.key(.character("t")))
    plane.engine.touchBegan(id: 90, at: CGPoint(x: key.frame.midX, y: key.frame.midY))
    plane.engine.beginSwipe(touchID: 90)
    plane.engine.endSwipe(typing: ["don't"])
    XCTAssertEqual(field.text, "don\u{2019}t", "smart quotes curled it")
    plane.engine.textDidChange()
    tap(.character("w"), on: plane)
    XCTAssertEqual(field.text, "don\u{2019}t w")
  }

  /// A delete right after a pick, with a host still reporting the word before it: the held
  /// space goes, not a letter.
  func testADeleteAfterAPickBehindAHostTakesTheHeldSpaceNotALetter() throws {
    let field = StaleField(text: "teh world")
    let (_, plane) = try swipeKeyboard(target: field)
    field.adjustTextPosition(byCharacterOffset: -6)
    plane.engine.textDidChange()
    let pick = try XCTUnwrap(plane.engine.suggestions.first { $0.replacement == "the" })
    plane.engine.acceptSuggestion(pick)
    XCTAssertEqual(field.text, "the world")
    field.stale = ""
    tap(.delete, on: plane)
    XCTAssertEqual(field.text, "the world", "the held space goes, not a letter")
  }

  /// Another of the swipe's readings picked from the strip, with a host still reporting the
  /// old word: the new word keeps its pending space.
  func testAPickedSwipeReadingBehindAHostKeepsItsPendingSpace() throws {
    let field = StaleField()
    let (_, plane) = try swipeKeyboard(target: field)
    let key = try XCTUnwrap(plane.engine.layout.key(.character("h")))
    plane.engine.touchBegan(id: 91, at: CGPoint(x: key.frame.midX, y: key.frame.midY))
    plane.engine.beginSwipe(touchID: 91)
    plane.engine.endSwipe(typing: ["hello", "hullo"])
    XCTAssertEqual(field.text, "hello")
    field.stale = "hello"
    let reading = try XCTUnwrap(plane.engine.suggestions.first { $0.replacement == "hullo" })
    plane.engine.acceptSuggestion(reading)
    XCTAssertEqual(field.text, "hullo")
    plane.engine.textDidChange()
    tap(.character("a"), on: plane)
    XCTAssertEqual(field.text, "hullo a")
  }

  /// The plane hands the decoder each touch's time, so a pause on a letter the stroke runs
  /// over counts: "tired" with the finger slowing on r, "tied" on the same path without.
  func testASwipeReadsWhereTheFingerPaused() throws {
    for (pauses, word) in [(Set([2]), "tired"), (Set<Int>(), "tied")] {
      let (field, plane) = try swipeKeyboard()
      let (points, times) = SwipePath.timed(
        "tired", keys: plane.engine.swipeKeys, pausingOn: pauses)
      let start: TimeInterval = 100
      plane.began(id: 50, sample: TouchSample(point: points[0], timestamp: start + times[0]))
      for (point, time) in zip(points, times).dropFirst() {
        plane.moved(id: 50, sample: TouchSample(point: point, timestamp: start + time))
      }
      plane.ended(
        id: 50,
        sample: TouchSample(
          point: points[points.count - 1], timestamp: start + times[times.count - 1]))
      XCTAssertEqual(field.text, word, "pauses \(pauses)")
    }
  }

  /// Apple's keyboard (iOS 27.2, in Messages) keeps a space pending after a swiped word: a letter,
  /// digit, opening mark or symbol goes in after it, closing punctuation goes against the word, and
  /// delete takes the letters, then the space.
  func testATapAfterASwipeStartsTheNextWordAsOnApplesKeyboard() throws {
    let (field, plane) = try swipeKeyboard()
    swipe("hello", on: plane)
    for letter in "world" { tap(.character(String(letter)), on: plane) }
    XCTAssertEqual(field.text, "hello world")
    for _ in 0..<5 { tap(.delete, on: plane) }
    XCTAssertEqual(field.text, "hello ", "delete takes the letters, then the space")
    tap(.delete, on: plane)
    XCTAssertEqual(field.text, "hello")

    for (mark, typed) in [
      (",", "hello,"), (".", "hello."), ("?", "hello?"), ("'", "hello'"), ("-", "hello-"),
      ("(", "hello ("), ("2", "hello 2"), ("@", "hello @"), ("\"", "hello \""),
    ] {
      let (field, plane) = try swipeKeyboard()
      swipe("hello", on: plane)
      tap(.layerSwitch(.numbers), on: plane)
      tap(.character(mark), on: plane)
      XCTAssertEqual(field.text, typed, mark)
    }

    let (comma, keys) = try swipeKeyboard()
    swipe("hello", on: keys)
    tap(.layerSwitch(.numbers), on: keys)
    tap(.character(","), on: keys)
    tap(.layerSwitch(.letters), on: keys)
    tap(.character("w"), on: keys)
    XCTAssertEqual(comma.text, "hello,w", "the mark took the pending space")
    swipe("world", on: keys)
    XCTAssertEqual(comma.text, "hello,w world")

    let (shifted, shiftKeys) = try swipeKeyboard("Hi")
    shifted.autocapitalizationType = .sentences
    shiftKeys.engine.refreshAutoCapitalization()
    swipe("there", on: shiftKeys)
    tap(.character("y"), on: shiftKeys)
    XCTAssertEqual(shifted.text, "Hi there y", "no capital mid-sentence")
    swipe("you", on: shiftKeys)
    tap(.shift, on: shiftKeys)
    tap(.character("w"), on: shiftKeys)
    XCTAssertEqual(shifted.text, "Hi there y you W", "shift you set stays on")
  }

  func testASwipedWordFollowsSpacingAndPunctuationAsApplesDoes() {
    for (before, after) in [
      ("Hi.", "Hi. "), ("(", "("), ("¿", "¿"), ("say \"", "say \""), ("3", "3 "), ("x\n", "x\n"),
      ("Look \u{FFFC}", "Look \u{FFFC}"),
    ] {
      XCTAssertEqual(SwipeTyping.needsSpace(before: before), after != before, before)
    }
    XCTAssertFalse(SwipeTyping.needsSpace(before: ""))
    XCTAssertFalse(SwipeTyping.needsSpace(before: nil))
    XCTAssertTrue(SwipeTyping.needsSpace(before: "\"hi\""), "a closing quote")
  }

  func testShiftGivesASwipedWordItsCapital() throws {
    let (field, plane) = try swipeKeyboard()
    tap(.shift, on: plane)
    swipe("hello", on: plane)
    XCTAssertEqual(field.text, "Hello")
    swipe("world", on: plane)
    XCTAssertEqual(field.text, "Hello world", "one-shot shift turned off")

    let (sentence, keys) = try swipeKeyboard("Great.")
    sentence.autocapitalizationType = .sentences
    keys.engine.refreshAutoCapitalization()
    swipe("thanks", on: keys)
    XCTAssertEqual(sentence.text, "Great. Thanks", "the space the swipe adds starts a sentence")

    let (locked, capsKeys) = try swipeKeyboard()
    tap(.shift, on: capsKeys)
    tap(.shift, on: capsKeys)
    swipe("people", on: capsKeys)
    XCTAssertEqual(locked.text, "PEOPLE", "caps lock")
  }

  /// A swipe that began low on row 2 and slid down onto the space bar is a space, not the
  /// letters the path crossed.
  func testASwipeDownFromRowTwoOntoSpaceTypesASpace() throws {
    let (field, plane) = try swipeKeyboard()
    let n = plane.engine.layout.key(.character("n"))!
    let space = plane.engine.layout.key(.space)!
    let start = CGPoint(x: n.frame.midX, y: n.frame.midY + 5)
    let end = CGPoint(x: start.x, y: space.frame.maxY - 4)
    plane.began(id: 50, sample: sample(start))
    plane.moved(id: 50, sample: sample(end))
    XCTAssertFalse(
      plane.swipe?.isSwiping == true, "retargets directly to space without flashing a swipe trail")
    XCTAssertEqual(plane.engine.touches[50]?.key.kind, .space)
    plane.ended(id: 50, sample: sample(end))
    XCTAssertEqual(field.text, " ")
  }

  /// A quick two-key roll over adjacent letters is not a swipe: it types the letter it began
  /// on rather than a rare reading, while a common two-key word still swipes.
  func testAShortMicroRollTypesItsStartingLetter() throws {
    for (from, to) in [("j", "k"), ("r", "e")] {
      let (field, plane) = try swipeKeyboard()
      let first = plane.engine.layout.key(.character(from))!
      let second = plane.engine.layout.key(.character(to))!
      let start = CGPoint(x: first.frame.midX, y: first.frame.midY)
      let direction: CGFloat = second.frame.midX >= first.frame.midX ? 1 : -1
      let end = CGPoint(x: second.frame.midX + direction * 2, y: second.frame.midY)
      let steps = 12
      let points = (0...steps).map { index -> CGPoint in
        let t = CGFloat(index) / CGFloat(steps)
        return CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
      }
      swipe(points: points, on: plane)
      XCTAssertEqual(field.text, from, "a micro-roll is the key it landed on")
    }
  }

  /// Common two-key words still swipe: their readings are prose, not a roll's junk.
  func testCommonTwoKeyWordsStillSwipe() throws {
    for word in ["we", "as", "ok"] {
      let (field, plane) = try swipeKeyboard()
      let first = plane.engine.layout.key(.character(String(word.first!)))!
      let last = plane.engine.layout.key(.character(String(word.last!)))!
      let start = CGPoint(x: first.frame.midX, y: first.frame.midY)
      let end = CGPoint(x: last.frame.midX + 2, y: last.frame.midY)
      let steps = 12
      let points = (0...steps).map { index -> CGPoint in
        let t = CGFloat(index) / CGFloat(steps)
        return CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
      }
      swipe(points: points, on: plane)
      XCTAssertEqual(field.text, word, word)
    }
  }

  func testMidWordMicroRollRescuesCommonTwoKeyWords() throws {
    let (field, plane) = try swipeKeyboard()
    tap(.character("w"), on: plane, id: 1)
    tap(.character("h"), on: plane, id: 2)
    XCTAssertEqual(field.text, "wh")

    let a = try XCTUnwrap(plane.engine.layout.key(.character("a")))
    let s = try XCTUnwrap(plane.engine.layout.key(.character("s")))
    let start = CGPoint(x: a.frame.midX, y: a.frame.midY)
    // Roll 1.45 pitches across "a" -> "s" in 80 ms so even past the raised 1.35x mid-word
    // promotion threshold, "as" (unigram cost ~5.0) is rescued back to a tap on "a".
    let end = CGPoint(x: start.x + plane.engine.layout.swipePitch * 1.45, y: s.frame.midY)
    let steps = 8
    for i in 0...steps {
      let frac = CGFloat(i) / CGFloat(steps)
      let pt = CGPoint(x: start.x + (end.x - start.x) * frac, y: start.y + (end.y - start.y) * frac)
      let t = 10.0 + 0.08 * Double(frac)
      let s = TouchSample(point: pt, timestamp: t)
      if i == 0 {
        plane.began(id: 3, sample: s)
      } else if i < steps {
        plane.moved(id: 3, sample: s)
      } else {
        plane.ended(id: 3, sample: s)
      }
    }
    tap(.character("t"), on: plane, id: 4)
    XCTAssertEqual(field.text, "what", "mid-word thumb roll across a->s must not inject ' as'")
  }

  func testClosingQuoteAfterSwipedWordAttachesWithoutInsertingSpace() throws {
    let (field, plane) = try swipeKeyboard()
    field.smartQuotesType = .yes
    tap(.layerSwitch(.numbers), on: plane)
    tap(.character("\""), on: plane)
    tap(.layerSwitch(.letters), on: plane)
    swipe("hello", on: plane)
    tap(.layerSwitch(.numbers), on: plane)
    tap(.character("\""), on: plane)
    XCTAssertEqual(
      field.text, "\u{201C}hello\u{201D}", "closing quote attaches without space and curls closed")
  }

  func testSwipeProperNounsCapitalizeWithAutoCapAndLondon() throws {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    let (field, plane) = try swipeKeyboard("see you on")
    field.autocapitalizationType = .sentences
    plane.engine.letterOdds = model
    plane.engine.autocorrect.decoder = TypingDecoder(model: model)
    plane.engine.refreshAutoCapitalization()
    swipe("monday", on: plane)
    XCTAssertEqual(field.text, "see you on Monday")

    let checks: [(prefix: String, word: String, expected: String)] = [
      ("meeting on", "tuesday", "Tuesday"),
      ("in", "january", "January"),
      ("in", "february", "February"),
      ("in", "december", "December"),
      ("flying to", "thailand", "Thailand"),
      ("trip to", "london", "London"),
      ("trip to", "paris", "Paris"),
      ("trip to", "toronto", "Toronto"),
      ("trip to", "tokyo", "Tokyo"),
      ("my", "iphone", "iPhone"),
      ("open", "chatgpt", "ChatGPT"),
    ]
    for check in checks {
      let (f, p) = try swipeKeyboard(check.prefix)
      f.autocapitalizationType = .sentences
      p.engine.letterOdds = model
      p.engine.autocorrect.decoder = TypingDecoder(model: model)
      p.engine.refreshAutoCapitalization()
      swipe(check.word, on: p)
      XCTAssertEqual(f.text, "\(check.prefix) \(check.expected)", check.word)
    }

    // B646 check: typed "london" capitalises with both Spatial ON and OFF on space and period.
    for spatial in [true, false] {
      let (f, p) = try swipeKeyboard("such as: ")
      f.autocapitalizationType = .sentences
      p.engine.letterOdds = model
      p.engine.autocorrect.decoder = spatial ? TypingDecoder(model: model) : nil
      for ch in "london" { tap(.character(String(ch)), on: p) }
      tap(.layerSwitch(.numbers), on: p)
      tap(.character("."), on: p)
      XCTAssertEqual(f.text, "such as: London.", "spatial=\(spatial)")
    }
  }

  /// Bellhop B286: closing quotes and punctuation right after a swiped word attach without an
  /// extra space, including after an earlier inch mark (`5"`) and accent-picked curly quotes.
  func testClosingQuotesAndMarksAfterSwipedWordAttachWithoutSpace() throws {
    let (field, plane) = try swipeKeyboard("When swiping after opening a quote like this, ")
    field.smartQuotesType = .yes
    tap(.layerSwitch(.numbers), on: plane)
    tap(.character("\""), on: plane)
    tap(.layerSwitch(.letters), on: plane)
    for w in ["an", "extra", "space", "quote"] { swipe(w, on: plane) }
    tap(.layerSwitch(.numbers), on: plane)
    tap(.character("\""), on: plane)
    XCTAssertEqual(
      field.text,
      "When swiping after opening a quote like this, \u{201C}an extra space quote\u{201D}")

    // After closing the quote, another swipe adds a space, and a new quote opens with a space.
    tap(.layerSwitch(.letters), on: plane)
    swipe("next", on: plane)
    tap(.layerSwitch(.numbers), on: plane)
    tap(.character("\""), on: plane)
    XCTAssertTrue(field.text.hasSuffix("\u{201D} next \u{201C}"), "got: \(field.text)")

    // Inch mark before an opening quote must not flip quote parity.
    let (inchField, inchPlane) = try swipeKeyboard("5\" tall, \u{201C}")
    inchField.smartQuotesType = .yes
    swipe("hello", on: inchPlane)
    tap(.layerSwitch(.numbers), on: inchPlane)
    tap(.character("\""), on: inchPlane)
    XCTAssertEqual(inchField.text, "5\" tall, \u{201C}hello\u{201D}")

    // Direct attachment check for closing curly quote, guillemets, brackets, and clause marks.
    for mark: Character in [
      "\u{201D}", "\u{2019}", "»", "›", ")", "]", ".", ",", "!", "?", ";", ":",
    ] {
      XCTAssertTrue(
        TypingEngine.attachesAfterWord(mark, before: "hello"), "mark \(mark) must attach")
    }
  }

  /// Mid-word, a tiny downward thumb wobble (10 pt) off row 2 into the space-bar gap stays the
  /// letter tapped; a deliberate slide (20+ pt) onto the space bar still retargets to space.
  func testMidWordRowTwoShortSlideStaysLetterWhileDeliberateSlideTypesSpace() throws {
    let (field, plane) = try swipeKeyboard()
    tap(.character("c"), on: plane, id: 1)
    tap(.character("a"), on: plane, id: 2)
    XCTAssertTrue(plane.engine.isMidTappedWord)

    let b = try XCTUnwrap(plane.engine.layout.key(.character("b")))
    let start = CGPoint(x: b.frame.midX, y: b.frame.maxY - 3)
    let wobble = CGPoint(x: start.x, y: start.y + 10)
    XCTAssertEqual(plane.engine.layout.hitTest(wobble)?.kind, .space)
    plane.began(id: 3, sample: sample(start))
    plane.moved(id: 3, sample: sample(wobble))
    XCTAssertEqual(
      plane.engine.touches[3]?.key.kind, .character("b"), "10 pt mid-word wobble must stay 'b'")
    plane.ended(id: 3, sample: sample(wobble))
    XCTAssertEqual(field.text, "cab")

    let space = try XCTUnwrap(plane.engine.layout.key(.space))
    let deliberate = CGPoint(x: start.x, y: space.frame.minY + 10)
    plane.began(id: 4, sample: sample(start))
    plane.moved(id: 4, sample: sample(deliberate))
    XCTAssertEqual(
      plane.engine.touches[4]?.key.kind, .space, "deliberate downward slide still types space")
    plane.ended(id: 4, sample: sample(deliberate))
    XCTAssertEqual(field.text, "cab ")
  }

  /// Mid-word, a 1.5x-pitch drag does not promote into a swipe at all, and a quick 1.75x-pitch
  /// two-key rollover still rescues back to its starting letter instead of injecting a word.
  func testMidWordSwipeRolloverThresholdAndMicroRollRescue() throws {
    let (field, plane) = try swipeKeyboard()
    tap(.character("r"), on: plane, id: 1)
    tap(.character("e"), on: plane, id: 2)

    let a = try XCTUnwrap(plane.engine.layout.key(.character("a")))
    let pitch = plane.engine.layout.swipePitch
    let start = CGPoint(x: a.frame.midX, y: a.frame.midY)
    let midRoll = CGPoint(x: start.x + pitch * 1.5, y: start.y)
    plane.began(id: 3, sample: TouchSample(point: start, timestamp: 1.0))
    plane.moved(id: 3, sample: TouchSample(point: midRoll, timestamp: 1.04))
    XCTAssertFalse(
      plane.swipe?.isSwiping == true,
      "1.5x pitch mid-word must stay below 1.65x promotion threshold")
    plane.ended(id: 3, sample: TouchSample(point: midRoll, timestamp: 1.06))
    XCTAssertEqual(field.text, "rea")

    // Push just past 1.65x (1.75x) across two keys in 90 ms: micro-roll rescues back to 'i'.
    let iKey = try XCTUnwrap(plane.engine.layout.key(.character("i")))
    let oKey = try XCTUnwrap(plane.engine.layout.key(.character("o")))
    let iStart = CGPoint(x: iKey.hitFrame.minX + 2, y: iKey.frame.midY)
    let iEnd = CGPoint(x: iStart.x + pitch * 1.75, y: oKey.frame.midY)
    XCTAssertEqual(plane.engine.layout.hitTest(iEnd)?.kind, .character("o"))
    plane.began(id: 4, sample: TouchSample(point: iStart, timestamp: 2.0))
    plane.moved(
      id: 4,
      sample: TouchSample(point: CGPoint(x: iStart.x + pitch * 0.9, y: iStart.y), timestamp: 2.04))
    plane.moved(id: 4, sample: TouchSample(point: iEnd, timestamp: 2.08))
    XCTAssertTrue(plane.swipe?.isSwiping == true, "1.75x pitch crosses 1.65x promotion threshold")
    plane.ended(id: 4, sample: TouchSample(point: iEnd, timestamp: 2.09))
    XCTAssertEqual(
      field.text, "reai", "fast 2-key mid-word roll past 1.65x must rescue to starting letter")
  }

  /// Lowercase mid-sentence English swipes penalise rare strongly capitalised proper nouns
  /// (e.g. 'lakers', en.names share 95) so close common words ('lots') win instead of hijacking.
  func testLowercaseMidSentenceSwipePrefersCommonWordOverStrongProperNoun() throws {
    let (field, plane) = try swipeKeyboard("we have")
    field.autocapitalizationType = .sentences
    plane.engine.refreshAutoCapitalization()
    XCTAssertFalse(plane.engine.isUppercase)
    XCTAssertFalse(plane.engine.swipeStartsSentence)
    let swipe = try XCTUnwrap(plane.swipe)
    let close = [
      SwipeDecoder.Candidate(text: "lakers", cost: 10.0),
      SwipeDecoder.Candidate(text: "lots", cost: 11.5),
    ]
    XCTAssertEqual(swipe.ranked(close), ["lots", "lakers"])

    // When the user explicitly shifts, the proper noun keeps its unpenalised rank.
    tap(.shift, on: plane, id: 10)
    XCTAssertTrue(plane.engine.isUppercase)
    XCTAssertEqual(swipe.ranked(close), ["lakers", "lots"])
  }

  func testSwipedWordOneBackContractionAndPlainWordRepair() throws {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    func perform(_ readings: [[String]]) throws -> String {
      let (field, plane) = try swipeKeyboard()
      plane.engine.autocorrect.decoder = TypingDecoder(model: model)
      plane.engine.letterOdds = model
      field.autocapitalizationType = .sentences
      field.documentIdentifier = UUID()
      plane.engine.refreshAutoCapitalization()
      let key = try XCTUnwrap(plane.engine.layout.key(.character("w")))
      let pt = CGPoint(x: key.frame.midX, y: key.frame.midY)
      for words in readings {
        plane.engine.touchBegan(id: 95, at: pt)
        plane.engine.beginSwipe(touchID: 95)
        plane.engine.endSwipe(typing: words)
      }
      return SmartPunctuation.plain(field.text)
    }

    XCTAssertEqual(try perform([["were"], ["going"]]), "We're going")
    XCTAssertEqual(try perform([["were"], ["you"]]), "Were you")
    XCTAssertEqual(try perform([["well"], ["see"]]), "We'll see")
    XCTAssertEqual(try perform([["well"], ["done"]]), "Well done")
    XCTAssertEqual(try perform([["its"], ["been"]]), "It's been")
    XCTAssertEqual(try perform([["its"], ["color"]]), "Its color")
    XCTAssertEqual(try perform([["he"], ["let's"], ["me"]]), "He lets me")
  }

  func testSwipedWordTwoBackRepairAndMixedTapSwipeChain() throws {
    func swipeWords(_ words: [String], on plane: KeyboardKeyPlaneView) throws {
      let key = try XCTUnwrap(plane.engine.layout.key(.character("w")))
      let pt = CGPoint(x: key.frame.midX, y: key.frame.midY)
      for word in words {
        plane.engine.touchBegan(id: 96, at: pt)
        plane.engine.beginSwipe(touchID: 96)
        plane.engine.endSwipe(typing: [word])
      }
    }

    // Two-back swipe -> swipe -> swipe.
    let (field1, plane1) = try swipeKeyboard()
    field1.autocapitalizationType = .sentences
    field1.documentIdentifier = UUID()
    plane1.engine.refreshAutoCapitalization()
    try swipeWords(["were", "all"], on: plane1)
    XCTAssertEqual(field1.text, "Were all")
    try swipeWords(["set"], on: plane1)
    XCTAssertEqual(SmartPunctuation.plain(field1.text), "We're all set")

    // Swiped word followed by tapped word + space.
    let (field2, plane2) = try swipeKeyboard()
    field2.autocapitalizationType = .sentences
    field2.documentIdentifier = UUID()
    plane2.engine.refreshAutoCapitalization()
    try swipeWords(["were"], on: plane2)
    for ch in "going" { tap(.character(String(ch)), on: plane2) }
    tap(.space, on: plane2)
    XCTAssertEqual(SmartPunctuation.plain(field2.text), "We're going ")

    // Swiped word, tapped space, then swiped next word.
    let (field3, plane3) = try swipeKeyboard()
    field3.autocapitalizationType = .sentences
    field3.documentIdentifier = UUID()
    plane3.engine.refreshAutoCapitalization()
    try swipeWords(["were"], on: plane3)
    tap(.space, on: plane3)
    try swipeWords(["going"], on: plane3)
    XCTAssertEqual(SmartPunctuation.plain(field3.text), "We're going")

    // Swiped -> tapped word (no space) -> swiped settles two-back.
    let (field4, plane4) = try swipeKeyboard()
    field4.autocapitalizationType = .sentences
    field4.documentIdentifier = UUID()
    plane4.engine.refreshAutoCapitalization()
    try swipeWords(["its"], on: plane4)
    for ch in "like" { tap(.character(String(ch)), on: plane4) }
    try swipeWords(["the"], on: plane4)
    XCTAssertEqual(SmartPunctuation.plain(field4.text), "It's like the")
  }

  func testDeleteAfterSwipedRetroactiveRepairRestoresWordAndSuppressesReflip() throws {
    let (field, plane) = try swipeKeyboard()
    field.autocapitalizationType = .sentences
    field.documentIdentifier = UUID()
    plane.engine.refreshAutoCapitalization()
    let key = try XCTUnwrap(plane.engine.layout.key(.character("w")))
    let pt = CGPoint(x: key.frame.midX, y: key.frame.midY)
    for word in ["were", "going"] {
      plane.engine.touchBegan(id: 97, at: pt)
      plane.engine.beginSwipe(touchID: 97)
      plane.engine.endSwipe(typing: [word])
    }
    XCTAssertEqual(SmartPunctuation.plain(field.text), "We're going")

    // First delete undoes the retroactive repair while keeping the second swiped word.
    tap(.delete, on: plane)
    XCTAssertEqual(SmartPunctuation.plain(field.text), "Were going")
    let reapply = try XCTUnwrap(
      plane.engine.suggestions.first {
        $0.kind == .secondary && $0.replacement == "We're going"
      })
    plane.engine.acceptSuggestion(reapply)
    XCTAssertEqual(SmartPunctuation.plain(field.text), "We're going")

    // Revert pill also restores and suppresses re-flipping; next delete takes the swiped word.
    let revert = try XCTUnwrap(plane.engine.suggestions.first { $0.kind == .revert })
    plane.engine.acceptSuggestion(revert)
    XCTAssertEqual(SmartPunctuation.plain(field.text), "Were going")
    tap(.delete, on: plane)
    XCTAssertEqual(field.text, "Were")

    // Re-swiping "going" stays "Were going" because were->we're is suppressed in this session.
    plane.engine.touchBegan(id: 97, at: pt)
    plane.engine.beginSwipe(touchID: 97)
    plane.engine.endSwipe(typing: ["going"])
    XCTAssertEqual(field.text, "Were going")
  }

  func testPickedSwipeReadingIsNeverChangedRetroactively() throws {
    let (field, plane) = try swipeKeyboard()
    field.autocapitalizationType = .sentences
    field.documentIdentifier = UUID()
    plane.engine.refreshAutoCapitalization()
    let key = try XCTUnwrap(plane.engine.layout.key(.character("w")))
    let pt = CGPoint(x: key.frame.midX, y: key.frame.midY)

    plane.engine.touchBegan(id: 98, at: pt)
    plane.engine.beginSwipe(touchID: 98)
    plane.engine.endSwipe(typing: ["well", "were"])
    let pick = try XCTUnwrap(plane.engine.suggestions.first { $0.replacement == "Were" })
    plane.engine.acceptSuggestion(pick)
    XCTAssertEqual(field.text, "Were")

    plane.engine.touchBegan(id: 98, at: pt)
    plane.engine.beginSwipe(touchID: 98)
    plane.engine.endSwipe(typing: ["going"])
    XCTAssertEqual(field.text, "Were going")
    // Picking a swipe alternative after a retroactive repair rolls back the repair for the
    // replaced reading while preserving strip alternatives both before and after Delete.
    let (field2, plane2) = try swipeKeyboard()
    field2.autocapitalizationType = .sentences
    field2.documentIdentifier = UUID()
    plane2.engine.refreshAutoCapitalization()
    let pt2 = CGPoint(
      x: plane2.engine.layout.key(.character("w"))!.frame.midX,
      y: plane2.engine.layout.key(.character("w"))!.frame.midY)
    plane2.engine.touchBegan(id: 98, at: pt2)
    plane2.engine.beginSwipe(touchID: 98)
    plane2.engine.endSwipe(typing: ["were"])
    plane2.engine.touchBegan(id: 98, at: pt2)
    plane2.engine.beginSwipe(touchID: 98)
    plane2.engine.endSwipe(typing: ["so", "you"])
    XCTAssertEqual(SmartPunctuation.plain(field2.text), "We're so")
    XCTAssertTrue(
      plane2.engine.suggestions.contains { $0.kind == .revert && $0.replacement == "Were so" })
    let alt = try XCTUnwrap(
      plane2.engine.suggestions.first { $0.kind == .swiped && $0.replacement == "you" })
    plane2.engine.acceptSuggestion(alt)
    XCTAssertEqual(field2.text, "Were you")

    // Since "Were so" was only rolled back due to picking "you", swiping "going" after
    // another "were" in the same session still repairs normally (was not suppressed).
    while !field2.text.isEmpty { field2.deleteBackward() }
    plane2.engine.textDidChange()
    plane2.engine.touchBegan(id: 98, at: pt2)
    plane2.engine.beginSwipe(touchID: 98)
    plane2.engine.endSwipe(typing: ["were"])
    plane2.engine.touchBegan(id: 98, at: pt2)
    plane2.engine.beginSwipe(touchID: 98)
    plane2.engine.endSwipe(typing: ["going"])
    XCTAssertEqual(SmartPunctuation.plain(field2.text), "We're going")
  }

  func testAutocorrectOffAndDisabledTargetStopSwipedRetroactiveRepair() throws {
    let keyLayoutWidth: (KeyboardKeyPlaneView, String) throws -> CGPoint = { plane, ch in
      let key = try XCTUnwrap(plane.engine.layout.key(.character(ch)))
      return CGPoint(x: key.frame.midX, y: key.frame.midY)
    }

    let (field1, plane1) = try swipeKeyboard()
    field1.autocapitalizationType = .sentences
    field1.documentIdentifier = UUID()
    plane1.engine.refreshAutoCapitalization()
    plane1.engine.options = TypingOptions(autocorrects: false)
    let pt1 = try keyLayoutWidth(plane1, "w")
    for word in ["were", "going"] {
      plane1.engine.touchBegan(id: 99, at: pt1)
      plane1.engine.beginSwipe(touchID: 99)
      plane1.engine.endSwipe(typing: [word])
    }
    XCTAssertEqual(field1.text, "Were going")

    let (field2, plane2) = try swipeKeyboard()
    field2.autocapitalizationType = .sentences
    field2.autocorrectionType = .no
    field2.documentIdentifier = UUID()
    plane2.engine.refreshAutoCapitalization()
    let pt2 = try keyLayoutWidth(plane2, "w")
    for word in ["were", "going"] {
      plane2.engine.touchBegan(id: 99, at: pt2)
      plane2.engine.beginSwipe(touchID: 99)
      plane2.engine.endSwipe(typing: [word])
    }
    XCTAssertEqual(field2.text, "Were going")
  }

  func testPreExistingWordInFieldBeforeSwipeIsNeverChanged() throws {
    let (field, plane) = try swipeKeyboard("Were")
    field.documentIdentifier = UUID()
    let key = try XCTUnwrap(plane.engine.layout.key(.character("g")))
    let pt = CGPoint(x: key.frame.midX, y: key.frame.midY)
    plane.engine.touchBegan(id: 100, at: pt)
    plane.engine.beginSwipe(touchID: 100)
    plane.engine.endSwipe(typing: ["going"])
    XCTAssertEqual(field.text, "Were going")
  }
}

/// A host whose proxy keeps reporting `stale` until it is cleared, as one that has not caught
/// up to the keys' last insert yet.
@MainActor
private final class StaleField: FixtureTextTarget {
  var stale: String?

  override var documentContextBeforeInput: String? {
    stale ?? super.documentContextBeforeInput
  }
}
