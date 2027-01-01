import XCTest

/// Verifies the Using Bluetooth earbuds guide row in Help and privacy, all four tip cards,
/// accessibility audit cleanliness, and Back navigation.
@MainActor final class BluetoothGuideUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEE6_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  private var isPictureOnlyRun: Bool {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_PICTURES_ONLY"] == "1"
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testBluetoothGuideShowsFourTipsAndNavigatesBack() throws {
    reopen(app)

    app.openPage("Help and privacy")
    XCTAssertTrue(app.navigationBars["Help and privacy"].appears(within: 10))

    let row = app.buttons["Using Bluetooth earbuds"]
    XCTAssertTrue(
      scrollUntilExists(row), "Using Bluetooth earbuds row not found\n\(app.debugDescription)")
    app.bringOnScreen(row, named: "Using Bluetooth earbuds")
    capture("help-bluetooth-row")

    row.tap()
    XCTAssertTrue(app.navigationBars["Using Bluetooth earbuds"].appears(within: 10))

    let expectedTips = [
      "Wait a beat after tapping Dictate",
      "Allow Full Access for keyboard dictation",
      "Pick your mic in Control Center",
      "When music is playing",
    ]
    for tip in expectedTips {
      let element = app.staticTexts.matching(
        NSPredicate(format: "label CONTAINS %@", tip)
      ).firstMatch
      XCTAssertTrue(
        scrollUntilExists(element),
        "Missing tip card '\(tip)'\n\(app.debugDescription)")
    }

    // Scroll back to the top for clean screenshot & audit coverage.
    let firstTip = app.staticTexts.matching(
      NSPredicate(format: "label CONTAINS %@", expectedTips[0])
    ).firstMatch
    app.bringOnScreen(firstTip, named: expectedTips[0])
    capture("bluetooth-guide-top")

    let lastTip = app.staticTexts.matching(
      NSPredicate(format: "label CONTAINS %@", expectedTips[3])
    ).firstMatch
    app.bringOnScreen(lastTip, named: expectedTips[3])
    capture("bluetooth-guide-bottom")

    if !isPictureOnlyRun {
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    if isPictureOnlyRun {
      return
    }

    let back = app.navigationBars["Using Bluetooth earbuds"].buttons.element(boundBy: 0)
    XCTAssertTrue(back.appears(within: 5))
    back.tap()

    XCTAssertTrue(app.navigationBars["Help and privacy"].appears(within: 10))
  }

  private func scrollUntilExists(_ element: XCUIElement, maxSwipes: Int = 10) -> Bool {
    if element.appears(within: 2) { return true }
    for _ in 0..<maxSwipes {
      app.swipeUp()
      if element.appears(within: 1) { return true }
    }
    return false
  }

  private func capture(_ name: String) {
    guard let shotsDirectory else { return }
    let folder = URL(fileURLWithPath: shotsDirectory, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(shotPrefix)\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
  }
}
