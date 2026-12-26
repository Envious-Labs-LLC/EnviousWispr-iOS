import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

/// On an iPhone with a home button, Control Center is a swipe up from the bottom edge of the
/// screen, where the bottom row is. iOS hands the keyboard the whole swipe and then a normal lift,
/// never a cancel (seen on an iPhone SE in the Simulator), so the key has to tell it from a tap.
@MainActor
final class BottomEdgeSwipeTests: XCTestCase {
  private let target = FixtureTextTarget(text: "hello")
  private var keyboard: TypingKeyboardView!

  override func setUp() async throws {
    keyboard = TypingKeyboardView.upright(target)
    keyboard.feedback.playClick = {}
    lay(width: 375)
  }

  private func lay(width: CGFloat) {
    keyboard.frame = CGRect(x: 0, y: 0, width: width, height: keyboard.preferredHeight)
    keyboard.engine.showsEmoji = true
    keyboard.layoutIfNeeded()
  }

  private func key(_ kind: KeyKind) throws -> KeyboardKey {
    try XCTUnwrap(keyboard.engine.layout.key(kind), "\(kind)")
  }

  /// One finger on `kind`: down at the very bottom edge, straight up by `up`, one sample a frame,
  /// and lifted there.
  private func finger(on kind: KeyKind, up: CGFloat = 0) throws {
    var point = CGPoint(x: try key(kind).frame.midX, y: keyboard.plane.bounds.maxY - 1)
    let top = point.y - up
    var time: TimeInterval = 10
    keyboard.plane.began(id: 1, sample: TouchSample(point: point, timestamp: time))
    while point.y > top {
      point.y = max(point.y - 9, top)
      time += 1.0 / 60
      keyboard.plane.moved(id: 1, sample: TouchSample(point: point, timestamp: time))
    }
    keyboard.plane.ended(id: 1, sample: TouchSample(point: point, timestamp: time + 0.02))
  }

  func testAQuickTapLowOnTheSpaceBarTypesASpace() throws {
    try finger(on: .space)
    XCTAssertEqual(target.text, "hello ")
  }

  /// A careless flick opens nothing, so its key still counts.
  func testAShortFlickFromTheBottomEdgeStillCounts() throws {
    try finger(on: .space, up: 60)
    XCTAssertEqual(target.text, "hello ")
    try finger(on: .returnKey, up: 60)
    XCTAssertEqual(target.text, "hello \n")
    try finger(on: .emoji, up: 60)
    XCTAssertNotNil(keyboard.emojiPanel)
  }

  func testASwipeUpFromTheBottomEdgeTypesAndOpensNothing() throws {
    for up in [CGFloat(140), 300] {
      try finger(on: .space, up: up)
      try finger(on: .returnKey, up: up)
      try finger(on: .emoji, up: up)
    }
    XCTAssertEqual(target.text, "hello")
    XCTAssertNil(keyboard.emojiPanel)
  }

  /// The row's punctuation and the number pad's 0 act on the lift too, and a finger that slid over
  /// other keys on its way up types none of those either.
  func testTheBottomRowsCharactersTypeNothingOnTheWayToControlCenter() throws {
    for (field, character) in [(UIKeyboardType.URL, "."), (.emailAddress, "@"), (.numberPad, "0")] {
      target.keyboardType = field
      keyboard.engine.configureForField()
      lay(width: 375)
      let before = target.text
      for up in [CGFloat(140), 300] { try finger(on: .character(character), up: up) }
      XCTAssertEqual(target.text, before, character)
      try finger(on: .character(character))
      XCTAssertEqual(target.text, before + character)
    }
  }

  /// Turned, the keys are lower, and so is the limit: 60 points are then nearly two rows.
  func testOnItsSideTheLimitFollowsTheLowerKeys() throws {
    keyboard.traitOverrides.verticalSizeClass = .compact
    keyboard.updateTraitsIfNeeded()
    lay(width: 667)
    let limit = 2 * (try key(.space).frame.height)
    XCTAssertLessThan(limit, 70)
    try finger(on: .space, up: limit - 6)
    XCTAssertEqual(target.text, "hello ")
    try finger(on: .returnKey, up: limit + 1)
    XCTAssertEqual(target.text, "hello ")
  }
}
