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
    bringOnScreen(link, named: name)
    link.tap()
  }

  /// Short drags toward `element`, 15 at most. A full swipe can throw the page past a row, and a
  /// loop with no end then holds the Mac until the job is cut off. The drags stay above where a
  /// keyboard would be, and the hold at the end keeps the page from coasting.
  func bringOnScreen(_ element: XCUIElement, named name: String) {
    for _ in 0..<15 {
      if element.isHittable { return }
      let isBelow = element.frame.midY > frame.midY
      coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: isBelow ? 0.55 : 0.25))
        .press(
          forDuration: 0.05,
          thenDragTo: coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: isBelow ? 0.25 : 0.55)),
          withVelocity: .default, thenHoldForDuration: 0.1)
    }
    XCTAssertTrue(element.isHittable, "Could not bring \(name) on screen in 15 drags")
  }

  /// Back to the top of the first screen, where a fresh start would be, without the ten seconds a
  /// start takes. A test that has to show that something outlasts the app calls `reopen` instead.
  func backToStart() {
    let start = navigationBars["EnviousWispr"]
    // Two pages deep at most.
    for _ in 0..<2 where !start.exists { navigationBars.buttons.firstMatch.tap() }
    XCTAssertTrue(start.appears(within: 10))
    // The screen is still scrolled to the link that was opened.
    let top = staticTexts["Speak anywhere you can type."]
    for _ in 0..<5 where !top.isHittable { swipeDown() }
    XCTAssertTrue(top.isHittable)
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
