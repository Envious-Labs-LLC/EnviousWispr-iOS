import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

@MainActor
final class EmojiPanelTests: XCTestCase {
  func testTheLettersKeySitsAtTheBarsLeadingEnd() throws {
    let library = try XCTUnwrap(EmojiLibrary.bundled())
    let panel = EmojiPanelView(library: library, usage: EmojiUsage())
    panel.frame = CGRect(x: 0, y: 0, width: 402, height: 306)
    panel.fill(before: "pizza ")
    panel.layoutIfNeeded()
    let letters = try XCTUnwrap(
      panel.subviews.first { $0.accessibilityLabel == String(localized: "Letters") })
    let keyWidth = min(
      44,
      KeyboardLayout.letterWidth(
        innerWidth: panel.bounds.width - 2 * panel.horizontalInset,
        metrics: panel.metrics
      ) * KeyboardLayout.bottomSwitchWidthRatio)
    XCTAssertEqual(letters.frame.minX, panel.horizontalInset + panel.metrics.side, accuracy: 0.5)
    XCTAssertEqual(letters.frame.width, keyWidth, accuracy: 0.5)
  }

  /// Moving on to a field that takes no emoji closes the panel and shows that field's keys, as iOS
  /// leaves its own emoji keyboard there. In another text field the panel stays.
  func testThePanelClosesWhenTheNextFieldTakesNoEmoji() {
    for (keyboard, stays) in [
      (UIKeyboardType.emailAddress, false), (.numberPad, false), (.default, true),
    ] {
      let target = FixtureTextTarget()
      target.documentIdentifier = UUID()
      let view = TypingKeyboardView.upright(target)
      view.frame = CGRect(x: 0, y: 0, width: 402, height: view.preferredHeight)
      view.fieldChanged()
      view.openEmoji()
      XCTAssertNotNil(view.emojiPanel)
      target.documentIdentifier = UUID()
      target.keyboardType = keyboard
      view.textChanged()
      XCTAssertEqual(view.emojiPanel != nil, stays, "\(keyboard.rawValue)")
      XCTAssertEqual(view.plane.isHidden, stays, "\(keyboard.rawValue)")
    }
  }

  /// iOS hands a keyboard extension only the touches that land on something its layers draw, so
  /// a touch between two emoji, between two rows or beside a category icon used to reach nothing:
  /// a swipe started there did nothing and a glide couldn't be caught.
  /// Every point of the open panel, and of the search's results row, is drawn on, if invisibly.
  func testEveryPointOfThePanelAndTheSearchResultsTakesTouches() throws {
    let view = TypingKeyboardView.upright(FixtureTextTarget())
    view.frame = CGRect(x: 0, y: 0, width: 402, height: view.preferredHeight)
    view.layoutIfNeeded()
    view.openEmoji()
    let panel = try XCTUnwrap(view.emojiPanel)
    panel.layoutIfNeeded()
    assertDrawnEverywhere(panel, "the panel")

    view.openEmoji(search: "cat")
    let results = try XCTUnwrap(view.emojiResults)
    results.layoutIfNeeded()
    assertDrawnEverywhere(results, "the search's results")
  }

  /// Every point 4 pt apart in `view` lies on a layer that draws (a fill or contents), as iOS
  /// needs before it routes a touch there to the keyboard.
  private func assertDrawnEverywhere(
    _ view: UIView, _ what: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    func draws(_ layer: CALayer, at point: CGPoint) -> Bool {
      guard !layer.isHidden, layer.opacity > 0, layer.bounds.contains(point) else { return false }
      if (layer.backgroundColor?.alpha ?? 0) > 0 || layer.contents != nil { return true }
      return (layer.sublayers ?? []).contains { draws($0, at: $0.convert(point, from: layer)) }
    }
    var missed: [CGPoint] = []
    for x in stride(from: CGFloat(1), to: view.bounds.width, by: 4) {
      for y in stride(from: CGFloat(1), to: view.bounds.height, by: 4)
      where !draws(view.layer, at: CGPoint(x: x, y: y)) {
        missed.append(CGPoint(x: x, y: y))
      }
    }
    XCTAssertTrue(
      missed.isEmpty, "\(what): \(missed.count) points draw nothing, as \(missed.prefix(3))",
      file: file, line: line)
  }

  func testDefaultGlyphRendererBoundsAndPurge() throws {
    let library = try XCTUnwrap(EmojiLibrary.bundled())
    let renderer = EmojiGlyphRenderer()
    XCTAssertEqual(renderer.byteLimit, 1 << 20)
    XCTAssertEqual(renderer.rendersPerFont, 12)
    for entry in library.entries.prefix(25) {
      XCTAssertNotNil(renderer.glyph(for: entry.emoji, size: 29, scale: 3))
      XCTAssertLessThanOrEqual(renderer.cachedBytes, 1 << 20)
    }
    XCTAssertGreaterThanOrEqual(renderer.fontsMade, 2)
    renderer.purge()
    XCTAssertEqual(renderer.cachedBytes, 0)
    XCTAssertEqual(renderer.cachedCount, 0)
  }

  func testSearchReleasesPanelBitmapsAndRestoresOnEnd() throws {
    let view = TypingKeyboardView.upright(FixtureTextTarget())
    view.frame = CGRect(x: 0, y: 0, width: 402, height: view.preferredHeight)
    view.layoutIfNeeded()
    view.plane.setNeedsDisplay()
    view.plane.layer.display()
    XCTAssertNotNil(view.plane.layer.contents)
    view.openEmoji()
    let panel = try XCTUnwrap(view.emojiPanel)
    panel.layoutIfNeeded()
    XCTAssertGreaterThan(panel.glyphs.cachedCount, 0)
    XCTAssertTrue(view.plane.isHidden)
    XCTAssertNil(view.plane.layer.contents)

    let grid = try XCTUnwrap(
      panel.subviews.compactMap { $0 as? UICollectionView }.first {
        !($0.superview is EmojiRowView)
      })
    grid.layoutIfNeeded()
    XCTAssertTrue(grid.visibleCells.contains { ($0 as? EmojiCell)?.emoji != nil })

    view.openEmoji(search: "cat")
    XCTAssertTrue(panel.isHidden)
    XCTAssertFalse(view.plane.isHidden)
    XCTAssertTrue(grid.visibleCells.allSatisfy { ($0 as? EmojiCell)?.emoji == nil })

    view.endEmojiSearch()
    panel.layoutIfNeeded()
    grid.layoutIfNeeded()
    XCTAssertFalse(panel.isHidden)
    XCTAssertTrue(view.plane.isHidden)
    XCTAssertTrue(grid.visibleCells.contains { ($0 as? EmojiCell)?.emoji != nil })
  }

  /// The panel opened and closed after a dictation leaves the space before the next word.
  func testClosingThePanelKeepsTheSpaceHeldAfterADictation() {
    let target = FixtureTextTarget()
    let view = TypingKeyboardView.upright(target)
    view.frame = CGRect(x: 0, y: 0, width: 402, height: view.preferredHeight)
    view.fieldChanged()
    view.layoutIfNeeded()
    view.insert({ _ in "One." }, spacing: { _, _ in true })
    // As the keyboard does once iOS has said which field the words went into.
    view.forgetOwnTyping()
    view.holdSpaceAgain(spacing: { _, _ in true })
    XCTAssertTrue(view.engine.isUppercase)
    view.openEmoji()
    view.closeEmojiPanel()
    XCTAssertTrue(view.engine.isUppercase)
    let a = view.engine.layout.key(.character("a"))!.frame
    view.engine.touchBegan(id: 1, at: CGPoint(x: a.midX, y: a.midY))
    view.engine.touchEnded(id: 1, at: CGPoint(x: a.midX, y: a.midY))
    XCTAssertEqual(target.text, "One. A")
  }
}
