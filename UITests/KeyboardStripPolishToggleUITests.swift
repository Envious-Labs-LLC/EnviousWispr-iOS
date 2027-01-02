import XCTest

@MainActor final class KeyboardStripPolishToggleUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEH4_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func test1PolishToggleRendersTogglesAndRespectsOffStateAcrossAppearances() throws {
    ensureKeyboardReadyWithFullAccess()

    // 1. Configure OpenAI cloud polish so AI polish is active for the keyboard too.
    app.launchArguments = [
      "-firstRun", "finished",
      "-simulatorSpeech", "Raw keyboard take without cloud polish.",
    ]
    reopen(app)
    app.launchArguments = []
    configureOpenAIForPolish()

    // 2. Open Practice with EnviousWispr keyboard in Light mode.
    app.openTab("Settings")
    showOurKeyboardInPractice()
    app.buttons["Start dictation"].tap()
    XCTAssertTrue(app.staticTexts["Listening"].appears(within: 15), app.debugDescription)

    let toggle = app.buttons["polishToggle"]
    XCTAssertTrue(toggle.appears(within: 5), app.debugDescription)
    XCTAssertEqual(toggle.label, "AI polish")
    XCTAssertEqual(toggle.value as? String, "On")
    XCTAssertGreaterThanOrEqual(toggle.frame.width, 44)
    XCTAssertGreaterThanOrEqual(toggle.frame.height, 38)

    let cancel = app.buttons["Cancel dictation"]
    let mic = app.buttons["Finish dictation"]
    XCTAssertTrue(cancel.exists)
    XCTAssertTrue(mic.exists)
    XCTAssertFalse(toggle.frame.intersects(cancel.frame))
    XCTAssertFalse(toggle.frame.intersects(mic.frame))
    capture("strip-polish-on-light")

    // Toggle Off -> On -> Off.
    toggle.tap()
    eventually("polish toggle switches to Off") { (toggle.value as? String) == "Off" }
    capture("strip-polish-off-light")

    toggle.tap()
    eventually("polish toggle switches back to On") { (toggle.value as? String) == "On" }

    // Cancel and switch to Dark mode, then verify Dark mode rendering & layout.
    cancel.tap()
    XCTAssertTrue(app.buttons["Start dictation"].appears(within: 5))
    returnToSettingsFromPractice()
    setAppearance("Dark")
    showOurKeyboardInPractice()
    app.buttons["Start dictation"].tap()
    XCTAssertTrue(app.staticTexts["Listening"].appears(within: 15))
    XCTAssertTrue(toggle.appears(within: 5))
    XCTAssertEqual(toggle.value as? String, "On")
    XCTAssertGreaterThanOrEqual(toggle.frame.width, 44)
    XCTAssertFalse(toggle.frame.intersects(cancel.frame))
    XCTAssertFalse(toggle.frame.intersects(mic.frame))
    capture("strip-polish-on-dark")

    toggle.tap()
    eventually("polish toggle switches to Off in Dark mode") {
      (toggle.value as? String) == "Off"
    }
    capture("strip-polish-off-dark")

    // Finish this raw take and verify it delivers cleanly without polish failure notice.
    mic.tap()
    eventually("raw take inserts into practice field") {
      self.practiceValue.contains("Raw keyboard take without cloud polish.")
    }
    XCTAssertFalse(
      app.staticTexts.matching(
        NSPredicate(format: "label BEGINSWITH %@", "Typed without AI polish")
      ).firstMatch.exists)

    // Restore System appearance and clean up OpenAI setup for negative control.
    returnToSettingsFromPractice()
    setAppearance("System")
    removeOpenAIPolish()

    // 3. Negative control: with AI polish Off, polishToggle must not appear during recording.
    app.openTab("Settings")
    showOurKeyboardInPractice()
    app.buttons["Start dictation"].tap()
    XCTAssertTrue(app.staticTexts["Listening"].appears(within: 15))
    XCTAssertFalse(toggle.exists)
    app.buttons["Cancel dictation"].tap()
    XCTAssertTrue(app.buttons["Start dictation"].appears(within: 5))
  }

  private var practiceValue: String {
    app.descendants(matching: .any)["practice"].value as? String ?? ""
  }

  private func configureOpenAIForPolish() {
    app.openAIPolish()
    dragIntoView(app.buttons["OpenAI"])
    app.buttons["OpenAI"].tap()

    let remove = app.buttons["Remove key"]
    if !remove.appears(within: 2) {
      let field = app.secureTextFields["Paste your OpenAI API key"]
      XCTAssertTrue(field.appears(within: 10), app.debugDescription)
      dragIntoView(field)
      field.tap()
      field.typeText("sk-openai-strip-test-key")
      let save = app.buttons["Save key"]
      dragIntoView(save)
      save.tap()
    }

    let modelPicker = app.buttons["polish model"]
    XCTAssertTrue(modelPicker.appears(within: 15), app.debugDescription)
    dragIntoView(modelPicker)
    modelPicker.tap()
    let modelChoice = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "GPT-"))
      .firstMatch
    XCTAssertTrue(modelChoice.appears(within: 10), app.debugDescription)
    modelChoice.tap()

    let consent = app.alerts["Send your words to OpenAI?"]
    if consent.appears(within: 5) {
      consent.buttons["Turn on"].tap()
    }
    app.waitForPolishStatus("AI polish is on:")
  }

  private func removeOpenAIPolish() {
    app.openAIPolish()
    let openAI = app.buttons["OpenAI"]
    dragIntoView(openAI, defaultBelow: false)
    openAI.tap()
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

  private func setAppearance(_ mode: String) {
    let picker = app.segmentedControls["Appearance"]
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    picker.buttons[mode].tap()
    eventually("\(mode) segment selected") { picker.buttons[mode].isSelected }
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
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: isBelow ? 0.42 : 0.22))
        .press(
          forDuration: 0.05,
          thenDragTo: app.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: isBelow ? 0.22 : 0.42)),
          withVelocity: .default, thenHoldForDuration: 0.1)
    }
  }

  private func ensureKeyboardReadyWithFullAccess() {
    let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    app.launchArguments = ["-simulatorFirstRun", "pending"]
    reopen(app, showingFirstRun: true)
    app.launchArguments = []
    if app.buttons["Continue"].appears(within: 5) {
      app.buttons["Continue"].tap()
      let allow = springboard.alerts.buttons["Allow"].firstMatch
      if allow.appears(within: 10) {
        for _ in 0..<4 where allow.exists {
          allow.tap()
        }
        eventually("microphone alert dismissed") { !allow.exists }
      }
    }
    settings.terminate()
    let row = settings.buttons["Keyboards"]
    for _ in 0..<3 {
      app.activate()
      if app.buttons["Start dictation"].exists { app.buttons["Next keyboard"].firstMatch.tap() }
      if app.buttons["Not in the list?"].appears(within: 2) {
        app.buttons["Not in the list?"].tap()
      }
      if app.buttons["Open Settings"].firstMatch.appears(within: 10) {
        app.buttons["Open Settings"].firstMatch.tap()
      }
      if settings.cells.firstMatch.appears(within: 15) {
        for _ in 0..<6 where !(row.exists && row.isHittable) {
          settings.swipeUp()
        }
        if row.exists { break }
      }
    }
    XCTAssertTrue(row.exists)
    if !row.isHittable { settings.swipeUp() }
    row.tap()
    let keyboard = settings.switches["EnviousWispr"]
    XCTAssertTrue(keyboard.appears(within: 10))
    if !keyboard.isHittable { settings.swipeUp() }
    let access = settings.switches["Allow Full Access"]
    for _ in 0..<3 {
      if (keyboard.value as? String) == "0" {
        keyboard.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
      }
      if access.appears(within: 15) { break }
    }
    XCTAssertTrue(access.exists)
    if (access.value as? String) == "0" {
      access.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
      let allow = settings.alerts.buttons["Allow"].firstMatch
      if allow.appears(within: 10) { allow.tap() }
    }
    eventually("Full Access enabled") { (access.value as? String) != "0" }
    settings.terminate()
    reopen(app)
  }

  private func showOurKeyboardInPractice() {
    app.openPage("Typing")
    let practice = app.descendants(matching: .any)["practice"]
    XCTAssertTrue(practice.appears(within: 10))
    let next = app.buttons["Next keyboard"]
    let dictation = app.buttons["Start dictation"]
    let either = app.buttons.matching(
      NSPredicate(format: "label IN %@", ["Next keyboard", "Start dictation"])
    ).firstMatch
    let opener = KeyboardOpening(for: practice)
    opener.open(until: either)
    let choice = app.tables.staticTexts["EnviousWispr"]
    let tip = app.buttons["Continue"]
    for _ in 0..<8 {
      if dictation.appears(within: 8) { break }
      opener.restore(until: either)
      if !next.appears(within: 8) { opener.restore(until: next) }
      XCTAssertTrue(next.exists, app.debugDescription)
      next.press(forDuration: 1.5)
      if choice.appears(within: 5) { choice.tap() } else if tip.exists { tip.tap() }
    }
    XCTAssertTrue(dictation.appears(within: 10), app.debugDescription)
    XCTAssertTrue(app.keys["Space"].appears(within: 10), app.debugDescription)
  }

  private func returnToSettingsFromPractice() {
    let back = app.navigationBars["Typing"].buttons.element(boundBy: 0)
    if back.exists { back.tap() }
  }

  private func capture(_ name: String) {
    let shot = XCUIScreen.main.screenshot()
    let attachment = XCTAttachment(screenshot: shot)
    attachment.name = "\(shotPrefix)\(name)"
    attachment.lifetime = .keepAlways
    add(attachment)
    guard let shotsDirectory else { return }
    let folder = URL(fileURLWithPath: shotsDirectory, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(shotPrefix)\(name).png")
    try? shot.pngRepresentation.write(to: file)
  }

  private func eventually(
    _ what: String, _ condition: @escaping @MainActor () -> Bool
  ) {
    if condition() { return }
    let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { condition() } }
    let holds = XCTNSPredicateExpectation(predicate: predicate, object: nil)
    // deadline-fallback: the signal is the condition itself, polled by XCTest.
    let result = XCTWaiter.wait(for: [holds], timeout: 15)
    XCTAssertTrue(
      result == .completed || condition(), "Never happened: \(what)\n\(app.debugDescription)")
  }
}
