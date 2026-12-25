import XCTest

/// Walks through the app's AI polish screen, the way a person does.
@MainActor extension XCUIApplication {
  func openAIPolish() {
    openPage("AI polish")
    XCTAssertTrue(buttons["Off"].waitForExistence(timeout: 10))
  }

  /// Closes the app and starts it. On GitHub's Mac closing can outlast the minute XCTest allows, so
  /// it may fail once.
  func reopen() {
    let options = XCTExpectedFailure.Options()
    options.isStrict = false
    options.issueMatcher = { $0.compactDescription.contains("Failed to terminate") }
    XCTExpectFailure("The Mac is slow to close the app", options: options) {
      terminate()
    }
    launch()
  }

  /// One of the pages at the bottom of the app's first screen.
  func openPage(_ name: String) {
    let link = buttons[name]
    XCTAssertTrue(link.waitForExistence(timeout: 20))
    while !link.isHittable { swipeUp() }
    link.tap()
  }

  func polishStatus(_ beginning: String) -> XCUIElement {
    staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", beginning)).firstMatch
  }

  /// The Keychain can take long to answer on a busy Mac.
  func waitForPolishStatus(_ beginning: String) {
    XCTAssertTrue(polishStatus(beginning).waitForExistence(timeout: 30), beginning)
  }

  func turnOnAIPolish(key: String) {
    buttons["Claude"].tap()
    waitForPolishStatus("Add your Claude key")
    let field = secureTextFields.firstMatch
    field.tap()
    field.typeText(key)
    buttons["Save key"].tap()
    waitForPolishStatus("Choose a model to turn on")
    buttons["Claude Haiku 5.5, Recommended"].tap()
    waitForPolishStatus("AI polish is on")
  }

  /// Leaves nothing for the next test: no key, no model, no company.
  func turnOffAIPolish() {
    waitForPolishStatus("AI polish is on")
    buttons["Remove key"].tap()
    waitForPolishStatus("Add your Claude key")
    buttons["Off"].tap()
    waitForPolishStatus("AI polish is off")
  }
}
