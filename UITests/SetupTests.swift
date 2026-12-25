import XCTest

@MainActor final class SetupTests: XCTestCase {
  func testSetupOffersTheStepsAndAPlaceToPractise() {
    let app = XCUIApplication()
    reopen(app)
    XCTAssertTrue(app.staticTexts["Microphone"].waitForExistence(timeout: 20))
    XCTAssertTrue(app.staticTexts["Keyboard"].exists)
    XCTAssertTrue(app.descendants(matching: .any)["practice"].exists)
  }

  /// A Spanish iPhone was heard as English: the app's own words are English, and that is the
  /// language `Locale.current` follows.
  func testASpanishIPhoneIsHeardInSpanish() {
    let app = XCUIApplication()
    addTeardownBlock { @MainActor in
      // The app notes the iPhone's language for the keyboard, so note the usual one again.
      app.launchArguments = []
      self.reopen(app)
    }
    app.launchArguments = ["-AppleLanguages", "(es-ES)", "-AppleLocale", "es_ES"]
    reopen(app)
    XCTAssertTrue(app.buttons["Speech language"].waitForExistence(timeout: 20))
    XCTAssertTrue(app.buttons["Speech language"].label.contains("Spanish (Spain)"))
    app.scrollViews.buttons["Dictate"].tap()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let allow = springboard.alerts.buttons["Allow"].firstMatch
    if allow.waitForExistence(timeout: 5) { allow.tap() }
    let listening = app.staticTexts.matching(NSPredicate(format: "label == 'Listening'"))
    XCTAssertTrue(listening.firstMatch.waitForExistence(timeout: 20))
    app.buttons["Finish"].tap()
    let words = app.staticTexts.matching(
      NSPredicate(format: "label BEGINSWITH 'Simulator recording in Spanish'"))
    XCTAssertTrue(words.firstMatch.waitForExistence(timeout: 20))
  }

  func testADownloadThatFailsSaysWhyAndWorksWhenTriedAgain() {
    let app = XCUIApplication()
    app.launchArguments = ["-simulatorDownload", "offline"]
    reopen(app)
    app.openLanguages()
    app.pickLanguage("German (Germany)")
    let why = app.buttons.matching(
      NSPredicate(format: "label CONTAINS 'No internet connection'"))
    XCTAssertTrue(why.firstMatch.waitForExistence(timeout: 20))

    app.launchArguments = []
    reopen(app)
    app.openLanguages()
    app.pickLanguage("German (Germany)")
    XCTAssertTrue(app.navigationBars["Speech language"].waitForExistence(timeout: 20))
    XCTAssertTrue(app.languageRow("German (Germany)").isSelected)
    app.removeLanguage("German (Germany)")
  }

  func testAWordIsInTheDictionaryOnceUntilItIsDeleted() {
    let app = XCUIApplication()
    reopen(app)
    app.openDictionary()
    app.addToDictionary("Zephyrly")
    app.dictionaryField.typeText("zephyrly\n")
    XCTAssertTrue(
      app.staticTexts["Zephyrly is already in your dictionary."].waitForExistence(timeout: 5))

    reopen(app)
    app.openDictionary()
    app.deleteFromDictionary("Zephyrly")
  }

  func testAIPolishIsOnOnceAKeyAndAModelAreThereAndStaysOn() {
    let app = XCUIApplication()
    reopen(app)
    app.openAIPolish()
    XCTAssertTrue(app.polishStatus("AI polish is off").exists)
    app.turnOnAIPolish(key: "not-a-real-key")

    reopen(app)
    app.openAIPolish()
    app.waitForPolishStatus("AI polish is on")
    // Below the fold on the smallest iPhone.
    let model = app.buttons["Claude Haiku 5.5, Recommended"]
    if !model.exists { app.swipeUp() }
    XCTAssertTrue(model.isSelected)
    app.swipeDown()

    app.turnOffAIPolish()
    XCTAssertFalse(app.buttons["Remove key"].exists)
  }
}
