import XCTest

/// Uses the app's pages about speech language, the way a person does.
@MainActor extension XCUIApplication {
  func openLanguages() {
    openPage("Speech language")
    XCTAssertTrue(navigationBars["Speech language"].waitForExistence(timeout: 10))
  }

  /// A row on either page. Its label goes on with what there is to say about it.
  func languageRow(_ name: String) -> XCUIElement {
    buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
  }

  /// Picks a language from all of them. When it downloads, iOS goes back to the person's own.
  func pickLanguage(_ name: String) {
    if !navigationBars["Add a language"].exists {
      // Below the fold in large text.
      let add = buttons["Add a language"]
      for _ in 0..<5 where !add.exists || !add.isHittable { swipeUp() }
      add.tap()
    }
    let search = searchFields.firstMatch
    XCTAssertTrue(search.waitForExistence(timeout: 10))
    if search.value as? String != name { type(name, into: search) }
    XCTAssertTrue(languageRow(name).waitForExistence(timeout: 10))
    languageRow(name).tap()
  }

  func removeLanguage(_ name: String) {
    let row = languageRow(name)
    guard row.waitForExistence(timeout: 5) else { return }
    row.swipeLeft()
    buttons["Delete"].tap()
    XCTAssertTrue(row.waitForNonExistence(timeout: 5))
  }
}
