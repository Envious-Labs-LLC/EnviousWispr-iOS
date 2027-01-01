import XCTest

@MainActor final class ModelDiscoveryUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testLiveDiscoveryKeyCheckModelSelectionAndConsent() throws {
    app.launchArguments = [
      "-simulatorKeyboardReady", "YES",
      "-simulatorModelDiscovery", "YES",
    ]
    reopen(app)
    app.launchArguments = []

    app.openAIPolish()
    resetPolishState()

    // 1. Draft key verification works before saving and clears on Discard.
    dragIntoView(app.buttons["OpenAI"], defaultBelow: false)
    app.buttons["OpenAI"].tap()
    waitForPolishStatus("Add your OpenAI key")
    typeIntoKeyField("sk-sim-valid", providerName: "OpenAI")

    let verifyButton = app.buttons["Verify before saving"]
    XCTAssertTrue(verifyButton.appears(within: 10))
    dragIntoView(verifyButton)
    verifyButton.tap()
    let validStatus = app.staticTexts["2 models found."]
    dragIntoView(validStatus)
    XCTAssertTrue(validStatus.appears(within: 10))
    capture("01-draft-key-verified")

    // Discard drops draft key and transient discovery state.
    dragIntoView(app.buttons["Off"])
    app.buttons["Off"].tap()
    let sheet = app.alerts["Save API key?"]
    XCTAssertTrue(sheet.appears(within: 5))
    sheet.buttons["Discard"].tap()
    waitForPolishStatus("AI polish is off")

    // 2. Rejected key verdict shows problem state without saving.
    dragIntoView(app.buttons["OpenAI"], defaultBelow: false)
    app.buttons["OpenAI"].tap()
    waitForPolishStatus("Add your OpenAI key")
    XCTAssertFalse(app.staticTexts["2 models found."].exists)
    typeIntoKeyField("sk-rejected", providerName: "OpenAI")
    dragIntoView(app.buttons["Verify before saving"])
    app.buttons["Verify before saving"].tap()
    let rejectedStatus = app.staticTexts["OpenAI rejected this key."]
    dragIntoView(rejectedStatus)
    XCTAssertTrue(rejectedStatus.appears(within: 10))
    capture("02-rejected-key")

    // Restricted key (403) displays permission-required copy without rejecting key.
    dragIntoView(app.buttons["Off"])
    app.buttons["Off"].tap()
    XCTAssertTrue(sheet.appears(within: 5))
    sheet.buttons["Discard"].tap()
    waitForPolishStatus("AI polish is off")

    dragIntoView(app.buttons["OpenAI"], defaultBelow: false)
    app.buttons["OpenAI"].tap()
    waitForPolishStatus("Add your OpenAI key")
    typeIntoKeyField("sk-denied", providerName: "OpenAI")
    dragIntoView(app.buttons["Verify before saving"])
    app.buttons["Verify before saving"].tap()
    let deniedStatus = app.staticTexts["Permission required to list OpenAI models."]
    dragIntoView(deniedStatus)
    XCTAssertTrue(deniedStatus.appears(within: 10))

    dragIntoView(app.buttons["Off"])
    app.buttons["Off"].tap()
    XCTAssertTrue(sheet.appears(within: 5))
    sheet.buttons["Discard"].tap()
    waitForPolishStatus("AI polish is off")

    // 3. Unreachable verdict shows non-destructive reachability message.
    dragIntoView(app.buttons["OpenAI"], defaultBelow: false)
    app.buttons["OpenAI"].tap()
    waitForPolishStatus("Add your OpenAI key")
    typeIntoKeyField("sk-unreachable", providerName: "OpenAI")
    dragIntoView(app.buttons["Verify before saving"])
    app.buttons["Verify before saving"].tap()
    let unreachableStatus = app.staticTexts["Could not reach OpenAI."]
    dragIntoView(unreachableStatus)
    XCTAssertTrue(unreachableStatus.appears(within: 10))

    dragIntoView(app.buttons["Off"])
    app.buttons["Off"].tap()
    XCTAssertTrue(sheet.appears(within: 5))
    sheet.buttons["Discard"].tap()
    waitForPolishStatus("AI polish is off")

    // 4. Saved key requires explicit trigger, refreshes models, and preserves explicit consent.
    dragIntoView(app.buttons["OpenAI"], defaultBelow: false)
    app.buttons["OpenAI"].tap()
    waitForPolishStatus("Add your OpenAI key")
    typeIntoKeyField("sk-sim-valid", providerName: "OpenAI")
    let saveButton = app.buttons["Save key"]
    dragIntoView(saveButton)
    saveButton.tap()
    let savedStatus = app.staticTexts["Saved in this iPhone's Keychain"]
    dragIntoView(savedStatus)
    XCTAssertTrue(savedStatus.appears(within: 10))

    // Discovery never auto-fetches when opening a saved provider.
    XCTAssertFalse(app.staticTexts["2 models found."].exists)

    let refreshButton = app.buttons["Check key & refresh models"]
    dragIntoView(refreshButton, defaultBelow: false)
    XCTAssertTrue(refreshButton.appears(within: 10))
    refreshButton.tap()
    dragIntoView(validStatus)
    XCTAssertTrue(validStatus.appears(within: 10))
    capture("03-saved-key-refreshed")

    if shotPrefix.isEmpty {
      try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    // Open Model menu, confirm filtered models are absent and discovered GPT-4o is present.
    let modelMenu = app.buttons["polish model"]
    dragIntoView(modelMenu, defaultBelow: false)
    modelMenu.tap()
    let gpt4o = app.buttons["GPT-4o"]
    XCTAssertTrue(gpt4o.appears(within: 10))
    XCTAssertFalse(app.buttons["GPT-5-pro"].exists)
    gpt4o.tap()

    // Explicit consent alert must still appear before OpenAI becomes active.
    let consentAlert = app.alerts["Send your words to OpenAI?"]
    XCTAssertTrue(consentAlert.appears(within: 5))
    consentAlert.buttons["Turn on"].tap()
    waitForPolishStatus("AI polish is on:", defaultBelow: false)

    // Cleanup saved key and restore Off.
    let remove = app.buttons["Remove key"]
    dragIntoView(remove)
    if remove.appears(within: 5) {
      remove.tap()
      let keyField = app.secureTextFields["Paste your OpenAI API key"]
      if !keyField.appears(within: 2) {
        dragIntoView(keyField, defaultBelow: false)
      }
      XCTAssertTrue(keyField.appears(within: 10))
    }
    dragIntoView(app.buttons["Off"])
    app.buttons["Off"].tap()
    waitForPolishStatus("AI polish is off")
  }

  private func waitForPolishStatus(_ beginning: String, defaultBelow: Bool = true) {
    let status = app.polishStatus(beginning)
    if !status.appears(within: 2) {
      dragIntoView(status, defaultBelow: defaultBelow)
    }
    XCTAssertTrue(status.appears(within: 30), beginning)
  }

  private func resetPolishState() {
    dragIntoView(app.buttons["Off"])
    app.buttons["Off"].tap()
    waitForPolishStatus("AI polish is off")
    for name in ["OpenAI", "Gemini", "Claude"] {
      let row = app.buttons[name]
      dragIntoView(row, defaultBelow: name != "OpenAI")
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
    waitForPolishStatus("AI polish is off")
  }

  private func typeIntoKeyField(_ text: String, providerName: String) {
    let field = app.secureTextFields["Paste your \(providerName) API key"]
    XCTAssertTrue(field.appears(within: 10))
    dragIntoView(field)
    field.tap()
    field.typeText(text)
  }

  private func dragIntoView(_ element: XCUIElement, defaultBelow: Bool = true) {
    let navBottom = app.navigationBars["AI polish"].frame.maxY
    let tabTop = app.tabBars.firstMatch.frame.minY
    for _ in 0..<15 {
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
      let hasKeyboard = app.keyboards.firstMatch.exists
      let lowY: CGFloat = hasKeyboard ? 0.44 : 0.55
      let highY: CGFloat = 0.22
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: isBelow ? lowY : highY))
        .press(
          forDuration: 0.05,
          thenDragTo: app.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: isBelow ? highY : lowY)),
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
