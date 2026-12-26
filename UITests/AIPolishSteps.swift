import XCTest

/// Walks through the app's AI polish screen, the way a person does.
@MainActor extension XCUIApplication {
  func openAIPolish() {
    openTab("AI polish")
  }

  /// One of the app's four pages, at its top. A second tap leaves whatever was opened from it.
  func openTab(_ name: String) {
    let tab = tabBars.buttons[name]
    XCTAssertTrue(tab.appears(within: 20))
    tab.tap()
    // Home is named for the app.
    let top = navigationBars[name == "Home" ? "EnviousWispr" : name]
    if !top.appears(within: 2) { tab.tap() }
    XCTAssertTrue(top.appears(within: 10), name)
  }

  /// One of the pages that Settings opens.
  func openPage(_ name: String) {
    openTab("Settings")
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

  /// Back to Home, where a fresh start would be, without the ten seconds a start takes. A test
  /// that has to show that something outlasts the app calls `reopen` instead.
  func backToStart() {
    // A keyboard covers the tabs. Done on an empty field closes it.
    if keyboards.firstMatch.exists { typeText("\n") }
    openTab("Home")
  }

  func polishStatus(_ beginning: String) -> XCUIElement {
    staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", beginning)).firstMatch
  }

  /// The Keychain can take long to answer on a busy Mac.
  func waitForPolishStatus(_ beginning: String) {
    XCTAssertTrue(polishStatus(beginning).appears(within: 30), beginning)
  }
}
