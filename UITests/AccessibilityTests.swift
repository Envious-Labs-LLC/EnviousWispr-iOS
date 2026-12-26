import XCTest

@MainActor final class AccessibilityTests: XCTestCase {
  /// 4.5 to 1 is what the web's guidelines ask for small text.
  func testTextStandsOutFromWhatIsBehindIt() {
    let words = [Palette.text, Palette.secondaryText, Palette.accent, Palette.problem]
    // The darkest and the lightest spot of the picture on the wall, which only the day has.
    let walls: [(UIUserInterfaceStyle, UIColor)] = [
      (.light, Palette.colour(0xDCD3EE)), (.light, Palette.colour(0xFADCD4)),
      (.light, Palette.background), (.dark, Palette.background),
    ]
    for (look, wall) in walls {
      let traits = UITraitCollection(userInterfaceStyle: look)
      func check(_ text: UIColor, on layers: [UIColor], _ place: String) {
        let behind = layers.reduce(wall.resolvedColor(with: traits)) {
          laid($1.resolvedColor(with: traits), over: $0)
        }
        let light = [text.resolvedColor(with: traits), behind].map(luminance).sorted()
        let contrast = (light[1] + 0.05) / (light[0] + 0.05)
        XCTAssertGreaterThan(contrast, 4.5, "\(text) on the \(place), look \(look.rawValue)")
      }
      for text in words {
        check(text, on: [], "wall")
        check(text, on: [Palette.surface], "card")
        check(text, on: [Palette.surface, Palette.field], "field")
      }
      check(Palette.text, on: [Palette.surface, Palette.tint], "tint")
      check(Palette.accent, on: [Palette.surface, Palette.tint], "tint")
      check(Palette.onButton, on: [Palette.button], "button")
      check(Palette.onAccent, on: [Palette.accent], "accent")
    }
  }

  private func laid(_ colour: UIColor, over behind: UIColor) -> UIColor {
    let (top, bottom) = (colour.cgColor.components!, behind.cgColor.components!)
    let mixed = (0..<3).map { top[$0] * top[3] + bottom[$0] * (1 - top[3]) }
    return UIColor(red: mixed[0], green: mixed[1], blue: mixed[2], alpha: 1)
  }

  /// A name for each control, room to touch it, and nothing VoiceOver cannot reach. Xcode's checks
  /// of contrast and text size are left out: they also fail where both are right.
  func testVoiceOverFindsAndNamesEverything() throws {
    let app = XCUIApplication()
    func check() throws {
      // The audit looks for what is wrong, so what a page fills in late has to be there.
      Thread.sleep(forTimeInterval: 1)  // settle: no one element says that a page is finished
      try app.performAccessibilityAudit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }
    reopen(app)
    XCTAssertTrue(app.scrollViews.buttons["Dictate"].appears(within: 20))
    try check()
    app.startDictating()
    app.buttons["Finish"].tap()
    XCTAssertTrue(app.staticTexts["dictated words"].appears(within: 20))
    XCTAssertFalse(app.scrollViews.buttons["Dictate"].exists, "the page behind is out of reach")
    try check()
    app.buttons["Done"].tap()
    app.openPage("History")
    XCTAssertTrue(app.navigationBars["History"].appears(within: 10))
    try check()
    reopen(app)
    app.openDictionary()
    try check()
    reopen(app)
    app.openPage("Typing")
    XCTAssertTrue(app.switches["Autocorrect"].appears(within: 10))
    try check()
    reopen(app)
    app.openLanguages()
    try check()
    app.buttons["Add a language"].tap()
    XCTAssertTrue(app.navigationBars["Add a language"].appears(within: 10))
    try check()
    reopen(app)
    app.openAIPolish()
    app.buttons["Claude"].tap()
    app.waitForPolishStatus("Add your Claude key")
    try check()
    app.buttons["Off"].tap()
    app.waitForPolishStatus("AI polish is off")
  }

  private func luminance(_ colour: UIColor) -> CGFloat {
    let linear = colour.cgColor.components!.prefix(3).map {
      $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
  }
}
