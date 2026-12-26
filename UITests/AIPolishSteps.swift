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
    // Under EG-1, the companies can be below what the list has made so far.
    for _ in 0..<4 where !buttons["Claude"].exists { swipeUp() }
    buttons["Claude"].tap()
    waitForPolishStatus("Add your Claude key")
    type(key, into: secureTextFields.firstMatch)
    buttons["Save key"].tap()
    waitForPolishStatus("Choose a model to use")
    let question = alerts["Send your words to Claude?"]
    if refusingFirst {
      chooseModel("Claude Haiku 5.5, Recommended")
      XCTAssertTrue(question.appears(within: 10))
      question.buttons["Cancel"].tap()
      waitForPolishStatus("Choose a model to use")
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
    // On a small iPhone the key's rows can be below what the list has made so far.
    for _ in 0..<4 where !buttons["Remove key"].exists { swipeUp() }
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
