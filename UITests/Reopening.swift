import XCTest

@MainActor extension XCTestCase {
  /// Closes the app and starts it. GitHub's Mac sometimes stalls for longer than XCTest waits for
  /// either, so only the second try has to work.
  func reopen(_ app: XCUIApplication) {
    var stalled = false
    let options = XCTExpectedFailure.Options()
    options.isStrict = false
    options.issueMatcher = { issue in
      let signs = ["Failed to terminate", "does not have a process ID"]
      stalled = signs.contains { issue.compactDescription.contains($0) }
      return stalled
    }
    // Otherwise XCTest ends the test at the first stall, and counts it as passed.
    let stopsAtFailures = !continueAfterFailure
    continueAfterFailure = true
    XCTExpectFailure("The Mac stalled", options: options) {
      app.launch()
    }
    continueAfterFailure = !stopsAtFailures
    if stalled { app.launch() }
  }
}

@MainActor extension XCUIApplication {
  /// Types once the keyboard has its keys. When an app closes while its keyboard is still starting,
  /// iOS keeps that keyboard's process, and crashes it as soon as the next app shows a keyboard.
  func type(_ text: String, into field: XCUIElement) {
    field.tap()
    // Not `appears`: the second it takes to look is part of what keeps that from happening.
    _ = keys.firstMatch.waitForExistence(timeout: 30)
    field.typeText(text)
  }
}
