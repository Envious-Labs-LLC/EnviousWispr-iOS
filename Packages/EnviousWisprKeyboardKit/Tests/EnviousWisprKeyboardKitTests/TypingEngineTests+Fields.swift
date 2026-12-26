import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

extension TypingEngineTests {
  func testEnablesReturnKeyAutomaticallyBlocksEmptyField() {
    target.enablesReturnKeyAutomatically = true
    tap(.returnKey)
    XCTAssertEqual(target.text, "")
    type("ok")
    tap(.returnKey)
    XCTAssertEqual(target.text, "ok\n")
  }

  /// iOS 26 blurs scroll views' edges inside a keyboard; on the emoji panel's 44 pt rows
  /// that blurred every emoji. Every scroll view in the panel and the search hides all four edge
  /// effects.
  func testEmojiPanelScrollViewsHideTheirEdgeEffects() throws {
    let view = TypingKeyboardView.upright(target)
    view.frame = CGRect(x: 0, y: 0, width: 402, height: 306)
    view.layoutIfNeeded()
    view.openEmoji(search: "piz")

    func scrollViews(in root: UIView) -> [UIScrollView] {
      root.subviews.flatMap { child -> [UIScrollView] in
        if let scrollView = child as? UIScrollView { return [scrollView] }
        return scrollViews(in: child)
      }
    }
    let found = scrollViews(in: view)
    XCTAssertEqual(found.count, 3, "the grid, the suggestion row and the search results")
    for scrollView in found {
      for edge in [
        scrollView.topEdgeEffect, scrollView.bottomEdgeEffect, scrollView.leftEdgeEffect,
        scrollView.rightEdgeEffect,
      ] {
        XCTAssertTrue(edge.isHidden, "\(Swift.type(of: scrollView)) at \(scrollView.frame)")
      }
    }
  }

  /// Frequently used is a full block, as the system keyboard's: eight columns of the
  /// grid's rows, your emoji first.
  func testFrequentlyUsedFillsEightColumns() throws {
    let view = TypingKeyboardView.upright(target)
    for _ in 0..<3 { view.emojiUsage.record("🦦") }
    view.emojiUsage.record("🍕")
    view.frame = CGRect(x: 0, y: 0, width: 402, height: 306)
    view.layoutIfNeeded()
    view.openEmoji()
    let panel = try XCTUnwrap(view.emojiPanel)
    let frequent = try XCTUnwrap(panel.sections.first?.entries)
    XCTAssertEqual(panel.frequentCapacity, panel.gridRows * 8)
    XCTAssertEqual(frequent.count, panel.frequentCapacity)
    XCTAssertEqual(Set(frequent).count, frequent.count, "no emoji twice")
    XCTAssertEqual(frequent.prefix(2).map { panel.library.entries[$0].emoji }, ["🦦", "🍕"])
    view.closeEmojiPanel()
  }

  /// The likelier next letter claims a few points of its neighbour's target, as Apple's
  /// keyboard does: on the e/d border, "th" types e and "an" types d. Past the reach, in a field
  /// without autocorrection, or on a page without letters, every target stays where it is drawn.
  func testTheLikelyNextLetterClaimsAFewPointsOfItsNeighbour() throws {
    engine.letterOdds = try XCTUnwrap(TypingDecoderModel.bundled)
    let e = engine.layout.key(.character("e"))!
    let d = engine.layout.key(.character("d"))!
    let border = e.hitFrame.maxY
    XCTAssertEqual(border, d.hitFrame.minY)
    let x = max(e.frame.minX, d.frame.minX) + 4
    let inD = CGPoint(x: x, y: border + 2)
    let inE = CGPoint(x: x, y: border - 2)
    let pastReach = CGPoint(x: x, y: border + engine.letterReach + 1)

    type("th")
    XCTAssertEqual(engine.key(at: inD)?.kind, .character("e"), "the")
    XCTAssertEqual(engine.key(at: pastReach)?.kind, .character("d"))
    // A finger that rolls a point or two keeps the letter it claimed.
    engine.touchBegan(id: 1, at: inD)
    engine.touchMoved(id: 1, to: CGPoint(x: x, y: border + 3))
    engine.touchEnded(id: 1, at: CGPoint(x: x, y: border + 3))
    XCTAssertEqual(target.text, "the")

    type(" an")
    XCTAssertEqual(engine.key(at: inE)?.kind, .character("d"), "and")
    XCTAssertEqual(engine.key(at: inD)?.kind, .character("d"))

    target.autocorrectionType = .no
    XCTAssertEqual(engine.key(at: inE)?.kind, .character("e"), "a field without autocorrect")
  }

  /// A point on the top edge of delete or shift, below `letter`.
  private func edge(of kind: KeyKind, under letter: String) -> CGPoint {
    let key = engine.layout.key(kind)!.hitFrame
    let above = engine.layout.key(.character(letter))!.frame
    let x = (max(key.minX, above.minX) + min(key.maxX, above.maxX)) / 2
    let point = CGPoint(x: x, y: key.minY + 1.5)
    XCTAssertEqual(engine.layout.hitTest(point)?.kind, kind)
    return point
  }

  private func typeFast(_ text: String) {
    for ch in text {
      tap(ch == " " ? .space : .character(String(ch)))
      now += 0.15
    }
  }

  /// An L tapped low lands on delete, an A on shift. In the middle of a word typed fast the likely
  /// letter still goes in; after a pause, a delete or an unlikely letter, the key does its own job.
  func testDeleteAndShiftGiveTheirEdgeToALikelyLetterOnlyWhileTypingFast() throws {
    engine.letterOdds = try XCTUnwrap(TypingDecoderModel.bundled)
    let delete = edge(of: .delete, under: "l")
    let shift = edge(of: .shift, under: "a")

    typeFast("usua")
    XCTAssertEqual(engine.key(at: delete)?.kind, .character("l"), "usually")
    XCTAssertEqual(engine.key(at: CGPoint(x: delete.x, y: delete.y + 6))?.kind, .delete)
    engine.touchBegan(id: 1, at: delete)
    engine.touchEnded(id: 1, at: delete)
    XCTAssertEqual(target.text, "usual")
    now += 1
    XCTAssertEqual(engine.key(at: delete)?.kind, .delete, "after a pause")
    tap(.delete)
    XCTAssertEqual(target.text, "usua")
    XCTAssertEqual(engine.key(at: delete)?.kind, .delete, "right after a delete")

    typeFast(" frid")
    XCTAssertEqual(engine.key(at: shift)?.kind, .character("a"), "friday")
    typeFast(" ")
    XCTAssertEqual(engine.key(at: shift)?.kind, .shift, "between words")
    typeFast("th")
    XCTAssertEqual(engine.key(at: delete)?.kind, .delete, "no word goes on with that l")
    typeFast(" frid")
    tap(.shift)
    now += 0.1
    engine.touchBegan(id: 1, at: shift)
    engine.touchEnded(id: 1, at: shift)
    XCTAssertEqual(engine.shift.state, .locked, "a quick double tap is still caps lock")
    tap(.shift)
    target.autocorrectionType = .no
    typeFast(" usua")
    XCTAssertEqual(engine.key(at: delete)?.kind, .delete, "a field without autocorrect")
  }

  /// A press the odds gave to an L is delete's again once it is held or slides left, and then
  /// deletes as any press there does. Rolling a few points keeps the L.
  func testAPressOnDeletesEdgeThatIsHeldOrSlidLeftStillDeletes() throws {
    engine.letterOdds = try XCTUnwrap(TypingDecoderModel.bundled)
    let plane = KeyboardKeyPlaneView(engine: engine)
    let down = edge(of: .delete, under: "l")
    func at(_ dx: CGFloat) -> TouchSample { sample(CGPoint(x: down.x + dx, y: down.y)) }
    let step = engine.layout.letterWidth

    typeFast("one usua")
    plane.began(id: 1, sample: at(0))
    XCTAssertEqual(target.text, "one usua")
    plane.moved(id: 1, sample: at(-4))
    plane.ended(id: 1, sample: at(-4))
    XCTAssertEqual(target.text, "one usual", "a rolling thumb")

    now += 1
    tap(.delete)
    tap(.delete)
    typeFast("a")
    plane.began(id: 2, sample: at(0))
    XCTAssertTrue(engine.isLentByDelete(2))
    plane.returnToDelete(2)
    XCTAssertEqual(target.text, "one usu", "held")
    plane.moved(id: 2, sample: at(-step * 1.2))
    XCTAssertEqual(target.text, "one ", "then slid left over a word")
    plane.ended(id: 2, sample: at(-step * 1.2))
    XCTAssertEqual(target.text, "one ")

    typeFast("usua")
    plane.began(id: 3, sample: at(0))
    plane.moved(id: 3, sample: at(-step * 1.2))
    XCTAssertEqual(target.text, "one ", "slid at once")
    plane.ended(id: 3, sample: at(-step * 1.2))
    XCTAssertEqual(target.text, "one ")
    XCTAssertNil(plane.deleteSwipe)
  }

  /// A sentence as really tapped on a 402 pt iPhone, from "but": each letter near the key they hit,
  /// drawn from where taps meant for the key they wanted land. They typed "but i miss here we mire
  /// than on the buokt in aoplw kwybaird whichnalso sixks". Spatial autocorrect with the
  /// next-letter odds reads every slip but "we" (way), a real word two edits away.
  func testARealSentenceOfSlipsComesOutRightWithSpatialAutocorrect() throws {
    engine.width = 402
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    engine.letterOdds = model
    engine.autocorrect.decoder = TypingDecoder(model: model)
    let taps: [(CGFloat, CGFloat)] = [
      (237.1, 172.9), (267.7, 58.8), (185.2, 75.3), (172.8, 222.0), (301.5, 68.6), (256.1, 230.7),
      (328.1, 175.7), (306.7, 53.4), (84.3, 128.5), (82.1, 119.9), (227.3, 237.6), (243.6, 117.7),
      (97.4, 56.5), (148.7, 51.1), (103.2, 63.1), (150.6, 231.6), (68.5, 77.5), (103.2, 70.6),
      (179.1, 236.2), (323.2, 171.2), (315.6, 60.9), (143.2, 63.5), (94.7, 58.1), (129.1, 227.6),
      (181.7, 61.9), (240.9, 121.0), (41.6, 123.1), (284.4, 173.9), (199.4, 219.6), (334.4, 67.5),
      (271.3, 180.1), (214.8, 237.9), (175.0, 68.1), (251.5, 121.3), (109.3, 68.8), (107.9, 227.9),
      (250.2, 174.8), (254.9, 57.3), (322.1, 67.6), (331.9, 127.7), (175.5, 66.3), (180.5, 240.5),
      (301.3, 62.8), (274.2, 177.8), (191.9, 228.6), (39.5, 120.4), (358.9, 66.9), (372.9, 52.3),
      (360.7, 123.2), (77.0, 59.8), (156.0, 242.4), (319.3, 115.8), (82.3, 60.3), (219.7, 62.6),
      (241.8, 169.2), (45.0, 114.3), (318.2, 73.8), (142.4, 70.3), (122.1, 119.5), (169.6, 233.9),
      (65.8, 58.9), (247.5, 122.4), (294.0, 70.1), (165.6, 185.1), (231.3, 123.3), (297.4, 205.9),
      (44.8, 121.6), (364.4, 124.5), (77.0, 123.4), (332.3, 73.2), (158.3, 236.4), (82.4, 125.4),
      (282.4, 79.9), (137.6, 175.1), (309.7, 126.6), (72.5, 126.2), (108.8, 239.2),
    ]
    // The taps were placed on rows of another pitch (45 pt keys on a 56 pt pitch from 35 pt
    // down); put each at the same spot on today's row.
    func onTodaysRow(_ y: CGFloat) -> CGFloat {
      let row = min(3, max(0, Int(((y - 35 + 5.5) / 56).rounded(.down))))
      let key = engine.layout.keys.first { $0.row == row }!.frame
      return key.minY + (y - (35 + CGFloat(row) * 56)) / 45 * key.height
    }
    for (i, (x, y)) in taps.enumerated() {
      let point = CGPoint(x: x, y: onTodaysRow(y))
      engine.touchBegan(id: i, at: point)
      engine.touchEnded(id: i, at: point)
      now += 0.2
    }
    XCTAssertEqual(
      target.text, "but I miss here we more than on the built in apple keyboard which also sucks ")
  }

  /// The Duo unfolded upright splits the keys (`SplitGeometry`): either G types g, both space
  /// bars type a space, the middle between the halves types nothing, and accents and the
  /// delete-word slide work on the right half.
  func testTypesOnTheSplitLayout() throws {
    engine.posture = .unfoldedWide
    engine.windowInset = 75
    engine.width = 801
    let layout = engine.layout
    let split = try XCTUnwrap(layout.split)
    func at(_ label: String, right: Bool) -> CGPoint {
      let key = layout.keys.first { $0.label == label && ($0.frame.midX > split.middle) == right }!
      return CGPoint(x: key.frame.midX, y: key.frame.midY)
    }
    func tapAt(_ point: CGPoint) {
      engine.touchBegan(id: 1, at: point)
      engine.touchEnded(id: 1, at: point)
      now += 0.5
    }
    for (label, right) in [
      ("g", false), ("o", true), ("t", false), ("space", false), ("g", true), ("o", true),
    ] {
      tapAt(at(label, right: right))
    }
    tapAt(CGPoint(x: split.middle, y: at("q", right: false).y))
    tapAt(at("space", right: true))
    XCTAssertEqual(target.text, "got go ")

    engine.touchBegan(id: 2, at: at("u", right: true))
    XCTAssertTrue(engine.openAccentMenuIfEligible(forTouch: 2))
    let menu = try XCTUnwrap(engine.activeAccentMenu)
    let cell = menu.cellFrames[1]
    engine.touchMoved(id: 2, to: CGPoint(x: cell.midX, y: cell.midY))
    engine.touchEnded(id: 2, at: CGPoint(x: cell.midX, y: cell.midY))
    XCTAssertEqual(target.text, "got go " + menu.options[1])

    let plane = KeyboardKeyPlaneView(engine: engine)
    let delete = at("delete", right: true)
    plane.began(id: 3, sample: TouchSample(point: delete, timestamp: 0))
    XCTAssertEqual(target.text, "got go ")
    let slid = CGPoint(x: delete.x - layout.letterWidth * 1.2, y: delete.y)
    plane.moved(id: 3, sample: TouchSample(point: slid, timestamp: 0))
    plane.ended(id: 3, sample: TouchSample(point: slid, timestamp: 0))
    XCTAssertEqual(target.text, "got ")
  }

  func testEmailFieldShowsAtAndDot() {
    target.keyboardType = .emailAddress
    engine.configureForField()
    tap(.character("@"))
    tap(.character("."))
    XCTAssertEqual(target.text, "@.")
  }

  /// Safari's address bar: Apple's `.` beside the space bar types a period on the letters page.
  func testWebSearchFieldShowsApplesDot() {
    target.keyboardType = .webSearch
    engine.configureForField()
    XCTAssertEqual(engine.field, .webSearch)
    XCTAssertEqual(engine.layout.key(.character("."))?.row, 3)
    tap(.character("."))
    XCTAssertEqual(target.text, ".")
    XCTAssertEqual(engine.layout.layer, .letters)
  }

  /// Send empties the field: the next message starts on letters, as on Apple's keyboard (iOS
  /// 27.3, Messages). Deleting it all yourself, or a report about a field still empty, leaves the
  /// page you are on.
  func testTheAppEmptyingTheFieldGoesBackToItsFirstPage() {
    func send() {
      target.empty()
      engine.textDidChange()
    }
    // An empty strip, so that neither it nor the capital changes at Send: only the page tells the
    // view to draw again.
    target.autocorrectionType = .no
    engine.configureForField()
    for page in [KeyboardLayer.numbers, .symbols] {
      type("a ")
      now += 1
      engine.textDidChange()
      tap(.layerSwitch(.numbers))
      if page == .symbols { tap(.layerSwitch(.symbols)) }
      var drawn: KeyboardLayer?
      engine.onChange = { [unowned self] in drawn = engine.layout.layer }
      send()
      XCTAssertEqual(drawn, .letters, "\(page)")
      XCTAssertEqual(engine.layout.layer, .letters, "\(page)")
    }

    tap(.layerSwitch(.numbers))
    engine.textDidChange()
    XCTAssertEqual(engine.layout.layer, .numbers, "still empty")
    tap(.character("5"))
    now += 1
    engine.textDidChange()
    tap(.delete)
    engine.textDidChange()
    now += 1
    engine.textDidChange()
    XCTAssertEqual(engine.layout.layer, .numbers, "deleted by hand")

    target.keyboardType = .numbersAndPunctuation
    engine.configureForField()
    tap(.character("5"))
    now += 1
    engine.textDidChange()
    send()
    XCTAssertEqual(engine.layout.layer, .numbers, "a field that starts on numbers")
  }

  /// A number pad field gets the keyboard's own pad (Apple's keys, no pop-up, no holds), whatever
  /// the posture.
  func testNumberPadFieldsTypeOnTheirOwnPad() {
    for posture in [KeyboardPosture.phone, .cover, .unfoldedWide] {
      engine.posture = posture
      while !target.text.isEmpty { target.deleteBackward() }
      target.keyboardType = .numberPad
      engine.configureForField()
      XCTAssertTrue(engine.layout.isNumberPad, "\(posture)")
      XCTAssertFalse(engine.layout.isSplit)
      XCTAssertNil(engine.layout.key(.space))
      XCTAssertNil(engine.layout.key(.shift))
      XCTAssertNotNil(engine.layout.key(.microphone), "the strip keeps the microphone key")
      let five = point(.character("5"))
      engine.touchBegan(id: 1, at: five)
      XCTAssertNil(engine.previewKey, "Apple's pad shows no pop-up")
      engine.touchEnded(id: 1, at: five)
      type("550123")
      tap(.delete)
      XCTAssertEqual(target.text, "555012", "\(posture)")
      XCTAssertEqual(engine.suggestions, [], "nothing to suggest in a number")
    }
    while !target.text.isEmpty { target.deleteBackward() }
    KeyboardNumberPad.separator = ","
    defer { KeyboardNumberPad.separator = KeyboardNumberPad.decimalSeparator() }
    target.keyboardType = .decimalPad
    engine.configureForField()
    type("3,5")
    XCTAssertEqual(target.text, "3,5")
    XCTAssertEqual(engine.layout.key(.character(","))?.row, 3)
  }

  /// Every key asks for the system click as it goes down, delete, shift, 123 and return too, once a
  /// press, with or without Full Access.
  func testEveryKeyClicksOnTouchDown() {
    let view = TypingKeyboardView.upright(FixtureTextTarget())
    view.frame = CGRect(x: 0, y: 0, width: 393, height: 262)
    view.layoutIfNeeded()
    var clicks = 0
    view.feedback.playClick = { clicks += 1 }
    let kinds: [KeyKind] = [
      .character("a"), .shift, .space, .delete, .returnKey, .layerSwitch(.numbers),
    ]
    for (index, kind) in kinds.enumerated() {
      let key = view.engine.layout.key(kind)!
      let sample = TouchSample(point: CGPoint(x: key.frame.midX, y: key.frame.midY), timestamp: 0)
      view.plane.began(id: index + 10, sample: sample)
      XCTAssertEqual(clicks, index + 1, "\(kind) clicks going down")
      view.plane.ended(id: index + 10, sample: sample)
      XCTAssertEqual(clicks, index + 1, "\(kind) doesn't click again coming up")
    }
  }
}
