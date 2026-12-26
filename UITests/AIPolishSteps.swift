import XCTest

/// Walks through the app's AI polish screen, the way a person does.
@MainActor extension XCUIApplication {
  func openAIPolish() {
    openPage("Cleanup and AI polish")
    XCTAssertTrue(navigationBars["Cleanup and AI polish"].appears(within: 10))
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
    // Under EG-1, the companies can be below what the list has made so far.
    for _ in 0..<4 where !buttons["Claude"].exists { swipeUp() }
    buttons["Claude"].tap()
    waitForPolishStatus("Add your Claude key")
    type(key, into: secureTextFields.firstMatch)
    buttons["Save key"].tap()
    waitForPolishStatus("Choose a model to turn on")
    let question = alerts["Send your words to Claude?"]
    if refusingFirst {
      chooseModel("Claude Haiku 5.5, Recommended")
      XCTAssertTrue(question.appears(within: 10))
      question.buttons["Cancel"].tap()
      waitForPolishStatus("Choose a model to turn on")
      XCTAssertFalse(buttons["polish model"].label.contains("Haiku"))
    }
    chooseModel("Claude Haiku 5.5, Recommended")
    XCTAssertTrue(question.appears(within: 10))
    question.buttons["Turn on"].tap()
    waitForPolishStatus("AI polish is on")
  }

  /// The model's row opens a menu of the models.
  func chooseModel(_ name: String) {
    let row = buttons["polish model"]
    XCTAssertTrue(row.appears(within: 10))
    while !row.isHittable { swipeUp() }
    row.tap()
    let item = buttons[name]
    XCTAssertTrue(item.appears(within: 10), name)
    item.tap()
  }

  /// Leaves nothing for the next test: no key, no model, no company.
  func turnOffAIPolish() {
    waitForPolishStatus("AI polish is on")
    buttons["Remove key"].tap()
    // With EG-1 above the companies, the words under the key field, and Off, can be below what the
    // list has made so far.
    XCTAssertTrue(secureTextFields.firstMatch.appears(within: 30))
    for _ in 0..<4 where !polishStatus("Add your Claude key").exists { swipeUp() }
    waitForPolishStatus("Add your Claude key")
    for _ in 0..<4 where !buttons["Off"].exists { swipeUp() }
    buttons["Off"].tap()
    // Not `appears`: what was removed gets a second to go, for a test that checks that it has.
    XCTAssertTrue(polishStatus("AI polish is off").waitForExistence(timeout: 30))
  }
}
