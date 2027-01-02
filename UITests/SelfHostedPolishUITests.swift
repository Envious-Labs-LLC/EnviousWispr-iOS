import XCTest

@MainActor final class SelfHostedPolishUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_SELFHOSTED_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testSelfHostedConfigurationConsentPersistenceAndAudit() throws {
    app.launchArguments = [
      "-simulatorKeyboardReady", "YES",
      "-simulatorModelDiscovery", "YES",
    ]
    reopen(app)
    app.launchArguments = []

    addTeardownBlock { @MainActor in
      self.dismissKeyboardIfNeeded()
      self.resetToOff()
    }

    app.openAIPolish()
    resetToOff()

    // 1. Open Self-hosted and enter localhost Ollama endpoint.
    let selfHostedRow = app.buttons["Self-hosted"]
    dragIntoView(selfHostedRow, defaultBelow: false)
    XCTAssertTrue(selfHostedRow.appears(within: 10))
    selfHostedRow.tap()

    let endpointField = app.textFields["self hosted endpoint"]
    XCTAssertTrue(endpointField.appears(within: 10))
    dragIntoView(endpointField)
    endpointField.tap()
    clearAndType("http://localhost:11434", into: endpointField)

    let saveAddress = app.buttons["save self hosted endpoint"]
    XCTAssertTrue(saveAddress.appears(within: 5))
    dragIntoView(saveAddress)
    saveAddress.tap()

    // Switch API style to Ollama.
    let stylePicker = app.buttons["self hosted api style"]
    XCTAssertTrue(stylePicker.appears(within: 5))
    dragIntoView(stylePicker)
    stylePicker.tap()
    let ollamaOption = app.buttons["Ollama"]
    XCTAssertTrue(ollamaOption.appears(within: 5))
    ollamaOption.tap()

    // Fetch models without any API key.
    let fetchModels = app.buttons["Fetch models"]
    XCTAssertTrue(fetchModels.appears(within: 5))
    dragIntoView(fetchModels)
    fetchModels.tap()
    let foundStatus = app.staticTexts["2 models found."]
    XCTAssertTrue(foundStatus.appears(within: 10))

    // Pick discovered model from menu and verify host-named Guideline 5.1.2(i) consent alert.
    let modelMenu = app.buttons["polish model"]
    XCTAssertTrue(modelMenu.appears(within: 5))
    dragIntoView(modelMenu)
    modelMenu.tap()
    let qwen = app.buttons["qwen3:8b"]
    XCTAssertTrue(qwen.appears(within: 10))
    qwen.tap()

    let consentAlert = app.alerts["Send your words to localhost:11434?"]
    XCTAssertTrue(consentAlert.appears(within: 5))
    capture("01-selfhosted-consent-alert")
    consentAlert.buttons["Turn on"].tap()
    waitForPolishStatus("AI polish is on:", defaultBelow: false)

    let statusText = app.polishStatus("AI polish is on:")
    XCTAssertTrue(statusText.label.contains("localhost:11434"))
    capture("02-selfhosted-active")

    if shotPrefix.isEmpty {
      try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    // 2. Verify persistence across relaunch.
    app.launchArguments = [
      "-simulatorKeyboardReady", "YES",
      "-simulatorModelDiscovery", "YES",
    ]
    reopen(app)
    app.launchArguments = []
    app.openAIPolish()
    waitForPolishStatus("AI polish is on:", defaultBelow: false)
    XCTAssertTrue(app.polishStatus("AI polish is on:").label.contains("localhost:11434"))
    let savedModelMenu = app.buttons["polish model"]
    dragIntoView(savedModelMenu)
    XCTAssertTrue(savedModelMenu.appears(within: 10))
    XCTAssertTrue(savedModelMenu.label.contains("qwen3:8b"))

    // 3. Verify manual model entry & host change resets consent to name the new host.
    let reopenedEndpoint = app.textFields["self hosted endpoint"]
    dragIntoView(reopenedEndpoint, defaultBelow: false)
    XCTAssertTrue(reopenedEndpoint.appears(within: 10))
    reopenedEndpoint.tap()
    clearAndType("http://127.0.0.1:11434", into: reopenedEndpoint)
    let saveAfterHostChange = app.buttons["save self hosted endpoint"]
    dragIntoView(saveAfterHostChange)
    XCTAssertTrue(saveAfterHostChange.appears(within: 5))
    saveAfterHostChange.tap()

    let turnOnAgain = app.buttons["Turn on"]
    XCTAssertTrue(turnOnAgain.appears(within: 5))

    let manualField = app.textFields["self hosted model input"]
    dragIntoView(manualField)
    XCTAssertTrue(manualField.appears(within: 10))
    manualField.tap()
    clearAndType("llama3.2:latest", into: manualField)
    let useButton = app.buttons["use self hosted model"]
    dragIntoView(useButton)
    XCTAssertTrue(useButton.appears(within: 5))
    useButton.tap()

    let newHostConsent = app.alerts["Send your words to 127.0.0.1:11434?"]
    XCTAssertTrue(newHostConsent.appears(within: 5))
    newHostConsent.buttons["Turn on"].tap()
    waitForPolishStatus("AI polish is on:", defaultBelow: false)
    XCTAssertTrue(app.polishStatus("AI polish is on:").label.contains("127.0.0.1:11434"))

    // 4. Verify unreachable local endpoint surfaces Local Network guidance.
    dragIntoView(reopenedEndpoint, defaultBelow: false)
    XCTAssertTrue(reopenedEndpoint.appears(within: 10))
    reopenedEndpoint.tap()
    clearAndType("http://unreachable.local:11434", into: reopenedEndpoint)
    let saveUnreachable = app.buttons["save self hosted endpoint"]
    dragIntoView(saveUnreachable)
    XCTAssertTrue(saveUnreachable.appears(within: 5))
    saveUnreachable.tap()
    let fetchUnreachable = app.buttons["Fetch models"]
    dragIntoView(fetchUnreachable)
    XCTAssertTrue(fetchUnreachable.appears(within: 5))
    fetchUnreachable.tap()
    let localGuidance = app.staticTexts.matching(
      NSPredicate(format: "label CONTAINS %@", "Local Network")
    ).firstMatch
    dragIntoView(localGuidance)
    XCTAssertTrue(localGuidance.appears(within: 10))
    capture("03-selfhosted-local-network-guidance")

    // 5. Verify Help and privacy documents self-hosted AI polish.
    dismissKeyboardIfNeeded()
    app.openPage("Help and privacy")
    XCTAssertTrue(app.navigationBars["Help and privacy"].appears(within: 10))
    let aiPolishTopic = app.collectionViews.firstMatch.buttons["AI polish"]
    for _ in 0..<10 where !aiPolishTopic.exists {
      app.swipeUp()
    }
    XCTAssertTrue(aiPolishTopic.appears(within: 5))
    app.bringOnScreen(aiPolishTopic, named: "AI polish")
    aiPolishTopic.tap()
    let selfHostedHelpText = app.staticTexts.matching(
      NSPredicate(format: "label CONTAINS %@", "self-hosted Ollama or OpenAI-compatible server")
    ).firstMatch
    XCTAssertTrue(selfHostedHelpText.appears(within: 10))
    XCTAssertFalse(selfHostedHelpText.label.contains("Nothing goes to Envious Labs"))
    capture("04-help-ai-polish-privacy")
    if shotPrefix.isEmpty {
      try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]) {
        issue in
        issue.element == nil && issue.detailedDescription.contains("_UIButtonBarButton")
      }
    }
    app.navigationBars.firstMatch.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(app.navigationBars["Help and privacy"].appears(within: 10))
    app.navigationBars["Help and privacy"].buttons.element(boundBy: 0).tap()
  }

  func testSelfHostedScreenshotsLightDarkAndAX5() throws {
    guard shotsDirectory != nil else { return }

    addTeardownBlock { @MainActor in
      self.dismissKeyboardIfNeeded()
      self.app.openTab("Settings")
      let picker = self.app.segmentedControls["Appearance"]
      if picker.appears(within: 5) {
        self.app.bringOnScreen(picker, named: "Appearance")
        picker.buttons["System"].tap()
      }
      self.resetToOff()
    }

    try captureAppearanceWalk(darkMode: false, contentSize: nil, prefix: "light-")
    try captureAppearanceWalk(darkMode: true, contentSize: nil, prefix: "dark-")
    try captureAppearanceWalk(
      darkMode: false,
      contentSize: "UICTContentSizeCategoryAccessibilityXXXL",
      prefix: "ax5-"
    )
  }

  private func captureAppearanceWalk(
    darkMode: Bool,
    contentSize: String?,
    prefix: String
  ) throws {
    var args = [
      "-simulatorKeyboardReady", "YES",
      "-simulatorModelDiscovery", "YES",
    ]
    if let contentSize {
      args += ["-UIPreferredContentSizeCategoryName", contentSize]
    }
    app.launchArguments = args
    reopen(app)
    app.launchArguments = contentSize.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []

    app.openTab("Settings")
    let picker = app.segmentedControls["Appearance"]
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    let targetButton = picker.buttons[darkMode ? "Dark" : "Light"]
    targetButton.tap()
    let selectedPredicate = NSPredicate { _, _ in
      MainActor.assumeIsolated { targetButton.isSelected }
    }
    let selectedExpectation = XCTNSPredicateExpectation(predicate: selectedPredicate, object: nil)
    // deadline-fallback: the signal is the segment selection state, polled by XCTest
    _ = XCTWaiter.wait(for: [selectedExpectation], timeout: 10)
    XCTAssertTrue(targetButton.isSelected)

    app.openAIPolish()
    resetToOff()

    let selfHostedRow = app.buttons["Self-hosted"]
    dragIntoView(selfHostedRow, defaultBelow: false)
    XCTAssertTrue(selfHostedRow.appears(within: 10))
    selfHostedRow.tap()

    let endpointField = app.textFields["self hosted endpoint"]
    dragIntoView(endpointField)
    XCTAssertTrue(endpointField.appears(within: 10))
    endpointField.tap()
    clearAndType("http://localhost:11434", into: endpointField)

    let saveAddress = app.buttons["save self hosted endpoint"]
    if saveAddress.appears(within: 2) {
      dragIntoView(saveAddress)
      saveAddress.tap()
    } else {
      dismissKeyboardIfNeeded()
    }

    let fetchModels = app.buttons["Fetch models"]
    dragIntoView(fetchModels)
    fetchModels.tap()
    let foundStatus = app.staticTexts["2 models found."]
    XCTAssertTrue(foundStatus.appears(within: 10))
    dragIntoView(foundStatus)
    dragIntoView(selfHostedRow, defaultBelow: false)
    capture("\(prefix)01-selfhosted-form")
    dragIntoView(app.buttons["use self hosted model"])
    capture("\(prefix)02-selfhosted-controls")
    try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
  }

  private func waitForPolishStatus(_ beginning: String, defaultBelow: Bool = true) {
    let status = app.polishStatus(beginning)
    if !status.appears(within: 2) {
      dragIntoView(status, defaultBelow: defaultBelow)
    }
    XCTAssertTrue(status.appears(within: 30), beginning)
  }

  private func dismissKeyboardIfNeeded() {
    if app.keyboards.firstMatch.exists {
      let returnKey = app.keyboards.buttons["Return"]
      if returnKey.exists {
        returnKey.tap()
      } else {
        app.typeText("\n")
      }
    }
  }

  private func resetToOff() {
    dismissKeyboardIfNeeded()
    app.openAIPolish()
    let off = app.buttons["Off"]
    dragIntoView(off)
    if off.appears(within: 5) {
      off.tap()
      let status = app.polishStatus("AI polish is off")
      if !status.appears(within: 2) {
        dragIntoView(status, defaultBelow: false)
      }
      if !status.exists {
        dragIntoView(status, defaultBelow: true)
      }
      XCTAssertTrue(status.appears(within: 30), "AI polish is off")
    }
  }

  private func clearAndType(_ text: String, into field: XCUIElement) {
    if let existing = field.value as? String, !existing.isEmpty,
      existing != field.placeholderValue
    {
      if existing == text { return }
      field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
      let deleteString = String(
        repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count + 4)
      field.typeText(deleteString)
    }
    field.typeText(text)
  }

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
