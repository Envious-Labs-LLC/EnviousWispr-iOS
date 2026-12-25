import XCTest

/// Walks through the app's AI polish screen, the way a person does.
@MainActor extension XCUIApplication {
  func openAIPolish() {
    openPage("AI polish")
    XCTAssertTrue(buttons["Off"].waitForExistence(timeout: 10))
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

  func turnOnAIPolish(key: String) {
    buttons["Claude"].tap()
    let field = secureTextFields.firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    field.tap()
    field.typeText(key)
    buttons["Save key"].tap()
    XCTAssertTrue(polishStatus("Choose a model to turn on").waitForExistence(timeout: 5))
    buttons["Claude Haiku 5.5, Recommended"].tap()
    XCTAssertTrue(polishStatus("AI polish is on").waitForExistence(timeout: 5))
  }

  /// Leaves nothing for the next test: no key, no model, no company.
  func turnOffAIPolish() {
    buttons["Remove key"].tap()
    XCTAssertTrue(polishStatus("Add your Claude key").waitForExistence(timeout: 5))
    buttons["Off"].tap()
    XCTAssertTrue(polishStatus("AI polish is off").waitForExistence(timeout: 5))
  }
}
