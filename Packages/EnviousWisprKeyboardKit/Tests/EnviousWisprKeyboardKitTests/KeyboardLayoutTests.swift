import CoreGraphics
import XCTest

@testable import EnviousWisprKeyboardKit

final class KeyboardLayoutTests: XCTestCase {
  private let portraitWidths: [CGFloat] = [320, 375, 393, 402, 430, 440]
  private let layers: [KeyboardLayer] = [.letters, .numbers, .symbols]
  private let fields: [KeyboardFieldKind] = [.text, .url, .email, .webSearch]
  /// Every layout here is Apple's iOS 27 keyboard, read on 27.0 and 27.2 simulators, so the version
  /// the expectations describe is pinned.
  private var runningSystemMajorVersion = 0

  override func setUp() {
    super.setUp()
    runningSystemMajorVersion = SystemVersion.major
    SystemVersion.major = 27
  }

  override func tearDown() {
    SystemVersion.major = runningSystemMajorVersion
    super.tearDown()
  }

  private func everyPortraitLayout() -> [KeyboardLayout] {
    var layouts: [KeyboardLayout] = []
    for width in portraitWidths {
      for layer in layers {
        for field in fields {
          for globe in [false, true] {
            layouts.append(
              KeyboardLayout(width: width, layer: layer, field: field, showsGlobe: globe))
          }
        }
      }
    }
    return layouts
  }

  func testPortraitHeightFollowsApplesKeyPlaneAndLandscapeIs204Points() {
    for width in portraitWidths {
      XCTAssertEqual(KeyboardLayout(width: width).totalHeight, 253, "width \(width)")
    }
    // Apple's 44 pt bar and 8 pt to row 1, then 4 rows: 42 pt on a 53 pt pitch, Apple's 43 on 54
    // less the 4 pt below the view shared out (17, 17 Pro), 42 pt on 54 pt and 4 pt under (SE), 45
    // pt on 56 pt and 7 pt under (Air, Pro Max). Each is Apple's keyboard's height above iOS's
    // globe band.
    XCTAssertEqual(KeyboardLayout.height(for: .portrait), 253)
    XCTAssertEqual(KeyboardLayout.height(for: .portrait, phoneSize: .homeButton), 260)
    XCTAssertEqual(KeyboardLayout.height(for: .portrait, phoneSize: .large), 272)
    XCTAssertEqual(KeyboardLayout.height(for: .landscape), 204)
    XCTAssertEqual(
      KeyboardPhoneSize.current(screenSize: CGSize(width: 375, height: 667)), .homeButton)
    XCTAssertEqual(KeyboardPhoneSize.current(screenSize: CGSize(width: 402, height: 874)), .regular)
    XCTAssertEqual(KeyboardPhoneSize.current(screenSize: CGSize(width: 390, height: 844)), .regular)
    XCTAssertEqual(KeyboardPhoneSize.current(screenSize: CGSize(width: 420, height: 912)), .large)
    XCTAssertEqual(KeyboardPhoneSize.current(screenSize: CGSize(width: 956, height: 440)), .large)
  }

  /// Where iOS gives the keyboard a shorter view than it asked for (Spotlight, iOS 27.3), Apple's
  /// bar gives up its 6 pt over the old 38 pt strip first, and the rows fit the rest; at full
  /// height nothing moves.
  func testRowsFitAViewShorterThanAskedFor() {
    for size in [KeyboardPhoneSize.regular, .large, .homeButton] {
      let full = KeyboardLayout(width: 375, showsEmoji: true, phoneSize: size)
      XCTAssertEqual(
        KeyboardLayout(
          width: 375, showsEmoji: true, phoneSize: size, availableHeight: full.totalHeight), full)
      XCTAssertEqual(
        KeyboardLayout(width: 375, showsEmoji: true, phoneSize: size, availableHeight: 0), full)
      // Up to 6 pt short, only the bar gives: every key keeps its size and its place on screen.
      let barOnly = KeyboardLayout(
        width: 375, showsEmoji: true, phoneSize: size, availableHeight: full.totalHeight - 6)
      XCTAssertEqual(
        barOnly.keys.filter { $0.row >= 0 }.map { $0.frame.offsetBy(dx: 0, dy: 6) },
        full.keys.filter { $0.row >= 0 }.map(\.frame), "\(size)")
      XCTAssertEqual(barOnly.stripFrame.height, 38, "\(size)")
      let height = full.totalHeight - 20
      let short = KeyboardLayout(
        width: 375, showsEmoji: true, phoneSize: size, availableHeight: height)
      XCTAssertEqual(short.totalHeight, height, accuracy: 0.01, "\(size)")
      XCTAssertEqual(short.stripFrame.height, full.stripFrame.height - 6)
      XCTAssertEqual(
        short.key(.character("q"))?.frame.minY, full.key(.character("q")).map { $0.frame.minY - 6 })
      XCTAssertEqual(short.keys.count, full.keys.count)
      for key in short.keys where key.row >= 0 {
        XCTAssertLessThanOrEqual(key.frame.maxY, height + 0.01, "\(size) \(key.label)")
        XCTAssertLessThanOrEqual(key.hitFrame.maxY, height + 0.01, "\(size) \(key.label)")
        XCTAssertGreaterThan(key.frame.height, 30, "\(size) \(key.label)")
      }
      let space = short.key(.space)
      XCTAssertEqual(space?.hitFrame.maxY ?? 0, height, accuracy: 0.01)
    }
  }

  /// The strip is Apple's prediction bar on every iPhone: 44 pt, then Apple's 8 pt to row 1
  /// upright (52 pt down) and 6 pt turned (50 pt down). Its pills are Apple's 38 pt bubble, on the
  /// words' line. On the Duo folded and
  /// upright it is 32 pt and the same gap (row 1 at 40 pt, as Apple's); elsewhere on the Duo,
  /// Apple's whole 44 pt bar right on the keys.
  func testStripIsPinnedInEveryOrientationAndPosture() {
    let postures: [KeyboardPosture] = [.phone, .cover, .unfoldedWide, .unfoldedTall]
    for posture in postures {
      for orientation in [KeyboardOrientation.portrait, .landscape] {
        let m = KeyboardMetrics.for(orientation, posture: posture)
        let cover = posture == .cover && orientation == .portrait
        let phone: (CGFloat, CGFloat, CGFloat) =
          orientation == .portrait ? (44, 52, 38) : (44, 50, 38)
        let expected = posture == .phone ? phone : cover ? (32, 40, 31) : (44, 44, 36)
        XCTAssertEqual(m.stripHeight, expected.0, "\(posture) \(orientation)")
        XCTAssertEqual(m.stripArea, expected.1, "\(posture) \(orientation)")
        XCTAssertEqual(m.stripPillHeight, expected.2, "\(posture) \(orientation)")
      }
    }
    for layout in everyPortraitLayout() + landscapeLayouts() + duoLayouts() {
      XCTAssertEqual(layout.stripFrame.minY, 0, describe(layout))
      XCTAssertEqual(layout.stripFrame.height, layout.metrics.stripHeight, describe(layout))
      XCTAssertTrue([38, 32, 42, 44].contains(layout.stripFrame.height), describe(layout))
      let rowOneTop = layout.keys.filter { $0.row == 0 }.map(\.frame.minY).min()
      XCTAssertEqual(rowOneTop ?? -1, layout.metrics.stripArea, accuracy: 0.001, describe(layout))
    }
  }

  /// On an iPhone the strip is Apple's prediction bar (iOS 26.5 and 27.2, light and dark,
  /// upright and turned): its top is the keyboard's top edge, the words are on Apple's line
  /// 25 pt down, the bubble behind a pending word is Apple's 38 pt capsule from 6 pt down to the
  /// bar's bottom, and the pills share it.
  func testPhoneStripKeepsItsContentOffTheTopEdgeAndOnApplesLine() {
    for (size, orientation) in [
      (KeyboardPhoneSize.regular, KeyboardOrientation.portrait), (.homeButton, .portrait),
      (.large, .portrait), (.regular, .landscape),
    ] {
      let m = KeyboardMetrics.for(orientation, phoneSize: size)
      XCTAssertTrue(m.appleBar, "\(size)")
      XCTAssertEqual(m.stripHeight, KeyboardMetrics.appleBarHeight, "\(size)")
      XCTAssertEqual(
        m.stripArea - m.stripTextCenter, orientation == .portrait ? 27 : 25,
        "\(size): the words' line above row 1")
      XCTAssertEqual(m.stripTextCenter, 25, "\(size): the words' line below the top edge")
      let inset = m.stripTextCenter - m.stripPillHeight / 2
      XCTAssertEqual(m.stripPillHeight, 38, "\(size)")
      XCTAssertEqual(inset, 6, "\(size): above a pill")
      XCTAssertLessThanOrEqual(
        inset + m.stripPillHeight, m.stripHeight, "\(size): pills inside the strip")
      let band = m.stripLineBand
      XCTAssertEqual(band.top + band.height / 2, m.stripTextCenter, "\(size)")
      XCTAssertGreaterThanOrEqual(band.top, 0, "\(size)")
      XCTAssertLessThanOrEqual(band.top + band.height, m.stripHeight, "\(size)")
    }
    let layout = KeyboardLayout(width: 402)
    let microphone = layout.key(.microphone)!
    XCTAssertEqual(microphone.frame.size, CGSize(width: 38, height: 38))
    XCTAssertEqual(
      microphone.frame.minY, 6, accuracy: 0.001, "the 38 pt circle on the words' line")
    XCTAssertEqual(
      microphone.hitFrame.minY, 0, accuracy: 0.001,
      "the room above the capsule still presses the key")
    // Where the words centre in the strip, the band is the whole strip and nothing moved.
    for m in [
      KeyboardMetrics.for(.landscape, posture: .cover),
      KeyboardMetrics.for(.portrait, posture: .cover),
      KeyboardMetrics.for(.portrait, posture: .unfoldedTall),
    ] {
      XCTAssertEqual(m.stripTextCenter, m.stripHeight / 2)
      XCTAssertEqual(m.stripLineBand.top, 0)
      XCTAssertEqual(m.stripLineBand.height, m.stripHeight)
    }
  }

  /// The iPhone Duo: Apple's row pitch for each screen, keycaps starting as far in from the
  /// screen's side as Apple's, and keys filling the width (folded measured on a device, the
  /// unfolded screens beside Apple's keyboard in the same field).
  func testDuoKeysMatchApplesRowsAndEdges() {
    let cases: [(KeyboardLayout, windowInset: CGFloat, pitch: CGFloat, appleEdge: CGFloat)] = [
      // Folded, Apple's keys start 18.5 pt in from the 466 pt cover screen: ours start so
      // far in too, whether iOS gives the view the whole screen or an inset platter.
      (KeyboardLayout(width: 452, posture: .cover, windowInset: 7), 7, 56, 18.5),
      (KeyboardLayout(width: 655, posture: .unfoldedTall, windowInset: 7), 7, 63.7, 19),
      (KeyboardLayout(width: 801, posture: .unfoldedWide, windowInset: 75), 75, 55.1, 86),
    ]
    for (layout, windowInset, pitch, appleEdge) in cases {
      let q = layout.key(.character("q"))!.frame
      let a = layout.key(.character("a"))!.frame
      let p = layout.key(.character("p"))!.frame
      XCTAssertEqual(a.minY - q.minY, pitch, accuracy: 0.001, describe(layout))
      XCTAssertEqual(windowInset + q.minX, appleEdge, accuracy: 0.5, describe(layout))
      XCTAssertEqual(p.maxX, layout.width - layout.metrics.side, accuracy: 0.001, describe(layout))
      XCTAssertEqual(
        layout.totalHeight, KeyboardLayout.height(for: .portrait, posture: layout.posture),
        describe(layout))
    }
    // Folded in landscape the Duo keeps the iPhone's landscape keys.
    let land = KeyboardLayout(width: 528, orientation: .landscape, posture: .cover, windowInset: 75)
    XCTAssertEqual(land.metrics.keyHeight, KeyboardMetrics.landscape.keyHeight)
    XCTAssertEqual(land.totalHeight, 198)
  }

  /// Apple's rows on the unfolded Duo, read beside Apple's keyboard in the same field (iOS 27.3,
  /// the unfolded screen 951 pt tall and 669 pt turned): where q, a, z and space start, their
  /// keycap height, and the side inset and gap. Rows of another keyboard's proportions landed 14
  /// and 13 pt below Apple's, its keycaps 3.6 and 2.7 pt shorter on a pitch 4 pt smaller, which is
  /// the issue's "shorter … rows spaced slightly closer together". iOS puts a third-party
  /// keyboard's view 70 and 16 pt above the screen's bottom there, so a keyboard that grows upward
  /// keeps every row where it is and takes the room from the top, as Apple's fills it.
  func testUnfoldedDuoRowsSitOnApples() {
    struct Apple {
      let posture: KeyboardPosture
      let width: CGFloat
      let windowInset: CGFloat
      /// Where Apple's q, a, z and space keycaps start on the screen.
      let tops: [CGFloat]
      let keyHeight: CGFloat
      let viewBottom: CGFloat
      let side: CGFloat
      let gap: CGFloat
    }
    let apple = [
      Apple(
        posture: .unfoldedTall, width: 669, windowInset: 0,
        tops: [637, 701, 764.7, 828.3], keyHeight: 49.3, viewBottom: 881, side: 18, gap: 9),
      Apple(
        posture: .unfoldedWide, width: 801, windowInset: 75,
        tops: [441.3, 496.7, 551.7, 606.7], keyHeight: 41.4, viewBottom: 653, side: 86, gap: 10),
    ]
    for a in apple {
      let label = "\(a.posture)"
      let layout = KeyboardLayout(width: a.width, posture: a.posture, windowInset: a.windowInset)
      let viewTop = a.viewBottom - layout.totalHeight
      for (row, kind) in [KeyKind.character("q"), .character("a"), .character("z"), .space]
        .enumerated()
      {
        let key = layout.key(kind)!.frame
        XCTAssertEqual(viewTop + key.minY, a.tops[row], accuracy: 2, "\(label) row \(row)")
        XCTAssertEqual(key.height, a.keyHeight, accuracy: 0.7, "\(label) row \(row) keycap")
      }
      let rows = (0..<4).map { r in
        layout.keys.filter { $0.row == r }.sorted { $0.frame.minX < $1.frame.minX }
      }
      // Apple's side inset and gap, read off row 1's first two keys, in screen points.
      XCTAssertEqual(a.windowInset + rows[0][0].frame.minX, a.side, accuracy: 1.5, label)
      XCTAssertEqual(rows[0][1].frame.minX - rows[0][0].frame.maxX, a.gap, accuracy: 1, label)
      // Every row is taller than it was: the issue's complaint is the keyboard's height.
      XCTAssertGreaterThan(layout.metrics.keyHeight, 39, "\(label) keycaps")
      XCTAssertEqual(
        layout.metrics.keyHeight + layout.metrics.rowGap, a.posture == .unfoldedTall ? 63.7 : 55.1,
        accuracy: 0.001, label)
    }
  }

  /// Apple's split keyboard on the Duo unfolded upright (iOS 27.2 simulator, keyboard at
  /// x = 75 pt on the 951 pt screen): each half's keys, G and V on both, and the keys'
  /// positions and widths.
  func testSplitMatchesApplesOnTheUnfoldedDuo() {
    let layout = KeyboardLayout(width: 801, posture: .unfoldedWide, windowInset: 75)
    XCTAssertTrue(layout.isSplit)
    func half(_ row: Int, right: Bool) -> [String] {
      layout.keys.filter { $0.row == row && ($0.frame.midX > layout.split!.middle) == right }
        .sorted { $0.frame.minX < $1.frame.minX }.map(\.label)
    }
    XCTAssertEqual(half(0, right: false), ["q", "w", "e", "r", "t"])
    XCTAssertEqual(half(0, right: true), ["y", "u", "i", "o", "p"])
    XCTAssertEqual(half(1, right: false), ["a", "s", "d", "f", "g"])
    XCTAssertEqual(half(1, right: true), ["g", "h", "j", "k", "l"])
    XCTAssertEqual(half(2, right: false), ["shift", "z", "x", "c", "v"])
    XCTAssertEqual(half(2, right: true), ["v", "b", "n", "m", "delete"])
    XCTAssertEqual(half(3, right: false), ["123", "space"])
    XCTAssertEqual(half(3, right: true), ["space", "return"])
    // Apple's keycaps, in screen points (keyboard at 75): q 85.3, t ends 359.3, y 591.3,
    // p ends 865.3, a 114, the right G 563, z 171, shift ends 148.3, delete 802.3.
    func x(_ label: String, right: Bool = false) -> CGRect {
      layout.keys.first { $0.label == label && ($0.frame.midX > layout.split!.middle) == right }!
        .frame.offsetBy(dx: 75, dy: 0)
    }
    XCTAssertEqual(x("q").minX, 85.3, accuracy: 1)
    XCTAssertEqual(x("t").maxX, 359.3, accuracy: 1)
    XCTAssertEqual(x("y", right: true).minX, 591.3, accuracy: 1)
    XCTAssertEqual(x("p", right: true).maxX, 865.3, accuracy: 1)
    XCTAssertEqual(x("a").minX, 114, accuracy: 1.5)
    XCTAssertEqual(x("g", right: true).minX, 563, accuracy: 1)
    XCTAssertEqual(x("z").minX, 171, accuracy: 1)
    XCTAssertEqual(x("shift").maxX, 148.3, accuracy: 1)
    XCTAssertEqual(x("delete", right: true).minX, 802.3, accuracy: 1)
    XCTAssertEqual(x("q").width, 46.3, accuracy: 0.01)
    // The strip sits over the right half, where Apple's predictions are.
    XCTAssertEqual(layout.stripFrame.minX + 75, 552.7, accuracy: 1)
  }

  /// Each half's targets tile it; the middle maps to no key; both of a doubled letter's keys
  /// read as one for Spatial autocorrect.
  func testSplitTargetsLeaveTheMiddleToNoKey() {
    var layouts: [KeyboardLayout] = []
    for layer in layers {
      for field in fields {
        layouts.append(
          KeyboardLayout(
            width: 801, layer: layer, field: field, showsGlobe: true, showsEmoji: true,
            posture: .unfoldedWide, windowInset: 75))
      }
    }
    for layout in layouts {
      let split = layout.split!
      let area = layout.touchAreaFrame
      for row in 0..<4 {
        let keys = layout.keys.filter { $0.row == row }
        let y = keys[0].hitFrame.midY
        XCTAssertNil(
          layout.hitTest(CGPoint(x: split.middle, y: y)), "\(describe(layout)) row \(row) middle")
        for key in keys {
          XCTAssertTrue(key.hitFrame.contains(key.frame), "\(describe(layout)) \(key.label)")
          XCTAssertLessThan(key.frame.maxX, layout.width + 0.001, describe(layout))
        }
        // No point of a half is without a key: its edge to just past its inner key.
        for x in stride(from: 0.5, to: layout.width, by: 3) {
          let point = CGPoint(x: x, y: y)
          let hits = keys.filter { $0.hitFrame.contains(point) }
          XCTAssertLessThanOrEqual(hits.count, 1, "\(describe(layout)) \(point)")
          let inLeft = x <= keys.filter { $0.frame.midX < split.middle }.map(\.hitFrame.maxX).max()!
          let inRight =
            x >= keys.filter { $0.frame.midX > split.middle }.map(\.hitFrame.minX).min()!
          if inLeft || inRight {
            XCTAssertEqual(hits.count, 1, "\(describe(layout)) \(point)")
          }
        }
      }
      XCTAssertEqual(area.maxY, layout.totalHeight, accuracy: 0.001)
      XCTAssertLessThan(layout.unsplitX(split.rightEdge), split.middle)
    }
    let english = KeyboardLayout(width: 801, posture: .unfoldedWide, windowInset: 75)
    let gs = english.keys.filter { $0.label == "g" }
    XCTAssertEqual(gs.count, 2)
    XCTAssertEqual(
      english.unsplitX(gs[0].frame.midX), english.unsplitX(gs[1].frame.midX), accuracy: 0.5)
    let keys = TypingDecoder.Keys(layout: english)!
    let g = keys.centres["g"]!
    XCTAssertEqual(g.x, english.unsplitX(gs[0].frame.midX), accuracy: 0.5)
  }

  func testPostureFollowsTheScreen() {
    XCTAssertEqual(
      KeyboardPosture.current(screenSize: CGSize(width: 402, height: 874), isFoldable: false),
      .phone)
    XCTAssertEqual(
      KeyboardPosture.current(screenSize: CGSize(width: 874, height: 402), isFoldable: false),
      .phone)
    XCTAssertEqual(
      KeyboardPosture.current(screenSize: CGSize(width: 466, height: 678), isFoldable: true), .cover
    )
    XCTAssertEqual(
      KeyboardPosture.current(screenSize: CGSize(width: 678, height: 466), isFoldable: true), .cover
    )
    XCTAssertEqual(
      KeyboardPosture.current(screenSize: CGSize(width: 951, height: 669), isFoldable: true),
      .unfoldedWide)
    XCTAssertEqual(
      KeyboardPosture.current(screenSize: CGSize(width: 669, height: 951), isFoldable: true),
      .unfoldedTall)
  }

  /// Apple's keys beside ours in the same field (iOS 27.2 simulators), every edge within a
  /// device pixel: the numbers below are Apple's, read off screenshots.
  func testPortraitMetricsMatchApple() {
    let proMax = KeyboardLayout(width: 440, phoneSize: .large)
    XCTAssertEqual(proMax.letterWidth, (440 - 13 - 54) / 10, accuracy: 0.001)
    let q = proMax.key(.character("q"))!
    XCTAssertEqual(q.frame.minX, 6.5, accuracy: 0.001)
    XCTAssertEqual(q.frame.minY, 52, accuracy: 0.001)
    XCTAssertEqual(q.frame.height, 45)
    XCTAssertEqual(proMax.key(.character("a"))!.frame.minY - q.frame.minY, 56, accuracy: 0.001)
    XCTAssertEqual(proMax.totalHeight - proMax.key(.space)!.frame.maxY, 7, accuracy: 0.001)
    // Shift 6.67 to 56.67 pt and delete 383.33 to 433.67 pt on Apple's Pro Max.
    XCTAssertEqual(proMax.key(.shift)!.frame.maxX, 56.67, accuracy: 0.34)
    XCTAssertEqual(proMax.key(.delete)!.frame.minX, 383.33, accuracy: 0.34)

    // The 17 Pro: Apple's 43 pt keys on a 54 pt pitch end 4 pt below a third-party keyboard's view,
    // so the 4 pt come out of the four rows alike: 42 pt keys with Apple's 11 pt gaps, row 4 ending
    // on the view's bottom edge and as tall as the others; shift to 52, delete from 350.
    let pro = KeyboardLayout(width: 402)
    let proQ = pro.key(.character("q"))!
    XCTAssertEqual(proQ.frame.height, 42)
    XCTAssertEqual(pro.key(.character("a"))!.frame.minY - proQ.frame.minY, 53, accuracy: 0.001)
    XCTAssertEqual(pro.key(.space)!.frame.minY - proQ.frame.minY, 3 * 53, accuracy: 0.001)
    XCTAssertEqual(pro.key(.space)!.frame.height, 42)
    XCTAssertEqual(
      pro.key(.space)!.hitFrame.maxY, pro.totalHeight, accuracy: 0.001,
      "taps reach the view's bottom edge")
    let v = pro.key(.character("v"))!
    XCTAssertEqual(
      pro.key(.space)!.gapHitFrame?.minY ?? 0, v.frame.maxY, accuracy: 0.001,
      "the gap over the space bar is the space bar's")
    XCTAssertEqual(v.hitFrame.maxY, v.frame.maxY, accuracy: 0.001)
    XCTAssertEqual(pro.key(.space)!.frame.maxY, pro.totalHeight, accuracy: 0.001)
    XCTAssertEqual(pro.key(.shift)!.frame.maxX, 52, accuracy: 0.34)
    XCTAssertEqual(pro.key(.delete)!.frame.minX, 350, accuracy: 0.34)

    // The SE: 6.5 pt in from each side, 42 pt keys on a 54 pt pitch, 4 pt under row 4.
    let se = KeyboardLayout(width: 375, showsGlobe: true, phoneSize: .homeButton)
    XCTAssertEqual(se.key(.character("q"))!.frame.minX, 6.5, accuracy: 0.001)
    XCTAssertEqual(se.key(.character("p"))!.frame.maxX, 368.5, accuracy: 0.001)
    XCTAssertEqual(se.key(.character("q"))!.frame.height, 42)
    XCTAssertEqual(se.totalHeight - se.key(.space)!.frame.maxY, 4, accuracy: 0.001)
    XCTAssertEqual(se.key(.shift)!.frame.maxX, 48.5, accuracy: 0.26)
  }

  /// Apple's emoji key (iPhone 17 Pro, mapped by tapping): its keycap runs 56 to 99.3 pt, but
  /// only 62 to 94 pt types it, from 7.5 pt below its top; 54 to 62 and 94 to 102 type
  /// nothing, so a tap meant for 123 or space that lands near it doesn't switch keyboards.
  func testEmojiKeyTakesOnlyTheMiddleOfItsKeycapAsApplesDoes() {
    let layout = KeyboardLayout(width: 402, showsEmoji: true)
    let emoji = layout.key(.emoji)!
    XCTAssertEqual(emoji.frame.minX, 56, accuracy: 0.34)
    XCTAssertEqual(emoji.frame.maxX, 99.33, accuracy: 0.34)
    XCTAssertEqual(emoji.hitFrame.minX, emoji.frame.minX + 6, accuracy: 0.001)
    XCTAssertEqual(emoji.hitFrame.maxX, emoji.frame.maxX - 6, accuracy: 0.001)
    XCTAssertEqual(emoji.hitFrame.minY, emoji.frame.minY + 7.5, accuracy: 0.001)
    let y = emoji.frame.midY + 5
    XCTAssertEqual(layout.hitTest(CGPoint(x: emoji.frame.midX, y: y))?.kind, .emoji)
    XCTAssertNil(
      layout.hitTest(CGPoint(x: emoji.frame.minX + 3, y: y)),
      "the emoji key's left margin types nothing")
    XCTAssertNil(layout.hitTest(CGPoint(x: emoji.frame.maxX - 3, y: y)), "nor its right margin")
    XCTAssertNil(
      layout.hitTest(CGPoint(x: emoji.frame.midX, y: emoji.frame.minY + 3)), "nor its top")
    XCTAssertEqual(
      layout.hitTest(CGPoint(x: emoji.frame.minX - 4, y: y))?.kind, .layerSwitch(.numbers))
    XCTAssertEqual(layout.hitTest(CGPoint(x: emoji.frame.maxX + 4, y: y))?.kind, .space)
  }

  /// The 9 pt strip Apple's emoji inset leaves beside the space bar: space takes half of it,
  /// and a 4.5 pt dead buffer stays immediately beside emoji.
  func testSpaceTakesHalfTheDeadStripBesideEmoji() {
    let layout = KeyboardLayout(width: 402, showsEmoji: true)
    let emoji = layout.key(.emoji)!
    let space = layout.key(.space)!
    XCTAssertEqual(space.hitFrame.minX, emoji.hitFrame.maxX + 4.5, accuracy: 0.001)
    XCTAssertEqual(
      space.frame.minX, emoji.frame.maxX + layout.metrics.gap, accuracy: 0.001,
      "the keycap does not move")
    let y = space.frame.midY
    XCTAssertNil(layout.hitTest(CGPoint(x: emoji.hitFrame.maxX + 2, y: y)), "the dead buffer")
    XCTAssertEqual(layout.hitTest(CGPoint(x: emoji.hitFrame.maxX + 5, y: y))?.kind, .space)
  }

  /// Apple's portrait bottom row stands on row 3's columns: 123 (and emoji or the globe) end
  /// at z's right edge, space runs from x to n, return from m to the edge. Without an emoji key
  /// Apple's 123 fills the first block.
  func testBottomRowStandsOnRowThreesColumns() {
    for width in portraitWidths {
      for (globe, emoji) in [(false, false), (true, false), (false, true)] {
        for layer in [KeyboardLayer.letters, .numbers, .symbols] {
          let layout = KeyboardLayout(
            width: width, layer: layer, showsGlobe: globe, showsEmoji: emoji)
          let letters = KeyboardLayout(width: width)
          let label = "\(width) globe \(globe) emoji \(emoji) \(layer)"
          let z = letters.key(.character("z"))!.frame
          let x = letters.key(.character("x"))!.frame
          let n = letters.key(.character("n"))!.frame
          let m = letters.key(.character("m"))!.frame
          let space = layout.key(.space)!.frame
          let ret = layout.key(.returnKey)!.frame
          XCTAssertEqual(space.minX, x.minX, accuracy: 0.001, label)
          XCTAssertEqual(space.maxX, n.maxX, accuracy: 0.001, label)
          XCTAssertEqual(ret.minX, m.minX, accuracy: 0.001, label)
          XCTAssertEqual(ret.maxX, width - layout.metrics.side, accuracy: 0.001, label)
          let page = layout.key(.layerSwitch(layer == .letters ? .numbers : .letters))!.frame
          XCTAssertEqual(page.minX, layout.metrics.side, accuracy: 0.001, label)
          let blockEnd =
            [KeyKind.globe, .emoji].compactMap { layout.key($0)?.frame.maxX }.max() ?? page.maxX
          XCTAssertEqual(blockEnd, z.maxX, accuracy: 0.001, label)
        }
      }
    }
  }

  func testHitTargetsTileTheKeyAreaWithNoDeadZonesOrOverlaps() {
    var generator = SystemRandomNumberGenerator()
    for layout in everyPortraitLayout() + landscapeLayouts() + duoLayouts() where !layout.isSplit {
      let area = layout.touchAreaFrame
      // Row 1 also takes the gap under the strip (or, on the Duo, the strip's bottom band,
      // under its pills), as Apple's keys reach above their keycaps; the microphone key in the
      // strip stops where it starts.
      XCTAssertEqual(area.minY, layout.keysAreaFrame.minY - layout.rowOneReach, describe(layout))
      XCTAssertGreaterThanOrEqual(area.minY, layout.stripFrame.maxY - 4, describe(layout))
      if let microphone = layout.key(.microphone), microphone.row < 0 {
        XCTAssertLessThanOrEqual(microphone.hitFrame.maxY, area.minY, describe(layout))
      }
      for key in layout.keys where key.row == 0 {
        let justAbove = CGPoint(x: key.frame.midX, y: key.frame.minY - 2)
        XCTAssertEqual(
          layout.hitTest(justAbove)?.kind, key.kind, "\(describe(layout)) \(key.label)")
      }
      // Apple's emoji key on row 4 takes only the middle of its keycap; the rest of its
      // slot types nothing (`testEmojiKeyTakesOnlyTheMiddleOfItsKeycapAsApplesDoes`).
      let emoji = layout.key(.emoji).flatMap {
        $0.row == 3 && layout.metrics.keyHeight >= 40 ? $0 : nil
      }
      var emojiSlot: CGRect?
      var rowTop = area.minY
      for row in 0..<4 {
        var keys = layout.keys.filter { $0.row == row }.sorted {
          $0.hitFrame.minX < $1.hitFrame.minX
        }
        if row == 3, let emoji, let i = keys.firstIndex(where: { $0.kind == .emoji }) {
          let slot = CGRect(
            x: keys[i - 1].hitFrame.maxX, y: rowTop,
            width: keys[i + 1].hitFrame.minX - keys[i - 1].hitFrame.maxX, height: area.maxY - rowTop
          )
          XCTAssertTrue(slot.contains(emoji.hitFrame), describe(layout))
          emojiSlot = slot
          keys.remove(at: i)
          var targets = keys.map(\.hitFrame)
          targets.insert(slot, at: i)
          for target in targets {
            XCTAssertEqual(target.minY, rowTop, accuracy: 0.0001, describe(layout))
          }
          for (a, b) in zip(targets, targets.dropFirst()) {
            XCTAssertEqual(a.maxX, b.minX, accuracy: 0.0001, describe(layout))
          }
          rowTop = targets[0].maxY
          continue
        }
        let targets = keys.map(\.hitFrame)
        XCTAssertEqual(targets.first?.minX, 0, describe(layout))
        XCTAssertEqual(targets.last?.maxX, layout.width, describe(layout))
        for target in targets {
          XCTAssertEqual(target.minY, rowTop, accuracy: 0.0001, "\(describe(layout)) row \(row)")
        }
        for (a, b) in zip(targets, targets.dropFirst()) {
          XCTAssertEqual(a.maxX, b.minX, accuracy: 0.0001, "\(describe(layout)) row \(row)")
        }
        rowTop = targets[0].maxY
      }
      XCTAssertEqual(rowTop, area.maxY, accuracy: 0.0001, describe(layout))

      for _ in 0..<400 {
        let point = CGPoint(
          x: CGFloat.random(in: 0..<layout.width, using: &generator),
          y: CGFloat.random(in: area.minY..<area.maxY, using: &generator)
        )
        let hits = layout.keys.filter { $0.takes(point) }
        let inEmojiMargin =
          emojiSlot?.contains(point) == true && emoji?.hitFrame.contains(point) == false
        XCTAssertEqual(
          hits.count, inEmojiMargin ? 0 : 1, "\(describe(layout)) at \(point): \(hits.map(\.label))"
        )
      }
      XCTAssertNil(layout.hitTest(CGPoint(x: 20, y: layout.stripFrame.midY)), "strip is not a key")
    }
  }

  func testKeycapsSitInsideTheirTargetsAndNeverOverlap() {
    for layout in everyPortraitLayout() + landscapeLayouts() + duoLayouts() {
      let bounds = CGRect(x: 0, y: 0, width: layout.width, height: layout.totalHeight).insetBy(
        dx: -0.001, dy: -0.001)
      for key in layout.keys {
        XCTAssertTrue(
          key.hitFrame.insetBy(dx: -0.001, dy: -0.001).contains(key.frame),
          "\(describe(layout)) \(key.label)")
        XCTAssertTrue(bounds.contains(key.frame), "\(describe(layout)) \(key.label)")
        XCTAssertGreaterThan(key.frame.width, 20, "\(describe(layout)) \(key.label)")
      }
      for (i, a) in layout.keys.enumerated() {
        for b in layout.keys[(i + 1)...] {
          XCTAssertFalse(a.frame.intersects(b.frame), "\(describe(layout)) \(a.label) × \(b.label)")
        }
      }
    }
  }

  func testBalloonsStayInsideTheKeyboard() {
    for layout in everyPortraitLayout() {
      let bounds = CGRect(x: 0, y: 0, width: layout.width, height: layout.totalHeight)
      for key in layout.keys where key.character != nil {
        guard let balloon = layout.balloon(for: key) else {
          return XCTFail("\(describe(layout)) \(key.label) has no balloon")
        }
        XCTAssertTrue(
          bounds.insetBy(dx: -0.001, dy: -0.001).contains(balloon.bounds),
          "\(describe(layout)) \(key.label): \(balloon.bubble)"
        )
        XCTAssertGreaterThanOrEqual(balloon.bubble.width, key.frame.width)
      }
    }
  }

  func testAccentMenusClampInwardAcrossEveryWidth() {
    for width in portraitWidths {
      let layout = KeyboardLayout(width: width)
      let bounds = CGRect(x: 0, y: 0, width: layout.width, height: layout.totalHeight)
      for ch in ["e", "a", "i", "o", "u", "n", "c", "s", "z"] {
        let key = layout.key(.character(ch))!
        let options = AccentCatalog.options(for: ch, uppercase: false)!
        let menu = AccentMenu.build(for: key.frame, rawOptions: options, in: layout.width)
        XCTAssertTrue(
          bounds.insetBy(dx: -0.01, dy: -0.01).contains(menu.bubbleFrame),
          "width \(width) key \(ch): \(menu.bubbleFrame)"
        )
        XCTAssertEqual(menu.selectedOption, ch)
      }
    }
  }

  func testEdgeBalloonsArePushedInward() {
    let layout = KeyboardLayout(width: 375)
    let q = layout.balloon(for: layout.key(.character("q"))!)!
    let p = layout.balloon(for: layout.key(.character("p"))!)!
    let g = layout.balloon(for: layout.key(.character("g"))!)!
    XCTAssertGreaterThan(q.offsetX, 0)
    XCTAssertLessThan(p.offsetX, 0)
    XCTAssertEqual(g.offsetX, 0, accuracy: 0.001)
    XCTAssertEqual(q.bubble.minY, 0, accuracy: 0.001)
  }

  func testNoBalloonsForModifiersOrInLandscape() {
    let portrait = KeyboardLayout(width: 393)
    XCTAssertNil(portrait.balloon(for: portrait.key(.space)!))
    XCTAssertNil(portrait.balloon(for: portrait.key(.shift)!))
    let landscape = KeyboardLayout(width: 852, orientation: .landscape)
    XCTAssertNil(landscape.balloon(for: landscape.key(.character("a"))!))
  }

  func testBottomRowMatchesIOS26EmailAndURLRightOfSpace() {
    // The microphone key sits at the strip's trailing edge, so the bottom row is Apple's.
    XCTAssertEqual(
      bottomRow(KeyboardLayout(width: 393)), [.layerSwitch(.numbers), .space, .returnKey])
    XCTAssertEqual(
      bottomRow(KeyboardLayout(width: 375, showsGlobe: true)),
      [.layerSwitch(.numbers), .globe, .space, .returnKey]
    )
    XCTAssertEqual(
      bottomRow(KeyboardLayout(width: 393, layer: .numbers, field: .email)),
      [.layerSwitch(.letters), .space, .character("@"), .character("."), .returnKey]
    )
    XCTAssertEqual(
      bottomRow(KeyboardLayout(width: 393, field: .url)),
      [.layerSwitch(.numbers), .space, .character("."), .character("/"), .returnKey]
    )
    XCTAssertEqual(
      bottomRow(KeyboardLayout(width: 393, field: .webSearch)),
      [.layerSwitch(.numbers), .space, .character("."), .returnKey]
    )
    XCTAssertEqual(
      bottomRow(KeyboardLayout(width: 393, field: .webSearch, showsEmoji: true)),
      [.layerSwitch(.numbers), .emoji, .space, .character("."), .returnKey]
    )
  }

  /// Apple's web search row (Safari's address bar, iPhone 17 Pro, iOS 26.5 and 27.2): its text
  /// row's 123, a space bar from x a quarter pitch shorter, a letter-wide `.` and a return 1.75
  /// pitches wide, measured at 6.7–99.3, 105.3–287, 293–326.7 and 332.3–395.7 pt on 402 pt.
  /// Only that row changes.
  func testWebSearchBottomRowHasApplesPeriodBeforeReturn() {
    let apple: [(KeyKind, CGFloat, CGFloat)] = [
      (.layerSwitch(.numbers), 6.7, 99.3), (.space, 105.3, 287), (.character("."), 293, 326.7),
      (.returnKey, 332.3, 395.7),
    ]
    let row = KeyboardLayout(width: 402, field: .webSearch).keys.filter { $0.row == 3 }.sorted {
      $0.frame.minX < $1.frame.minX
    }
    XCTAssertEqual(row.map(\.kind), apple.map(\.0))
    for (key, (kind, minX, maxX)) in zip(row, apple) {
      XCTAssertEqual(key.frame.minX, minX, accuracy: 0.5, "\(kind)")
      XCTAssertEqual(key.frame.maxX, maxX, accuracy: 0.5, "\(kind)")
    }
    for width in portraitWidths {
      for emoji in [false, true] {
        let text = KeyboardLayout(width: width, showsEmoji: emoji)
        let search = KeyboardLayout(width: width, field: .webSearch, showsEmoji: emoji)
        let label = "\(width) emoji \(emoji)"
        XCTAssertEqual(search.keys.filter { $0.row < 3 }, text.keys.filter { $0.row < 3 }, label)
        let letter = text.key(.character("z"))!.frame.width
        let pitch = letter + text.metrics.gap
        let dot = search.key(.character("."))!.frame
        let space = search.key(.space)!.frame
        let ret = search.key(.returnKey)!.frame
        XCTAssertEqual(
          search.key(.layerSwitch(.numbers))!.frame, text.key(.layerSwitch(.numbers))!.frame, label)
        XCTAssertEqual(space.minX, text.key(.space)!.frame.minX, accuracy: 0.001, label)
        XCTAssertEqual(space.maxX, text.key(.space)!.frame.maxX - pitch / 4, accuracy: 0.001, label)
        XCTAssertEqual(dot.width, letter, accuracy: 0.001, label)
        XCTAssertEqual(dot.minX - space.maxX, text.metrics.gap, accuracy: 0.001, label)
        XCTAssertEqual(ret.width, 1.75 * pitch - text.metrics.gap, accuracy: 0.001, label)
        XCTAssertEqual(ret.maxX, text.key(.returnKey)!.frame.maxX, accuracy: 0.001, label)
      }
    }
  }

  func testMicrophoneKeySitsAtTheStripsTrailingEdge() {
    for (width, size, orientation) in [
      (CGFloat(375), KeyboardPhoneSize.homeButton, KeyboardOrientation.portrait),
      (402, .regular, .portrait),
      (440, .large, .portrait),
      (874, .regular, .landscape),
    ] {
      let layout = KeyboardLayout(width: width, orientation: orientation, phoneSize: size)
      let microphone = layout.key(.microphone)!
      XCTAssertEqual(microphone.row, -1)
      XCTAssertEqual(microphone.frame.width, 38, accuracy: 0.001)
      XCTAssertEqual(microphone.frame.height, 38, accuracy: 0.001)
      XCTAssertEqual(microphone.frame.midX, width - 29.5, accuracy: 0.001)
      XCTAssertEqual(microphone.frame.midY, layout.metrics.stripTextCenter, accuracy: 0.001)
      XCTAssertEqual(layout.stripFrame.maxX, width - 59, accuracy: 0.001)
      XCTAssertEqual(
        microphone.hitFrame.minX, layout.stripFrame.maxX + 4, accuracy: 0.001,
        "4 pt dead buffer beside the 3rd suggestion")
      XCTAssertEqual(microphone.hitFrame.size, CGSize(width: 55, height: 44))
      XCTAssertNil(
        layout.hitTest(CGPoint(x: layout.stripFrame.maxX + 2, y: layout.stripFrame.midY)),
        "dead zone starts no dictation")
      XCTAssertLessThanOrEqual(layout.stripFrame.maxX, microphone.frame.minX)
    }
  }

  /// On the Duo the circle ends where the keys do and is as high as the strip's pills. What is
  /// drawn takes nothing from the 44 pt cell that a finger has for it.
  func testTheMicrophoneKeyIsACircleWithItsWholeCellToTapOnTheDuo() {
    for layout in duoLayouts() {
      let m = layout.metrics
      let microphone = layout.key(.microphone)!
      XCTAssertEqual(microphone.frame.width, m.stripPillHeight, accuracy: 0.001, describe(layout))
      XCTAssertEqual(microphone.frame.height, m.stripPillHeight, accuracy: 0.001, describe(layout))
      let cell = microphone.frame.maxX - 44
      XCTAssertEqual(
        microphone.hitFrame.minX, cell - max(0, m.gap - 4), accuracy: 0.001, describe(layout))
      XCTAssertGreaterThanOrEqual(
        microphone.hitFrame.maxX, microphone.frame.maxX, describe(layout))
    }
  }

  /// Apple's bar is its icon's 59 pt cell and three equal cells in the rest; ours is the
  /// microphone's 59 pt cell and thirds of the rest (114.33 pt on a 402 pt iPhone).
  func testSuggestionSlotsAreThirdsOfTheBarLessTheMicrophoneKey() {
    let right = KeyboardLayout(width: 402)
    let slots = right.stripSlotFrames
    let third = (402 - 59) / 3.0
    for (x, expected) in zip(slots.map(\.minX), [0, third, 2 * third] as [CGFloat]) {
      XCTAssertEqual(x, expected, accuracy: 0.001)
    }
    XCTAssertEqual(slots[0].maxX, third, accuracy: 0.001)
    XCTAssertEqual(slots[1].maxX, 2 * third, accuracy: 0.001)
    XCTAssertEqual(slots[2].maxX, right.stripFrame.maxX, accuracy: 0.001)
    XCTAssertTrue(
      slots.allSatisfy { $0.minY == right.stripFrame.minY && $0.height == right.stripFrame.height })

    for layout in everyPortraitLayout() + landscapeLayouts() + duoLayouts() {
      let frames = layout.stripSlotFrames
      XCTAssertEqual(frames.first!.minX, layout.stripFrame.minX, accuracy: 0.001, describe(layout))
      XCTAssertEqual(frames.last!.maxX, layout.stripFrame.maxX, accuracy: 0.001, describe(layout))
      XCTAssertTrue(frames.allSatisfy { $0.width > 40 }, describe(layout))
    }
  }

  func testRowThreeModifiersFollowTheLayer() {
    XCTAssertNotNil(KeyboardLayout(width: 393).key(.shift))
    XCTAssertEqual(KeyboardLayout(width: 393, layer: .numbers).key(.layerSwitch(.symbols))?.row, 2)
    XCTAssertEqual(KeyboardLayout(width: 393, layer: .symbols).key(.layerSwitch(.numbers))?.row, 2)
    let numbers = KeyboardLayout(width: 393, layer: .numbers)
    XCTAssertEqual(
      numbers.keys.filter { $0.row == 2 }.compactMap(\.character), [".", ",", "?", "!", "'"])
  }

  func testRowTwoIsCentred() {
    let layout = KeyboardLayout(width: 402)
    let a = layout.key(.character("a"))!.frame
    let l = layout.key(.character("l"))!.frame
    XCTAssertEqual(a.minX, layout.width - l.maxX, accuracy: 0.001)
    XCTAssertEqual(layout.key(.character("a"))!.hitFrame.minX, 0)
    XCTAssertEqual(layout.key(.character("l"))!.hitFrame.maxX, layout.width)
  }

  func testLandscapeKeepsInsetsAndHeight() {
    let layout = KeyboardLayout(width: 932, orientation: .landscape, horizontalInset: 60)
    XCTAssertEqual(layout.totalHeight, 204)
    XCTAssertEqual(layout.key(.character("q"))!.frame.minX, 64, accuracy: 0.001)
    XCTAssertEqual(layout.key(.character("q"))!.hitFrame.minX, 0)
  }

  /// Apple's keys turned (iPhone 17 Pro, 874 pt, keys from 79 to 795 pt; iOS 27.2): 32 pt on a
  /// 40 pt pitch, 2 pt under row 4, and row 4 on row 1's columns: 123 on q, emoji on w, space
  /// from e to i, return from o. On the SE they start 72 pt in, 47 pt wide.
  func testLandscapeMatchesApplesKeys() {
    let pro = KeyboardLayout(
      width: 874, orientation: .landscape, showsEmoji: true, horizontalInset: 75)
    let col = { (c: String) in pro.key(.character(c))!.frame }
    XCTAssertEqual(col("q").minX, 79, accuracy: 0.34)
    XCTAssertEqual(col("p").maxX, 795, accuracy: 0.34)
    XCTAssertEqual(col("q").height, 32)
    XCTAssertEqual(col("a").minY - col("q").minY, 40, accuracy: 0.001)
    XCTAssertEqual(pro.totalHeight - pro.key(.space)!.frame.maxY, 2, accuracy: 0.001)
    XCTAssertEqual(pro.key(.layerSwitch(.numbers))!.frame.minX, col("q").minX, accuracy: 0.001)
    XCTAssertEqual(pro.key(.layerSwitch(.numbers))!.frame.maxX, col("q").maxX, accuracy: 0.001)
    XCTAssertEqual(pro.key(.emoji)!.frame.minX, col("w").minX, accuracy: 0.001)
    XCTAssertEqual(pro.key(.space)!.frame.minX, col("e").minX, accuracy: 0.001)
    XCTAssertEqual(pro.key(.space)!.frame.maxX, col("i").maxX, accuracy: 0.001)
    XCTAssertEqual(pro.key(.returnKey)!.frame.minX, col("o").minX, accuracy: 0.001)
    XCTAssertEqual(pro.key(.returnKey)!.frame.maxX, col("p").maxX, accuracy: 0.001)

    let se = KeyboardLayout(width: 667, orientation: .landscape, phoneSize: .homeButton)
    XCTAssertEqual(se.key(.character("q"))!.frame.minX, 72, accuracy: 0.5)
    XCTAssertEqual(se.key(.character("p"))!.frame.maxX, 595, accuracy: 0.5)
    XCTAssertEqual(se.key(.character("q"))!.frame.width, 47, accuracy: 0.2)
  }

  func testLetterRowsMatchApples() {
    for (row, expected) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
      XCTAssertEqual(letters(KeyboardLayout(width: 402), row: row).joined(), expected)
    }
  }

  /// Before iOS 27 Apple's iPhone keyboard draws other rows (iOS 26.5 simulators): upright on an
  /// 844 to 874 pt iPhone every row is 7 pt higher with row 4 whole (254 pt), on a 900 pt or taller
  /// one 2 pt lower (264 pt), and turned its keycaps are 27.33 pt on a 35.33 pt pitch (187.33 pt).
  /// The keys' columns, the strip, the SE and the Duo are the same as from iOS 27.
  func testIOS26RowsAreApplesIOS26Rows() {
    let running = SystemVersion.major
    defer { SystemVersion.major = running }
    func layouts() -> [String: KeyboardLayout] {
      [
        "17 Pro": KeyboardLayout(width: 402),
        "12": KeyboardLayout(width: 390),
        "Pro Max": KeyboardLayout(width: 440, phoneSize: .large),
        "SE": KeyboardLayout(width: 375, phoneSize: .homeButton),
        "17 Pro turned": KeyboardLayout(width: 874, orientation: .landscape, horizontalInset: 62),
        "Pro Max turned": KeyboardLayout(
          width: 956, orientation: .landscape, horizontalInset: 62, phoneSize: .large),
        "SE turned": KeyboardLayout(width: 667, orientation: .landscape, phoneSize: .homeButton),
        "cover": KeyboardLayout(width: 452, posture: .cover, windowInset: 7),
        "cover turned": KeyboardLayout(
          width: 528, orientation: .landscape, posture: .cover, windowInset: 75),
      ]
    }
    SystemVersion.major = 27
    let today = layouts()
    SystemVersion.major = 26
    let ios26 = layouts()
    for name in ["17 Pro", "Pro Max", "17 Pro turned"] {
      XCTAssertNotEqual(ios26[name]!.keys, today[name]!.keys, "\(name): 26 differs")
    }
    let heights: [String: (CGFloat, CGFloat)] = [
      "17 Pro": (253, 260), "12": (253, 260), "Pro Max": (272, 270), "SE": (260, 260),
      "17 Pro turned": (204, 187.33), "Pro Max turned": (204, 187.33), "SE turned": (206, 206),
    ]
    for (name, (before, after)) in heights {
      XCTAssertEqual(today[name]!.totalHeight, before, accuracy: 0.01, name)
      XCTAssertEqual(ios26[name]!.totalHeight, after, accuracy: 0.01, name)
      XCTAssertEqual(ios26[name]!.stripFrame, today[name]!.stripFrame, "\(name): the strip stays")
      XCTAssertEqual(
        ios26[name]!.keys.map(\.frame.minX), today[name]!.keys.map(\.frame.minX),
        "\(name): the same columns")
      XCTAssertEqual(
        ios26[name]!.keys.map(\.frame.width), today[name]!.keys.map(\.frame.width),
        "\(name): the same widths")
    }
    for name in ["cover", "cover turned", "SE", "SE turned"] {
      XCTAssertEqual(ios26[name]!.keys, today[name]!.keys, "\(name) keeps today's keys")
      XCTAssertEqual(ios26[name]!.totalHeight, today[name]!.totalHeight, name)
    }
    // Rows from the view's bottom, as Apple's sit above where iOS ends a third-party keyboard.
    func rows(_ layout: KeyboardLayout) -> [(CGFloat, CGFloat)] {
      (0..<4).map { row in
        let frames = layout.keys.filter { $0.row == row }.map(\.frame)
        return (
          layout.totalHeight - frames.map(\.minY).min()!,
          layout.totalHeight - frames.map(\.maxY).max()!
        )
      }
    }
    let pro = rows(ios26["17 Pro"]!)
    XCTAssertEqual(pro.map(\.0), [208, 154, 100, 46], "Apple's iOS 26 rows")
    XCTAssertEqual(pro.map(\.1), [165, 111, 57, 3], "row 4 whole, 3 pt above the bottom")
    XCTAssertEqual(
      rows(today["17 Pro"]!).map(\.0), [201, 148, 95, 42],
      "iOS 27: four 42 pt rows sharing Apple's 4 pt")
    XCTAssertEqual(
      rows(ios26["Pro Max"]!).map(\.0), [218, 162, 106, 50], "2 pt lower than today's 220")
    let turned = rows(ios26["17 Pro turned"]!)
    for (row, expected) in [(0, 137.33), (1, 102.0), (2, 66.67), (3, 31.33)] {
      XCTAssertEqual(turned[row].0, expected, accuracy: 0.01, "turned row \(row + 1)")
    }
    XCTAssertEqual(turned[3].1, 4, accuracy: 0.01)
    XCTAssertEqual(
      KeyboardLayout.height(for: .landscape), 82.0 / 3 * 4 + 24 + 4 + 50, accuracy: 0.01)
    // A view iOS makes 20 pt shorter than asked (Spotlight) still holds every row.
    for (width, orientation, size) in [
      (402.0, KeyboardOrientation.portrait, KeyboardPhoneSize.regular), (440, .portrait, .large),
      (874, .landscape, .regular),
    ] {
      let full = KeyboardLayout(width: width, orientation: orientation, phoneSize: size)
      let short = KeyboardLayout(
        width: width, orientation: orientation, phoneSize: size,
        availableHeight: full.totalHeight - 20)
      XCTAssertLessThanOrEqual(
        short.keys.map(\.frame.maxY).max()!, full.totalHeight - 20 + 0.01, "\(width)")
      XCTAssertEqual(Set(short.keys.map(\.row)), Set(full.keys.map(\.row)), "\(width)")
    }
  }

  /// A held key's callout as shown, left to right, without the base.
  private func shownHolds(_ character: String) -> [String] {
    let layout = KeyboardLayout(width: 402)
    guard let key = layout.key(.character(character)),
      let options = AccentCatalog.options(for: character, uppercase: false)
    else { return [] }
    return AccentMenu.build(for: key.frame, rawOptions: options, in: layout.width).options.filter {
      $0 != character
    }
  }

  /// The held keys match the system keyboard's long-press options as observed (iOS 27.2 simulator):
  /// a key it holds nothing on holds nothing, and the callout shows the others in the system's
  /// left-to-right order, the base under the thumb.
  func testAccentsMatchApples() {
    XCTAssertEqual(AccentCatalog.options(for: "z", uppercase: false), ["z", "ź", "ž", "ż"])
    XCTAssertNil(AccentCatalog.options(for: "q", uppercase: false))
    // A held I offers the dotless ı, İ in capitals; never a second I.
    let capitalI = AccentCatalog.options(for: "i", uppercase: true)!
    XCTAssertTrue(capitalI.contains("İ"))
    XCTAssertEqual(capitalI.filter { $0 == "I" }.count, 1)
    XCTAssertEqual(shownHolds("u"), ["ų", "ů", "ű", "ũ", "ü", "ú", "ù", "û", "ǔ", "ū"])
    XCTAssertEqual(shownHolds("a"), ["à", "á", "â", "ä", "ǎ", "æ", "ã", "å", "ā", "ă", "ą"])
    XCTAssertFalse(AccentCatalog.options(for: "$", uppercase: false)?.contains("₴") ?? true)
    XCTAssertEqual(AccentCatalog.options(for: "&", uppercase: false), ["&", "§"])
    XCTAssertNil(AccentCatalog.options(for: "#", uppercase: false))
    XCTAssertNil(AccentCatalog.options(for: "1", uppercase: false))
  }

  // MARK: - Helpers

  private func landscapeLayouts() -> [KeyboardLayout] {
    [
      KeyboardLayout(width: 667, orientation: .landscape),
      KeyboardLayout(width: 852, orientation: .landscape, layer: .numbers),
      KeyboardLayout(width: 956, orientation: .landscape, field: .email, horizontalInset: 60),
      KeyboardLayout(width: 956, orientation: .landscape, showsGlobe: true, horizontalInset: 60),
    ]
  }

  /// The iPhone Duo's keyboard views (iOS 27.2 simulator): 452 pt of the 466 pt cover screen
  /// folded, 655 of 669 pt unfolded and turned, 801 of 951 pt unfolded upright, and 528 of
  /// 678 pt folded in landscape.
  private func duoLayouts() -> [KeyboardLayout] {
    var layouts: [KeyboardLayout] = []
    for (width, posture, inset) in [
      (452.0, KeyboardPosture.cover, 7.0), (655, .unfoldedTall, 7), (801, .unfoldedWide, 75),
    ] {
      for layer in layers {
        for field in fields {
          layouts.append(
            KeyboardLayout(
              width: width, layer: layer, field: field, showsGlobe: true, posture: posture,
              windowInset: inset))
        }
      }
    }
    layouts.append(
      KeyboardLayout(width: 528, orientation: .landscape, posture: .cover, windowInset: 75))
    layouts.append(
      KeyboardLayout(
        width: 528, orientation: .landscape, showsGlobe: true, posture: .cover, windowInset: 75))
    return layouts
  }

  private func letters(_ layout: KeyboardLayout, row: Int) -> [String] {
    layout.keys.filter { $0.row == row && $0.character != nil }
      .sorted { $0.frame.minX < $1.frame.minX }
      .compactMap(\.character)
  }

  private func bottomRow(_ layout: KeyboardLayout) -> [KeyKind] {
    layout.keys.filter { $0.row == 3 }.sorted { $0.frame.minX < $1.frame.minX }.map(\.kind)
  }

  private func describe(_ layout: KeyboardLayout) -> String {
    "\(layout.width)pt \(layout.orientation) \(layout.layer) \(layout.field) globe=\(layout.showsGlobe) \(layout.posture)"
  }

  /// The number pad sits on Apple's columns (iOS 26.5 and 27.2 simulators: 4.67, 126.33, 6,
  /// 126.67, 6, 126.33, 6 pt across a 402 pt iPhone; 4.5, 117.5 × 3 with 6 pt gaps on the SE;
  /// turned, 137.33 pt keys centred) in the letter keys' band, so the keyboard keeps its
  /// height from a text field to a number field.
  func testNumberPadSitsOnApplesColumnsInTheLetterKeysBand() throws {
    func columns(_ layout: KeyboardLayout) -> [[CGFloat]] {
      [("1", 0), ("2", 1), ("3", 2)].map { name, _ in
        let f = layout.key(.character(name))!.frame
        return [(f.minX * 100).rounded() / 100, (f.width * 100).rounded() / 100]
      }
    }
    let pro = KeyboardLayout(width: 402, layer: .numbers, field: .numberPad)
    XCTAssertTrue(pro.isNumberPad)
    XCTAssertEqual(pro.totalHeight, KeyboardLayout(width: 402).totalHeight)
    XCTAssertEqual(columns(pro), [[4.67, 126.33], [137, 126.67], [269.67, 126.33]])
    XCTAssertEqual(pro.keys.filter { $0.kind != .microphone }.count, 11, "1 to 9, 0 and delete")
    let one = try XCTUnwrap(pro.key(.character("1"))).frame
    let zero = try XCTUnwrap(pro.key(.character("0"))).frame
    let letters = KeyboardLayout(width: 402)
    XCTAssertEqual(one.minY, try XCTUnwrap(letters.key(.character("q"))).frame.minY)
    XCTAssertEqual(zero.maxY, try XCTUnwrap(letters.key(.space)).frame.maxY, accuracy: 0.01)
    XCTAssertEqual(one.height, 45.75, accuracy: 0.01)
    XCTAssertEqual(try XCTUnwrap(pro.key(.character("4"))).frame.minY - one.maxY, 6, accuracy: 0.01)
    XCTAssertEqual(
      try XCTUnwrap(pro.key(.delete)).frame.midX, try XCTUnwrap(pro.key(.character("3"))).frame.midX
    )

    let se = KeyboardLayout(width: 375, layer: .numbers, field: .numberPad, phoneSize: .homeButton)
    XCTAssertEqual(columns(se), [[4.5, 117.5], [128, 117.5], [251.5, 117.5]])
    let turned = KeyboardLayout(
      width: 874, orientation: .landscape, layer: .numbers, field: .numberPad)
    XCTAssertEqual(columns(turned), [[225, 137.33], [368.33, 137.33], [511.67, 137.33]])

    // The decimal pad's separator takes the blank corner; on a Home-button iPhone, where iOS
    // draws no globe, ours shares it.
    let decimal = KeyboardLayout(width: 402, layer: .numbers, field: .decimalPad)
    XCTAssertEqual(
      decimal.keys.first { $0.row == 3 && $0.kind != .character("0") && $0.kind != .delete }?.frame
        .minX, 14.0 / 3)
    let globe = KeyboardLayout(
      width: 375, layer: .numbers, field: .numberPad, showsGlobe: true, phoneSize: .homeButton)
    XCTAssertEqual(globe.key(.globe)?.frame.minX, 4.5)
    let both = KeyboardLayout(
      width: 375, layer: .numbers, field: .decimalPad, showsGlobe: true, phoneSize: .homeButton)
    XCTAssertNotNil(both.key(.globe))
    XCTAssertEqual(both.keys.filter { $0.row == 3 }.count, 4)

    // Every key's touch target tiles its cell: a tap between two keys is one of theirs.
    for key in pro.keys where key.kind != .microphone {
      XCTAssertTrue(key.hitFrame.contains(CGPoint(x: key.frame.midX, y: key.frame.midY)))
    }
    XCTAssertEqual(pro.hitTest(CGPoint(x: 134, y: one.midY))?.kind, .character("2"))

    // The Duo: folded on the letters' edges, 7 pt apart; unfolded and upright, Apple's pad is
    // its split keyboard's right half (552.67, 661 and 769.67 pt, 101.33 pt wide but the middle
    // 101.67, iOS 27.2): our keys end where Apple's do, the first two a third of a point right.
    let cover = KeyboardLayout(width: 466, layer: .numbers, field: .numberPad, posture: .cover)
    XCTAssertEqual(
      try XCTUnwrap(cover.key(.character("1"))).frame.minX,
      try XCTUnwrap(KeyboardLayout(width: 466, posture: .cover).key(.character("q"))).frame.minX)
    XCTAssertEqual(
      try XCTUnwrap(cover.key(.character("2"))).frame.minX
        - (try XCTUnwrap(cover.key(.character("1"))).frame.maxX), 7, accuracy: 0.01)
    let wide = KeyboardLayout(
      width: 951, layer: .numbers, field: .numberPad, posture: .unfoldedWide)
    XCTAssertFalse(wide.isSplit)
    XCTAssertEqual(columns(wide), [[553, 101.33], [661.33, 101.33], [769.67, 101.33]])
  }

  func testDecimalPadFollowsTheRegionsSeparator() {
    XCTAssertEqual(KeyboardNumberPad.decimalSeparator(Locale(identifier: "en_US")), ".")
    XCTAssertEqual(KeyboardNumberPad.decimalSeparator(Locale(identifier: "de_DE")), ",")
    XCTAssertEqual(KeyboardNumberPad.decimalSeparator(Locale(identifier: "fr_FR")), ",")
    XCTAssertEqual(KeyboardNumberPad.letters(for: "7"), "PQRS")
    XCTAssertNil(KeyboardNumberPad.letters(for: "1"))
  }

}
