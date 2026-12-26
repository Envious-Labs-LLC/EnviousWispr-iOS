import XCTest

/// Uses the app's pages about speech language, the way a person does.
@MainActor extension XCUIApplication {
  func openLanguages() {
    openPage("Speech language")
    XCTAssertTrue(navigationBars["Speech language"].appears(within: 10))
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
    XCTAssertTrue(search.appears(within: 10))
    if search.value as? String != name {
      type(name, into: search)
      // On GitHub's Mac a letter typed as the keyboard comes up may be lost.
      if search.value as? String != name {
        let read = search.value as? String ?? ""
        print("== the search field reads \"\(read)\" for \"\(name)\", typing it once more")
        let deletes = String(repeating: XCUIKeyboardKey.delete.rawValue, count: read.count)
        search.typeText(deletes + name)
      }
    }
    XCTAssertTrue(
      languageRow(name).appears(within: 10),
      "No row for \(name). The search field reads \"\(search.value ?? "")\"\n\(debugDescription)")
    languageRow(name).tap()
  }

  func removeLanguage(_ name: String) {
    let row = languageRow(name)
    // Spanish left behind here is what every later test would be heard in.
    XCTAssertTrue(row.appears(within: 20), "\(name) is not on the page, so it stays")
    row.swipeLeft()
    buttons["Delete"].tap()
    XCTAssertTrue(row.waitForNonExistence(timeout: 5))
  }
}
