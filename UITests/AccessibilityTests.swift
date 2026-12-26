import XCTest

@MainActor final class AccessibilityTests: XCTestCase {
  /// 4.5 to 1 is what the web's guidelines ask for small text.
  func testTextStandsOutFromWhatIsBehindIt() {
    let pairs = [Palette.text, Palette.secondaryText, Palette.accent, Palette.problem]
      .flatMap { [($0, Palette.background), ($0, Palette.surface)] }
    for (text, behind) in pairs + [(Palette.onAccent, Palette.accent)] {
      for look in [UIUserInterfaceStyle.light, .dark] {
        let traits = UITraitCollection(userInterfaceStyle: look)
        let light = [text, behind].map { luminance($0.resolvedColor(with: traits)) }.sorted()
        let contrast = (light[1] + 0.05) / (light[0] + 0.05)
        XCTAssertGreaterThan(contrast, 4.5, "\(text) on \(behind), look \(look.rawValue)")
      }
    }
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
    XCTAssertTrue(app.staticTexts["Microphone"].appears(within: 20))
    try check()
    app.openPage("History")
    XCTAssertTrue(app.navigationBars["History"].appears(within: 10))
    try check()
    app.backToStart()
    app.openDictionary()
    try check()
    app.backToStart()
    app.openPage("Typing")
    XCTAssertTrue(app.switches["Autocorrect"].appears(within: 10))
    try check()
    app.backToStart()
    app.openLanguages()
    try check()
    app.buttons["Add a language"].tap()
    XCTAssertTrue(app.navigationBars["Add a language"].appears(within: 10))
    try check()
    app.backToStart()
    app.openAIPolish()
    app.buttons["Claude"].tap()
    app.waitForPolishStatus("Add your Claude key")
    try check()
    app.buttons["Off"].tap()
    app.waitForPolishStatus("AI polish is off")
  }

  private func luminance(_ colour: UIColor) -> CGFloat {
    let linear = colour.cgColor.components!.map {
      $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
  }
}
