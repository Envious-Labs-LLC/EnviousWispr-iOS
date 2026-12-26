import XCTest

/// Walks through the app's AI polish screen, the way a person does.
@MainActor extension XCUIApplication {
  func openAIPolish() {
    openPage("Cleanup and AI polish")
    XCTAssertTrue(buttons["Off"].appears(within: 10))
  }

  /// One of the pages at the bottom of the app's first screen.
  func openPage(_ name: String) {
    let link = buttons[name]
    XCTAssertTrue(link.appears(within: 20))
    while !link.isHittable { swipeUp() }
    link.tap()
  }

  func polishStatus(_ beginning: String) -> XCUIElement {
    staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", beginning)).firstMatch
  }

  /// The Keychain can take long to answer on a busy Mac.
  func waitForPolishStatus(_ beginning: String) {
    XCTAssertTrue(polishStatus(beginning).appears(within: 30), beginning)
  }

  /// Cancel on the question before anything can be sent leaves polish off, with the key kept.
  func turnOnAIPolish(key: String, refusingFirst: Bool = false) {
    buttons["Claude"].tap()
    waitForPolishStatus("Add your Claude key")
    type(key, into: secureTextFields.firstMatch)
    buttons["Save key"].tap()
    waitForPolishStatus("Choose a model to turn on")
    let model = buttons["Claude Haiku 5.5, Recommended"]
    let question = alerts["Send your words to Claude?"]
    if refusingFirst {
      model.tap()
      XCTAssertTrue(question.appears(within: 10))
      question.buttons["Cancel"].tap()
      waitForPolishStatus("Choose a model to turn on")
      XCTAssertFalse(model.isSelected)
    }
    model.tap()
    XCTAssertTrue(question.appears(within: 10))
    question.buttons["Turn on"].tap()
    waitForPolishStatus("AI polish is on")
  }

  /// Leaves nothing for the next test: no key, no model, no company.
  func turnOffAIPolish() {
    waitForPolishStatus("AI polish is on")
    buttons["Remove key"].tap()
    waitForPolishStatus("Add your Claude key")
    buttons["Off"].tap()
    // Not `appears`: what was removed gets a second to go, for a test that checks that it has.
    XCTAssertTrue(polishStatus("AI polish is off").waitForExistence(timeout: 30))
  }
}
