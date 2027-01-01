import XCTest

@MainActor final class RecordWithoutPolishUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEF3_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func test1RawDictationFromIdleAndNothingHeardKeepsPolishActive() throws {
    app.launchArguments = [
      "-simulatorSpeech",
      [
        "First raw phrase spoken today.",
        "Second polished phrase spoken today.",
        "Um.",
        "Third raw phrase after nothing heard.",
        "Fourth polished phrase after nothing heard.",
      ].joined(separator: " ||| "),
      "-standInModel", "YES",
      "-standInReset", "YES",
    ]
    reopen(app)
    app.launchArguments = []

    // 1. Enable stand-in EG-1 so AI polish is active.
    enableStandInEG1()
    app.openTab("Home")
    XCTAssertTrue(app.dictate.appears(within: 20))

    // 2. Long-press Dictate in idle state, capture Light screenshot, and trigger raw dictation.
    let rawMenuOption = app.buttons["Dictate without AI polish"]
    app.dictate.press(forDuration: 1.0)
    XCTAssertTrue(rawMenuOption.appears(within: 5), app.debugDescription)
    capture("raw-menu-light")
    rawMenuOption.tap()
    waitForListeningAndAllowMicrophoneIfAsked()
    app.finishDictating(reading: "First raw phrase spoken today.")
    XCTAssertFalse(
      app.dictation(reading: "EG-1 heard: First raw phrase spoken today.").exists)

    // 3. Next regular tap keeps AI polish enabled.
    app.startDictating()
    app.finishDictating(reading: "EG-1 heard: Second polished phrase spoken today.")

    // 4. After .nothingHeard ("Um."), Dictate remains available for raw dictation.
    app.startDictating()
    app.buttons["Finish"].tap()
    XCTAssertTrue(app.staticTexts["Nothing was heard."].appears(within: 15), app.debugDescription)
    XCTAssertTrue(app.dictate.appears(within: 5))
    app.dictate.press(forDuration: 1.0)
    XCTAssertTrue(rawMenuOption.appears(within: 5), app.debugDescription)
    rawMenuOption.tap()
    waitForListeningAndAllowMicrophoneIfAsked()
    app.finishDictating(reading: "Third raw phrase after nothing heard.")
    XCTAssertFalse(
      app.dictation(reading: "EG-1 heard: Third raw phrase after nothing heard.").exists)

    // 5. Regular tap after raw-from-nothing-heard still uses AI polish.
    app.startDictating()
    app.finishDictating(reading: "EG-1 heard: Fourth polished phrase after nothing heard.")

    // 6. Capture Dark mode context menu screenshot and restore System appearance.
    setAppearance("Dark")
    app.openTab("Home")
    XCTAssertTrue(app.dictate.appears(within: 10))
    app.dictate.press(forDuration: 1.0)
    XCTAssertTrue(rawMenuOption.appears(within: 5), app.debugDescription)
    capture("raw-menu-dark")
    dismissContextMenu()
    setAppearance("System")

    // 7. Negative control: after removing EG-1 (AI polish off), the raw menu item disappears.
    removeStandInEG1()
    app.openTab("Home")
    XCTAssertTrue(app.dictate.appears(within: 10))
    app.dictate.press(forDuration: 0.9)
    XCTAssertFalse(rawMenuOption.exists)
    if app.buttons["Cancel"].appears(within: 5) { app.buttons["Cancel"].tap() }
  }

  func test2Accessibility5ContextMenuLayout() throws {
    app.launchArguments = [
      "-standInModel", "YES",
      "-standInReset", "YES",
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    reopen(app)
    app.launchArguments = [
      "-UIPreferredContentSizeCategoryName",
      "UICTContentSizeCategoryAccessibilityXXXL",
    ]

    enableStandInEG1()
    app.openTab("Home")
    XCTAssertTrue(app.dictate.appears(within: 20))

    app.dictate.press(forDuration: 1.0)
    let rawMenuOption = app.buttons["Dictate without AI polish"]
    XCTAssertTrue(rawMenuOption.appears(within: 5), app.debugDescription)
    capture("raw-menu-ax5")
    dismissContextMenu()
    removeStandInEG1()
  }

  private func enableStandInEG1() {
    app.openAIPolish()
    let eg1Row = app.buttons["EG-1"]
    XCTAssertTrue(eg1Row.appears(within: 10))
    eg1Row.tap()
    let usesText = app.staticTexts.matching(
      NSPredicate(format: "label BEGINSWITH 'Uses '")
    ).firstMatch
    XCTAssertTrue(usesText.appears(within: 30), app.debugDescription)
  }

  private func removeStandInEG1() {
    app.openAIPolish()
    let removeEG1 = app.buttons["Remove EG-1"]
    if removeEG1.appears(within: 5) {
      app.bringOnScreen(removeEG1, named: "Remove EG-1")
      removeEG1.tap()
      let confirm = app.sheets["Remove EG-1 from this iPhone?"]
      XCTAssertTrue(confirm.appears(within: 5))
      confirm.buttons["Remove EG-1"].tap()
      XCTAssertTrue(app.buttons["Download"].appears(within: 10))
    }
  }

  private func setAppearance(_ mode: String) {
    app.openTab("Settings")
    let picker = app.segmentedControls["Appearance"]
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    picker.buttons[mode].tap()
    XCTAssertTrue(picker.buttons[mode].isSelected)
  }

  private func waitForListeningAndAllowMicrophoneIfAsked() {
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let allow = springboard.alerts.buttons["Allow"].firstMatch
    if allow.waitForExistence(timeout: 5) { allow.tap() }
    XCTAssertTrue(app.buttons["Finish"].appears(within: 20), app.debugDescription)
  }

  private func dismissContextMenu() {
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
    XCTAssertTrue(app.buttons["Dictate without AI polish"].waitForNonExistence(timeout: 5))
  }

  private func capture(_ name: String) {
    guard let shotsDirectory else { return }
    let folder = URL(fileURLWithPath: shotsDirectory, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(shotPrefix)\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
  }
}
