import XCTest

/// EG-1 on the AI polish page, with the tiny model the Simulator makes and serves to itself.
@MainActor final class ModelTests: XCTestCase {
  private static let offered = ["-standInModel", "YES"]
  private static let new = offered + ["-standInReset", "YES"]
  private let app = XCUIApplication()

  private var eg1: XCUIElement { app.buttons["EG-1"] }
  private var isOn: XCUIElement { app.staticTexts["EG-1 is on and sends nothing."] }

  /// Nothing chosen and nothing downloaded for the next test.
  override func setUp() async throws {
    continueAfterFailure = false
    addTeardownBlock { @MainActor in
      self.app.launchArguments = Self.new
      self.reopen(self.app)
    }
  }

  private func openPage(_ arguments: [String]) {
    app.launchArguments = arguments
    reopen(app)
    app.openAIPolish()
  }

  /// Below the fold, where a list may not have made the row yet.
  private func reach(_ element: XCUIElement) -> XCUIElement {
    _ = element.appears(within: 5)
    for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeUp() }
    XCTAssertTrue(element.exists, "\(element)")
    return element
  }

  func testEG1IsDownloadedTurnedOnKeptAndRemoved() throws {
    openPage(Self.new)
    XCTAssertTrue(eg1.appears(within: 10))
    XCTAssertFalse(eg1.isSelected)
    let cost = "3 MB download, on Wi-Fi. Takes about 6 MB on this iPhone."
    XCTAssertTrue(
      app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", cost))
        .firstMatch.appears(within: 10))
    reach(app.buttons["Download"]).tap()
    XCTAssertTrue(isOn.appears(within: 30))
    XCTAssertTrue(eg1.isSelected)

    // The first page says so.
    app.navigationBars.buttons.firstMatch.tap()
    let row = NSPredicate(
      format: "identifier == %@ AND label ENDSWITH %@", "Cleanup and AI polish", "EG-1")
    XCTAssertTrue(app.buttons.matching(row).firstMatch.appears(within: 10))

    // It is still on at the next launch.
    openPage(Self.offered)
    XCTAssertTrue(isOn.appears(within: 10))
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    reach(app.buttons["EG-1 license"]).tap()
    XCTAssertTrue(app.staticTexts["EG-1"].appears(within: 10))
    app.navigationBars.buttons.firstMatch.tap()

    // Off leaves it on the iPhone, and choosing it again turns it on.
    reach(app.buttons["Off"]).tap()
    XCTAssertTrue(isOn.waitForNonExistence(timeout: 10))
    for _ in 0..<5 where !eg1.isHittable { app.swipeDown() }
    XCTAssertFalse(eg1.isSelected)
    eg1.tap()
    XCTAssertTrue(isOn.appears(within: 30))

    reach(app.buttons["Remove EG-1"]).tap()
    let question = app.staticTexts["Dictation keeps working. You can download it again."]
    XCTAssertTrue(question.appears(within: 10))
    // The question's own button has the same name as the one that asked it.
    let answers = app.buttons.matching(identifier: "Remove EG-1")
    XCTAssertTrue(answers.element(boundBy: 1).appears(within: 10))
    answers.element(boundBy: 1).tap()
    XCTAssertTrue(app.buttons["Download"].appears(within: 10))
    // Never silently back to anything that sends.
    XCTAssertTrue(reach(app.buttons["Off"]).isSelected)
  }

  func testEG1ThatCannotStartSaysSoAndCanBeRemoved() {
    openPage(Self.new)
    openPage(Self.offered + ["-standInFails", "YES"])
    reach(app.buttons["Download"]).tap()
    let failed = app.staticTexts[
      "EG-1 could not start on this iPhone, so your words are tidied, not polished."]
    XCTAssertTrue(failed.appears(within: 30))
    reach(app.buttons["Try again"]).tap()
    XCTAssertTrue(failed.appears(within: 30))
    reach(app.buttons["Remove EG-1"]).tap()
    let answers = app.buttons.matching(identifier: "Remove EG-1")
    XCTAssertTrue(answers.element(boundBy: 1).appears(within: 10))
    answers.element(boundBy: 1).tap()
    XCTAssertTrue(failed.waitForNonExistence(timeout: 10))
    XCTAssertTrue(app.buttons["Download"].appears(within: 10))
  }

  func testEG1ThatCannotStartSaysThatAKeyStillPolishes() {
    openPage(Self.new)
    openPage(Self.offered)
    app.turnOnAIPolish(key: "not-a-real-key")

    openPage(Self.offered + ["-standInFails", "YES"])
    // With a key in use the size still stands by the button, without the words about the
    // keyboard's microphone that stand above it.
    let size = app.staticTexts["3 MB download, on Wi-Fi. Takes about 6 MB on this iPhone."]
    XCTAssertTrue(size.appears(within: 10))
    reach(app.buttons["Download"]).tap()
    let stillPolishing = app.staticTexts[
      "EG-1 could not start on this iPhone. Your Claude key keeps polishing."]
    XCTAssertTrue(stillPolishing.appears(within: 30))

    // Back to the key, which is removed for the next test.
    reach(app.buttons["Claude"]).tap()
    app.waitForPolishStatus("AI polish is on")
    app.turnOffAIPolish()
  }

  /// EG-1 on, then Claude's key saved and a model tapped, so that the question before anything can
  /// be sent is on the screen.
  private func askAboutClaudeWithEG1On() -> XCUIElement {
    openPage(Self.new)
    reach(app.buttons["Download"]).tap()
    XCTAssertTrue(isOn.appears(within: 30))
    reach(app.buttons["Claude"]).tap()
    app.waitForPolishStatus("Add your Claude key")
    app.type("not-a-real-key", into: app.secureTextFields.firstMatch)
    reach(app.buttons["Save key"]).tap()
    app.waitForPolishStatus("Choose a model to use")
    app.chooseModel("Claude Haiku 5.5, Recommended")
    let question = app.alerts["Send your words to Claude?"]
    XCTAssertTrue(question.appears(within: 10))
    return question
  }

  /// EG-1 is still the choice. Claude's key is then removed, for the next test.
  private func checkEG1StayedOn() {
    for _ in 0..<5 where !eg1.isHittable { app.swipeDown() }
    XCTAssertTrue(eg1.isSelected)
    XCTAssertTrue(isOn.appears(within: 10))
    XCTAssertFalse(reach(app.buttons["Claude"]).isSelected)
    app.buttons["Claude"].tap()
    reach(app.buttons["Remove key"]).tap()
    app.waitForPolishStatus("Add your Claude key")
  }

  func testRefusingTheQuestionLeavesEG1On() {
    let question = askAboutClaudeWithEG1On()
    question.buttons["Cancel"].tap()
    XCTAssertTrue(question.waitForNonExistence(timeout: 10))
    checkEG1StayedOn()
  }

  func testClosingTheAppOnTheQuestionLeavesEG1On() {
    _ = askAboutClaudeWithEG1On()
    openPage(Self.offered)
    checkEG1StayedOn()
  }

  func testAKeyGoesOnPolishingUntilEG1IsReady() {
    openPage(Self.new)
    // Someone who has a key first.
    openPage(Self.offered)
    app.turnOnAIPolish(key: "not-a-real-key")

    // Held at the check of the download, so that it is chosen and not ready.
    openPage(Self.offered + ["-modelHoldCheck", "YES"])
    reach(app.buttons["Download"]).tap()
    XCTAssertTrue(
      app.staticTexts["Your Claude key keeps polishing until EG-1 is ready."].appears(within: 20))
    XCTAssertTrue(eg1.isSelected)
    XCTAssertFalse(reach(app.buttons["Claude"]).isSelected)

    openPage(Self.offered)
    XCTAssertTrue(isOn.appears(within: 30))
    XCTAssertFalse(app.buttons["Remove key"].exists)

    // Back to the key, which is still there, and it is removed for the next test.
    reach(app.buttons["Claude"]).tap()
    app.waitForPolishStatus("AI polish is on")
    app.turnOffAIPolish()
  }
}
