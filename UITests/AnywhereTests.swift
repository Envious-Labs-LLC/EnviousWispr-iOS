import XCTest

/// "Dictate from anywhere", reached from Help. The Simulator has no Action button to press, so
/// `-simulatorDictateAfter` presses as it and Control Center do.
@MainActor final class AnywhereTests: XCTestCase {
  private let worked = "It works. You can do that in any app."
  private let holdIt = "Then press and hold it to try, and again to finish."
  private let tapIt = "Then open Control Center and tap Dictate to try, and again to finish."

  func testThePageSaysWhenADictationFromOutsideHasArrived() {
    let app = XCUIApplication()
    reopen(app)
    app.startDictating()
    app.finishDictating()
    app.openAnywhere()
    // The app's own button does not count.
    XCTAssertTrue(app.staticTexts[holdIt].appears(within: 10))
    XCTAssertTrue(app.staticTexts[tapIt].exists)
    XCTAssertFalse(app.staticTexts[worked].exists)

    app.launchArguments = ["-simulatorDictateAfter", "20"]
    reopen(app)
    app.openAnywhere()
    XCTAssertTrue(app.buttons["Finish"].appears(within: 40))
    app.finishDictating()
    XCTAssertTrue(app.staticTexts[worked].appears(within: 10))
    XCTAssertFalse(app.staticTexts[holdIt].exists)
    XCTAssertFalse(app.staticTexts[tapIt].exists)
  }

  func testAnSEIsToldOnlyAboutControlCenter() {
    let app = XCUIApplication()
    app.launchArguments = ["-simulatorModel", "iPhone14,6"]
    reopen(app)
    app.openAnywhere()
    XCTAssertTrue(app.staticTexts["Control Center"].appears(within: 10))
    XCTAssertFalse(app.staticTexts["Action button"].exists)
    let up = NSPredicate(format: "label CONTAINS 'Swipe up from the bottom of the screen.'")
    XCTAssertTrue(app.descendants(matching: .any).matching(up).firstMatch.exists)
  }
}

@MainActor extension XCUIApplication {
  func openAnywhere() {
    openPage("Help and privacy")
    openPage("Dictate from anywhere")
  }

  /// Ends the dictation that lies over the app, and puts its words away.
  func finishDictating() {
    buttons["Finish"].tap()
    XCTAssertTrue(buttons["Done"].appears(within: 20))
    buttons["Done"].tap()
  }
}
