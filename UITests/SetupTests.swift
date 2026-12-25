import XCTest

@MainActor final class SetupTests: XCTestCase {
  func testSetupOffersTheStepsAndAPlaceToPractise() {
    let app = XCUIApplication()
    app.launch()
    XCTAssertTrue(app.staticTexts["Microphone"].waitForExistence(timeout: 20))
    XCTAssertTrue(app.staticTexts["Keyboard"].exists)
    XCTAssertTrue(app.descendants(matching: .any)["practice"].exists)
  }

  func testAIPolishIsOnOnceAKeyAndAModelAreThereAndStaysOn() {
    let app = XCUIApplication()
    app.launch()
    app.openAIPolish()
    XCTAssertTrue(app.polishStatus("AI polish is off").exists)
    app.turnOnAIPolish(key: "not-a-real-key")

    app.launch()
    app.openAIPolish()
    XCTAssertTrue(app.polishStatus("AI polish is on").waitForExistence(timeout: 5))
    // Below the fold on the smallest iPhone.
    let model = app.buttons["Claude Haiku 5.5, Recommended"]
    if !model.exists { app.swipeUp() }
    XCTAssertTrue(model.isSelected)
    app.swipeDown()

    app.turnOffAIPolish()
    XCTAssertFalse(app.buttons["Remove key"].exists)
  }
}
