import XCTest

/// Uses the app's dictionary, the way a person does.
@MainActor extension XCUIApplication {
  var dictionaryField: XCUIElement { textFields["Name or word"] }

  func openDictionary() {
    openPage("Dictionary")
    XCTAssertTrue(dictionaryField.appears(within: 10))
  }

  func addToDictionary(_ word: String) {
    type(word + "\n", into: dictionaryField)
    XCTAssertTrue(buttons[word].appears(within: 5))
  }

  func changeInDictionary(_ word: String, heardAs: String) {
    buttons[word].tap()
    let field = descendants(matching: .any)["heard as"].firstMatch
    XCTAssertTrue(field.appears(within: 5))
    type(heardAs, into: field)
    buttons["Save"].tap()
    XCTAssertTrue(buttons["\(word), Instead of \(heardAs)"].appears(within: 5))
  }

  func deleteFromDictionary(_ word: String) {
    let row = buttons.matching(NSPredicate(format: "label BEGINSWITH %@", word)).firstMatch
    XCTAssertTrue(row.appears(within: 5))
    row.tap()
    buttons["Delete"].tap()
    // Not `appears`: the second gives the row time to go, before the check that it has.
    XCTAssertTrue(dictionaryField.waitForExistence(timeout: 5))
    XCTAssertFalse(row.exists)
  }
}
