import XCTest

/// EG-1 on the AI polish page, with the tiny model the Simulator makes and serves to itself.
@MainActor final class ModelTests: XCTestCase {
  private static let offered = ["-offerEG1", "YES", "-standInModel", "YES"]

  func testEG1IsDownloadedKeptAndRemovedOnceOffered() throws {
    let app = XCUIApplication()
    reopen(app)
    app.openAIPolish()
    XCTAssertFalse(app.buttons["Download"].exists)

    app.launchArguments = Self.offered + ["-standInReset", "YES"]
    reopen(app)
    app.openAIPolish()
    XCTAssertTrue(
      app.staticTexts[
        "3 MB download. About 6 MB on your iPhone once it runs. Downloads on Wi-Fi."
      ].appears(within: 10))
    app.buttons["Download"].tap()
    XCTAssertTrue(app.buttons["Remove EG-1"].appears(within: 30))

    // It is still there on the next launch.
    app.launchArguments = Self.offered
    reopen(app)
    app.openAIPolish()
    XCTAssertTrue(app.buttons["Remove EG-1"].appears(within: 10))
    try app.performAccessibilityAudit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    app.buttons["EG-1 license"].tap()
    XCTAssertTrue(app.staticTexts["EG-1"].appears(within: 10))
    app.navigationBars.buttons.firstMatch.tap()

    XCTAssertTrue(app.buttons["Remove EG-1"].appears(within: 10))
    app.buttons["Remove EG-1"].tap()
    let question = app.staticTexts["Dictation keeps working. You can download it again."]
    XCTAssertTrue(question.appears(within: 10))
    // The question's own button has the same name as the one that asked it.
    let answers = app.buttons.matching(identifier: "Remove EG-1")
    XCTAssertTrue(answers.element(boundBy: 1).appears(within: 10))
    answers.element(boundBy: 1).tap()
    XCTAssertTrue(app.buttons["Download"].appears(within: 10))
  }
}
