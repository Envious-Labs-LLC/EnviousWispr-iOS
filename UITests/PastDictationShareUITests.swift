import XCTest

@MainActor final class PastDictationShareUITests: XCTestCase {
  private let app = XCUIApplication()

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testShareLinkOnPastDictationLight() throws {
    try runWrittenShareFlow(darkMode: false, contentSize: nil)
  }

  func testShareLinkOnPastDictationDark() throws {
    try runWrittenShareFlow(darkMode: true, contentSize: nil)
  }

  func testShareLinkOnPastDictationAccessibility5() throws {
    try runWrittenShareFlow(
      darkMode: false,
      contentSize: "UICTContentSizeCategoryAccessibilityXXXL"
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
    XCTAssertTrue(app.dictate.appears(within: 5))

    let pendingRow = app.dictation(reading: "Not turned into text yet")
    if !pendingRow.appears(within: 3) {
      XCUIDevice.shared.press(.home)
      app.activate()
    }
    XCTAssertTrue(pendingRow.appears(within: 10))
    pendingRow.tap()

    XCTAssertTrue(
      app.staticTexts["This recording was not turned into text yet."].appears(within: 10))
    XCTAssertFalse(app.buttons["share dictation"].exists)
  }

  private func runWrittenShareFlow(darkMode: Bool, contentSize: String?) throws {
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
    app.finishDictating(reading: spoken)

    let row = app.dictation(reading: spoken)
    XCTAssertTrue(row.appears(within: 10))
    row.tap()

    XCTAssertTrue(app.staticTexts["words"].appears(within: 10))
    let shareButton = app.buttons["share dictation"]
    XCTAssertTrue(shareButton.appears(within: 5))
    XCTAssertTrue(shareButton.isHittable)
    XCTAssertEqual(shareButton.label, "Share")

    if contentSize == nil {
      try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]) {
        issue in
        // iOS 27 UINavigationBar system back button (_UIButtonBarButton) reports <44pt.
        issue.element == nil && issue.detailedDescription.contains("_UIButtonBarButton")
      }
    }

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
}
