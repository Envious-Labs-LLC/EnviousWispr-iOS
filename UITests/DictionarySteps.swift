import XCTest

/// Uses the app's dictionary, the way a person does.
@MainActor extension XCUIApplication {
  var dictionaryField: XCUIElement { textFields["Add a name or word"] }

  func openDictionary() {
    openPage("Dictionary")
    XCTAssertTrue(dictionaryField.waitForExistence(timeout: 10))
  }

  func addToDictionary(_ word: String) {
    dictionaryField.tap()
    dictionaryField.typeText(word + "\n")
    XCTAssertTrue(buttons[word].waitForExistence(timeout: 5))
  }

  func changeInDictionary(_ word: String, heardAs: String) {
    buttons[word].tap()
    let field = descendants(matching: .any)["heard as"].firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    field.tap()
    field.typeText(heardAs)
    buttons["Save"].tap()
    XCTAssertTrue(buttons["\(word), Instead of \(heardAs)"].waitForExistence(timeout: 5))
  }

  func deleteFromDictionary(_ word: String) {
    let row = buttons.matching(NSPredicate(format: "label BEGINSWITH %@", word)).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    row.tap()
    buttons["Delete"].tap()
    XCTAssertTrue(dictionaryField.waitForExistence(timeout: 5))
    XCTAssertFalse(row.exists)
  }
}
