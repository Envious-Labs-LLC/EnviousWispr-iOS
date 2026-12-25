import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

extension TypingEngineTests {
  func testSpacebarTrackpadMovesCaretWithoutInsertingSpace() {
    type("helo")
    let spaceStart = point(.space)
    engine.touchBegan(id: 1, at: spaceStart)
    // Held still, then dragged left by 16 pt (-2 chars: before "lo"). A slide before the
    // hold is a space tap, never the trackpad (testSlidingSpaceNeverStartsTheTrackpad).
    engine.holdSpace(forTouch: 1)
    XCTAssertTrue(engine.isTrackpadActive)
    engine.touchMoved(id: 1, to: CGPoint(x: spaceStart.x - 16, y: spaceStart.y))
    engine.touchEnded(id: 1, at: CGPoint(x: spaceStart.x - 16, y: spaceStart.y))
    XCTAssertFalse(engine.isTrackpadActive)
    XCTAssertEqual(target.cursorIndex, 2)
    tap(.character("l"))
    XCTAssertEqual(target.text, "hello")
  }

  /// Apple's space bar trackpad (iOS 27.2) drags a point through the text at the text's own scale:
  /// a line per line height (the first after half of one, from the middle of the cursor's line),
  /// keeping its x across a short line, and stopping at a line's start, where coming back moves the
  /// cursor at once, and past its end, where coming back takes the travel again. Laid out here with
  /// every character 10 pt wide and 20 pt lines.
  func testTheTrackpadMovesThroughLinesAtTheTextsOwnScale() {
    var state = TrackpadCursor.State(
      before: "one two three\nfour five\nsix seven", after: " eight nine", wrapWidth: 300,
      lineHeight: 20, width: { _ in 10 })
    XCTAssertEqual(
      state.move(by: CGVector(dx: 0, dy: -9), at: 0), 0, "not yet: half a line from the middle")
    XCTAssertEqual(
      state.move(by: CGVector(dx: 0, dy: -2), at: 0), 23 - 33,
      "up a line, at its end: \"four five\" is shorter")
    XCTAssertEqual(
      state.move(by: CGVector(dx: -45, dy: 0), at: 0), -5,
      "along by the text's width: 4.5 characters, the nearer 5")
    XCTAssertEqual(
      state.move(by: CGVector(dx: -100, dy: 0), at: 0), -4, "and stops at the line's start")
    XCTAssertEqual(
      state.move(by: CGVector(dx: 10, dy: 0), at: 0), 1, "coming back moves it at once")
    XCTAssertEqual(state.move(by: CGVector(dx: 0, dy: -20), at: 0), 1 - 15, "up a line, at its x")
    XCTAssertEqual(
      state.move(by: CGVector(dx: 0, dy: 40), at: 0), 25 - 1, "down two lines, at its x")
    XCTAssertEqual(
      state.move(by: CGVector(dx: 200, dy: -20), at: 0), 23 - 25,
      "up to \"four five\", stopped at its end")
    XCTAssertEqual(
      state.move(by: CGVector(dx: -100, dy: 0), at: 0), 0, "coming back takes that travel again")
    XCTAssertEqual(state.move(by: CGVector(dx: -30, dy: 0), at: 0), -1)
  }

  /// Past the first or last line the host may have more: a host shares only the cursor's
  /// sentence or line, so the cursor steps just past what it showed, in one move the host makes
  /// only if there's text there. Shown it, the cursor goes on to the line there at its x; no
  /// answer means the host never moved, and that line was the text's first.
  func testTheTrackpadStepsPastTheTextItKnowsForTheHostToShowMore() {
    var state = TrackpadCursor.State(
      before: "Lin", after: "e two is longer", wrapWidth: 300, lineHeight: 20, width: { _ in 10 })
    XCTAssertEqual(
      state.move(by: CGVector(dx: 0, dy: -25), at: 0), -4,
      "just past the start: the end of the line before")
    XCTAssertEqual(state.move(by: CGVector(dx: 0, dy: -2), at: 0.01), 0, "waiting for the host")
    XCTAssertTrue(state.catchUp(before: "Line one", after: "", width: { _ in 10 }))
    XCTAssertEqual(state.settle(at: 0.02), 3 - 8, "the line shown, at the x it was at")

    var first = TrackpadCursor.State(
      before: "Lin", after: "e one", wrapWidth: 300, lineHeight: 20, width: { _ in 10 })
    XCTAssertEqual(first.move(by: CGVector(dx: 0, dy: -25), at: 0), -4)
    XCTAssertEqual(
      first.settle(at: 0.5), 0, "unanswered: the host never moved, so neither did the cursor")
    XCTAssertEqual(first.move(by: CGVector(dx: 0, dy: -40), at: 0.6), 0, "the first line keeps it")
    XCTAssertEqual(
      first.move(by: CGVector(dx: 10, dy: 0), at: 0.7), 1, "and coming back moves it at once")
  }

  /// At a long note's first line the host ignores the step past the text's start, and its context
  /// stays as it was. Taken as the text above, it would be added again before the known text, over
  /// and over, and lifting would throw the cursor thousands of characters.
  func testTheTrackpadTakesAnUnchangedContextAsTheTextsStart() {
    let width: (Character) -> CGFloat = { _ in 10 }
    var state = TrackpadCursor.State(
      before: "Abc.", after: " ", wrapWidth: 300, lineHeight: 20, width: width)
    XCTAssertEqual(
      state.move(by: CGVector(dx: 0, dy: -25), at: 0), -5, "just past the known text's start")
    XCTAssertFalse(
      state.catchUp(before: "Abc.", after: " ", width: width),
      "the same context: the host ignored the step")
    XCTAssertEqual(String(state.layout.text), "Abc. ", "and nothing was added")
    XCTAssertEqual(state.settle(at: 0.5), 0, "unanswered: the text's start")
    XCTAssertEqual(state.move(by: CGVector(dx: 0, dy: -40), at: 0.6), 0, "the first line keeps it")
    XCTAssertEqual(
      state.move(by: CGVector(dx: -10, dy: 0), at: 0.7), -1, "and moving along moves it at once")
  }

  /// Apple's took 80 pt of finger 1.05 times as far slowly, 1.4 times at 400 pt/s, twice at
  /// 1,000 and 2.6 times at 2,000 (iOS 27.2), from the finger's speed in whatever direction.
  func testTheTrackpadGoesFurtherTheFasterTheFinger() {
    XCTAssertEqual(TrackpadCursor.gain(speed: 0), 1)
    XCTAssertEqual(TrackpadCursor.gain(speed: 400), 1.375, accuracy: 0.01)
    XCTAssertEqual(TrackpadCursor.gain(speed: 1000), 2, accuracy: 0.01)
    XCTAssertEqual(TrackpadCursor.gain(speed: 2000), 2.59, accuracy: 0.01)
    XCTAssertEqual(TrackpadCursor.gain(speed: 100_000), TrackpadCursor.maxGain)
    // Moves 7.7 pt apart at a steady 120 Hz, their times arriving 1 to 11 ms apart.
    let times: [TimeInterval] = [0, 0.0001, 0.0089, 0.0149, 0.0254, 0.0322, 0.0381, 0.0488, 0.0554]
    let path = times.enumerated().map {
      TrackpadCursor.Sample(time: $1, point: CGPoint(x: CGFloat($0) * 7.7, y: 0))
    }
    XCTAssertEqual(TrackpadCursor.speed(along: path), 924, accuracy: 120)
    XCTAssertTrue(
      TrackpadCursor.isVertical([
        .init(time: 0, point: .zero), .init(time: 0.01, point: CGPoint(x: 3, y: -5)),
      ]))
  }

  /// The proxy moves the cursor in UTF-16 units: a 👍🏽 is four of them, so moving by
  /// characters stalled three steps inside one. Each character's own width counts too.
  func testTheTrackpadMovesOverAnEmojiInOneStep() {
    var state = TrackpadCursor.State(
      before: "ab👍🏽cd", after: "", wrapWidth: 300, lineHeight: 20, width: { $0 == "👍🏽" ? 20 : 10 })
    XCTAssertEqual(state.move(by: CGVector(dx: -25, dy: 0), at: 0), -2, "back over d and c")
    XCTAssertEqual(state.move(by: CGVector(dx: -10, dy: 0), at: 0), -4, "and the emoji at once")
  }

  /// A line the field wraps: along goes on into the next row (the rows are estimates, and a
  /// single-line field never wraps), and up and down go by rows.
  func testTheTrackpadFollowsRowsTheFieldWraps() {
    let long = String(repeating: "word ", count: 12)
    var state = TrackpadCursor.State(
      before: long, after: "", wrapWidth: 100, lineHeight: 20, width: { _ in 10 })
    XCTAssertEqual(
      state.layout.rows.count, 6, "two words a row, the space after each hanging past the edge")
    XCTAssertEqual(state.move(by: CGVector(dx: 0, dy: -20), at: 0), -10, "up a row")
    XCTAssertEqual(state.move(by: CGVector(dx: -10, dy: 0), at: 0), -1, "along it")
    XCTAssertEqual(
      state.move(by: CGVector(dx: -100, dy: 0), at: 0), -10, "and on into the row before")
  }

  /// Apple's second finger starts a selection while the space bar is the trackpad, which a keyboard
  /// extension can't make, so here it types nothing. Nor does the trackpad tick: Apple's keyboard
  /// asks for no feedback after the space bar's own (iOS 27.2).
  func testASecondFingerOnTheTrackpadTypesNothingAndItNeverTicks() {
    type("hello world")
    var ticks = 0
    engine.onSelectionStep = { ticks += 1 }
    let space = point(.space)
    engine.touchBegan(id: 1, at: space)
    engine.holdSpace(forTouch: 1)
    engine.touchMoved(id: 1, to: CGPoint(x: space.x - 30, y: space.y))
    down(2, .character("k"))
    up(2, .character("k"))
    engine.touchMoved(id: 1, to: CGPoint(x: space.x - 60, y: space.y))
    engine.touchEnded(id: 1, at: CGPoint(x: space.x - 60, y: space.y))
    XCTAssertEqual(target.text, "hello world")
    XCTAssertLessThan(target.cursorIndex, 11)
    XCTAssertEqual(ticks, 0)
  }

}
