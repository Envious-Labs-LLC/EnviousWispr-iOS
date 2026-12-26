import XCTest

@MainActor extension XCUIApplication {
  /// Taps Dictate on the first page, and waits until the page over it says `status`.
  func startDictating(until status: String = "Listening") {
    // iOS has a hidden key of the same name.
    let dictate = scrollViews.buttons["Dictate"]
    XCTAssertTrue(dictate.appears(within: 20))
    dictate.tap()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let allow = springboard.alerts.buttons["Allow"].firstMatch
    // Not `appears`: a tap on a permission alert in its first moment does nothing.
    if allow.waitForExistence(timeout: 5) { allow.tap() }
    XCTAssertTrue(staticTexts[status].appears(within: 20))
  }
}
