import XCTest

@MainActor final class PolishSetupGuardUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_M3_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testUnsavedKeyPromptsOnlyWhenTypedAndBannerCoordinatesWithNextStep() throws {
    app.launchArguments = ["-simulatorKeyboardReady", "YES"]
    reopen(app)
    app.launchArguments = []

    // Ensure clean starting state if any earlier test left a key saved.
    app.openAIPolish()
    dragIntoView(app.buttons["Off"])
    app.buttons["Off"].tap()
    app.waitForPolishStatus("AI polish is off")
    for name in ["OpenAI", "Gemini", "Claude"] {
      let row = app.buttons[name]
      dragIntoView(row)
      row.tap()
      let remove = app.buttons["Remove key"]
      if remove.appears(within: 2) {
        dragIntoView(remove)
        remove.tap()
        _ = app.secureTextFields.firstMatch.appears(within: 5)
      }
    }
    dragIntoView(app.buttons["Off"])
    app.buttons["Off"].tap()
    app.waitForPolishStatus("AI polish is off")

    // 1. Tapping a provider then Off with no typed key triggers zero dialog.
    dragIntoView(app.buttons["Claude"])
    app.buttons["Claude"].tap()
    app.waitForPolishStatus("Add your Claude key")
    dragIntoView(app.buttons["Off"])
    app.buttons["Off"].tap()
    XCTAssertFalse(app.sheets["Save API key?"].exists)
    XCTAssertFalse(app.alerts["Save API key?"].exists)
    app.waitForPolishStatus("AI polish is off")

    // 2. Typing an unsaved key and tapping Off shows "Save API key?" dialog.
    dragIntoView(app.buttons["Claude"])
    app.buttons["Claude"].tap()
    app.waitForPolishStatus("Add your Claude key")
    let keyField = app.secureTextFields["Paste your Claude API key"]
    XCTAssertTrue(keyField.appears(within: 10))
    dragIntoView(keyField)
    keyField.tap()
    keyField.typeText("sk-unsaved-test-key")
    XCTAssertTrue(app.buttons["Save key"].isEnabled)

    dragIntoView(app.buttons["Off"])
    app.buttons["Off"].tap()
    let sheet = app.alerts["Save API key?"]
    XCTAssertTrue(sheet.appears(within: 5))
    XCTAssertTrue(sheet.buttons["Keep editing"].exists)
    XCTAssertTrue(sheet.buttons["Discard"].exists)
    XCTAssertTrue(sheet.buttons["Save key"].exists)
    capture("01-save-key-dialog")

    // "Keep editing" retains the typed key on Claude.
    sheet.buttons["Keep editing"].tap()
    XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    dragIntoView(app.buttons["Save key"], defaultBelow: false)
    XCTAssertTrue(app.buttons["Save key"].isEnabled)

    // "Discard" drops the typed key and switches to Off.
    dragIntoView(app.buttons["Off"])
    app.buttons["Off"].tap()
    XCTAssertTrue(sheet.appears(within: 5))
    sheet.buttons["Discard"].tap()
    app.waitForPolishStatus("AI polish is off")

    // 3. Typing an unsaved key on OpenAI and tapping Claude -> "Save key" saves OpenAI key.
    dragIntoView(app.buttons["OpenAI"], defaultBelow: false)
    app.buttons["OpenAI"].tap()
    app.waitForPolishStatus("Add your OpenAI key")
    let openAIField = app.secureTextFields["Paste your OpenAI API key"]
    XCTAssertTrue(openAIField.appears(within: 10))
    dragIntoView(openAIField)
    openAIField.tap()
    openAIField.typeText("sk-openai-saved-via-guard")
    dragIntoView(app.buttons["Claude"])
    app.buttons["Claude"].tap()
    XCTAssertTrue(sheet.appears(within: 5))
    sheet.buttons["Save key"].tap()
    app.waitForPolishStatus("Add your Claude key")

    // Returning to OpenAI shows Keychain saved state + step hint above Model.
    let openAI = app.buttons["OpenAI"]
    dragIntoView(openAI, defaultBelow: false)
    openAI.tap()
    dragIntoView(app.staticTexts["Next: choose a model to finish OpenAI setup."])
    XCTAssertTrue(
      app.staticTexts["Next: choose a model to finish OpenAI setup."].appears(within: 10))
    dragIntoView(app.staticTexts["Saved in this iPhone's Keychain"])
    XCTAssertTrue(app.staticTexts["Saved in this iPhone's Keychain"].appears(within: 10))
    capture("02-polish-step-hint")
    if shotPrefix.isEmpty {
      try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    // 4. HomeView shows PolishSetupBanner and NEVER stacks EG-1 or Keyboard card alongside it.
    app.openTab("Home")
    let bannerText = app.staticTexts["Finish OpenAI setup to polish your dictations."]
    XCTAssertTrue(bannerText.appears(within: 10))
    XCTAssertFalse(app.buttons["EG-1 offer"].exists)
    XCTAssertFalse(app.buttons["Turn on the keyboard"].exists)
    capture("03-home-setup-banner")
    if shotPrefix.isEmpty {
      try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    // Tapping Finish opens AI polish tab.
    app.buttons["Finish"].tap()
    XCTAssertTrue(app.navigationBars["AI polish"].appears(within: 10))
    dragIntoView(app.staticTexts["Saved in this iPhone's Keychain"])
    XCTAssertTrue(app.staticTexts["Saved in this iPhone's Keychain"].appears(within: 10))

    // 5. Negative control: when NextStep shows "Turn on the keyboard", PolishSetupBanner hides.
    app.launchArguments = ["-simulatorKeyboardReady", "NO"]
    reopen(app)
    app.launchArguments = []
    XCTAssertTrue(app.buttons["Turn on the keyboard"].appears(within: 10))
    XCTAssertFalse(bannerText.exists)

    // Restore keyboard ready and verify Dismiss persists across reopen for the same episode.
    app.launchArguments = ["-simulatorKeyboardReady", "YES"]
    reopen(app)
    app.launchArguments = []
    XCTAssertTrue(bannerText.appears(within: 10))
    let dismiss = app.buttons["Dismiss"]
    let dictate = app.buttons["dictate"]
    if dismiss.exists, dictate.exists, dismiss.frame.maxY > dictate.frame.minY - 24 {
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        .press(
          forDuration: 0.05,
          thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)),
          withVelocity: .default, thenHoldForDuration: 0.1)
    }
    dismiss.tap()
    XCTAssertTrue(bannerText.waitForNonExistence(timeout: 5))

    app.launchArguments = ["-simulatorKeyboardReady", "YES"]
    reopen(app)
    app.launchArguments = []
    XCTAssertTrue(app.buttons["dictate"].appears(within: 10))
    XCTAssertFalse(bannerText.waitForExistence(timeout: 3))

    // Cleanup saved key and restore Off.
    app.openAIPolish()
    dragIntoView(app.buttons["OpenAI"])
    app.buttons["OpenAI"].tap()
    let remove = app.buttons["Remove key"]
    if remove.appears(within: 5) {
      dragIntoView(remove)
      remove.tap()
      XCTAssertTrue(app.secureTextFields["Paste your OpenAI API key"].appears(within: 10))
    }
    dragIntoView(app.buttons["Off"])
    app.buttons["Off"].tap()
    app.waitForPolishStatus("AI polish is off")
  }

  /// Brings an element in `AI polish` below the navigation bar and above the tab bar/keyboard.
  private func dragIntoView(_ element: XCUIElement, defaultBelow: Bool = true) {
    let navBottom = app.navigationBars["AI polish"].frame.maxY
    let tabTop = app.tabBars.firstMatch.frame.minY
    for _ in 0..<14 {
      let isBelow: Bool
      if element.exists {
        let frame = element.frame
        let bottomLimit =
          app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame.minY : tabTop
        if frame.minY >= navBottom, frame.maxY <= bottomLimit { return }
        isBelow = frame.midY > app.frame.midY || frame.maxY > bottomLimit
      } else {
        isBelow = defaultBelow
      }
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: isBelow ? 0.42 : 0.22))
        .press(
          forDuration: 0.05,
          thenDragTo: app.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: isBelow ? 0.22 : 0.42)),
          withVelocity: .default, thenHoldForDuration: 0.1)
    }
  }

  private func capture(_ name: String) {
    guard let dir = shotsDirectory else { return }
    let folder = URL(fileURLWithPath: dir, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(shotPrefix)\(name).png")
    let data = XCUIScreen.main.screenshot().pngRepresentation
    try? data.write(to: file)
  }
}
