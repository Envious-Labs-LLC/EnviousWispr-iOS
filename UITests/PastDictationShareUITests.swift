import XCTest

@MainActor final class PastDictationShareUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEH3_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testShareLinkOnPastDictationLight() throws {
    try runWrittenShareFlow(darkMode: false, contentSize: nil, modePrefix: "light-")
  }

  func testShareLinkOnPastDictationDark() throws {
    try runWrittenShareFlow(darkMode: true, contentSize: nil, modePrefix: "dark-")
  }

  func testShareLinkOnPastDictationAccessibility5() throws {
    try runWrittenShareFlow(
      darkMode: false,
      contentSize: "UICTContentSizeCategoryAccessibilityXXXL",
      modePrefix: "ax5-"
    )
  }

  func testShareLinkHiddenForUnwrittenRecording() throws {
    app.launchArguments = ["-simulatorNoLanguage", "YES"]
    reopen(app)
    app.launchArguments = []

    app.startDictating()
    let fourSecondsOrMore = app.staticTexts.matching(
      NSPredicate(format: "label MATCHES '0:0[4-9]|0:[1-5][0-9]'")
    ).firstMatch
    XCTAssertTrue(fourSecondsOrMore.appears(within: 15))
    app.buttons["Finish"].tap()

    let keepForLater = app.buttons["Keep for later"]
    XCTAssertTrue(keepForLater.appears(within: 20))
    keepForLater.tap()
    XCTAssertTrue(keepForLater.waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.dictate.appears(within: 5))

    let pendingRow = app.dictation(reading: "Not turned into text yet")
    if !pendingRow.appears(within: 3) {
      XCUIDevice.shared.press(.home)
      app.activate()
    }
    scrollHomeTo(pendingRow)
    pendingRow.tap()

    let unwrittenLabel = app.staticTexts["This recording was not turned into text yet."]
    if !unwrittenLabel.appears(within: 3), pendingRow.exists && pendingRow.isHittable {
      pendingRow.tap()
    }
    XCTAssertTrue(unwrittenLabel.appears(within: 10))
    XCTAssertFalse(app.buttons["share dictation"].exists)
  }

  private func runWrittenShareFlow(
    darkMode: Bool,
    contentSize: String?,
    modePrefix: String
  ) throws {
    let spoken = "Share this dictation with Notes."
    var args = [
      "-simulatorKeyboardReady", "YES",
      "-simulatorSpeech", spoken,
    ]
    if let contentSize {
      args += ["-UIPreferredContentSizeCategoryName", contentSize]
    }
    app.launchArguments = args
    reopen(app)
    app.launchArguments = contentSize.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []

    if darkMode {
      addTeardownBlock { @MainActor in
        self.app.openTab("Settings")
        let picker = self.app.segmentedControls["Appearance"]
        if picker.appears(within: 5) {
          self.app.bringOnScreen(picker, named: "Appearance")
          picker.buttons["System"].tap()
        }
      }
      app.openTab("Settings")
      let picker = app.segmentedControls["Appearance"]
      XCTAssertTrue(picker.appears(within: 10))
      app.bringOnScreen(picker, named: "Appearance")
      picker.buttons["Dark"].tap()
      XCTAssertTrue(picker.buttons["Dark"].isSelected)
      app.openTab("Home")
    }

    app.startDictating()
    app.buttons["Finish"].tap()
    XCTAssertTrue(app.dictate.appears(within: 30))

    let row = app.dictation(reading: spoken)
    scrollHomeTo(row)
    row.tap()

    let words = app.staticTexts["words"]
    if !words.appears(within: 3), row.exists && row.isHittable {
      row.tap()
    }
    XCTAssertTrue(words.appears(within: 10))
    let shareButton = app.buttons["share dictation"]
    XCTAssertTrue(shareButton.appears(within: 5))
    XCTAssertTrue(shareButton.isHittable)
    XCTAssertEqual(shareButton.label, "Share")

    // Wait for the temporary DictationBar "Copied" toast to finish dismissing before auditing.
    _ = app.staticTexts["dictated words"].waitForNonExistence(timeout: 6)

    if contentSize == nil {
      try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]) {
        issue in
        // iOS 27 UINavigationBar system back button (_UIButtonBarButton) reports <44pt.
        issue.element == nil && issue.detailedDescription.contains("_UIButtonBarButton")
      }
    }

    capture("\(modePrefix)past-dictation-share")

    shareButton.tap()
    let activityList = app.otherElements["ActivityListView"]
    XCTAssertTrue(activityList.appears(within: 10), "System share sheet did not appear")

    let closeShare = app.buttons.matching(
      NSPredicate(format: "identifier == 'header.closeButton' OR label IN %@", ["Close", "Cancel"])
    ).firstMatch
    let dismissPopover = app.otherElements["PopoverDismissRegion"]
    if closeShare.appears(within: 2) {
      closeShare.tap()
    } else if dismissPopover.exists {
      dismissPopover.tap()
    } else {
      XCTFail("Could not find a dismiss control for the system share sheet")
    }
    XCTAssertTrue(activityList.waitForNonExistence(timeout: 5))
  }

  private func scrollHomeTo(_ element: XCUIElement) {
    for _ in 0..<15 {
      if element.exists && element.isHittable { return }
      app.swipeUp()
    }
    XCTAssertTrue(element.appears(within: 5), "Could not reach \(element) on Home")
  }

  private func capture(_ name: String) {
    guard let dir = shotsDirectory else { return }
    let folder = URL(fileURLWithPath: dir, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(shotPrefix)\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
  }
}
