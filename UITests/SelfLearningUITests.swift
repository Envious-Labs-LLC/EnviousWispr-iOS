import XCTest

@MainActor final class SelfLearningUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_M6_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func test1SettingsCardTogglePersistenceAndAppearance() throws {
    reopen(app)
    app.openTab("Settings")

    let card = app.buttons["Words it learns"]
    XCTAssertTrue(card.appears(within: 10))
    app.bringOnScreen(card, named: "Words it learns")
    capture("\(shotPrefix)settings-light")
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    card.tap()
    XCTAssertTrue(app.navigationBars["Words it learns"].appears(within: 10))

    let toggle = app.switches["Learn words I fix"]
    XCTAssertTrue(toggle.appears(within: 10))
    XCTAssertEqual(toggle.value as? String, "1")

    let resetButton = app.buttons["Reset learned blocks"]
    XCTAssertTrue(resetButton.appears(within: 10))
    XCTAssertFalse(resetButton.isEnabled)

    capture("\(shotPrefix)self-learning-light")
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    toggleSwitch(toggle, to: "0")
    XCTAssertEqual(toggle.value as? String, "0")

    reopen(app)
    app.openPage("Words it learns")
    XCTAssertTrue(toggle.appears(within: 10))
    XCTAssertEqual(toggle.value as? String, "0")

    toggleSwitch(toggle, to: "1")
    XCTAssertEqual(toggle.value as? String, "1")

    // Capture Dark mode appearance for both Settings card and SelfLearningView.
    app.navigationBars.buttons.element(boundBy: 0).tap()
    let picker = app.segmentedControls["Appearance"]
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    picker.buttons["Dark"].tap()
    eventually("Dark segment selected") { picker.buttons["Dark"].isSelected }

    app.bringOnScreen(card, named: "Words it learns")
    capture("\(shotPrefix)settings-dark")
    card.tap()
    XCTAssertTrue(app.navigationBars["Words it learns"].appears(within: 10))
    capture("\(shotPrefix)self-learning-dark")
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    // Restore System appearance.
    app.navigationBars.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    picker.buttons["System"].tap()
    eventually("System segment selected") { picker.buttons["System"].isSelected }
  }

  func test2KeyboardLearningToggleAndResetLearnedBlocks() throws {
    ensureKeyboardReadyWithFullAccess()

    // Dictate, correct sarab -> Saurabh, and tap Undo twice so the fix becomes blocked.
    for attempt in 1...2 {
      app.launchArguments = [
        "-firstRun", "finished",
        "-simulatorSpeech", "Ask sarab.",
      ]
      reopen(app)
      app.launchArguments = []
      showOurKeyboardInPractice()

      dictateNextPhraseAndCorrect(
        expectedSuffix: "sarab.",
        heardLength: 6,
        replacement: "Saurabh "
      )
      let learnedPill = app.staticTexts.matching(
        NSPredicate(format: "label CONTAINS[c] %@", "added to dictionary")
      ).firstMatch
      XCTAssertTrue(
        learnedPill.appears(within: 12),
        "Expected learned pill on attempt \(attempt)\n\(app.debugDescription)")
      let undo = app.buttons["Undo"]
      XCTAssertTrue(undo.appears(within: 5))
      undo.tap()
      eventually("Undo completed on attempt \(attempt)") { !undo.exists }
    }

    // Verify Reset learned blocks is now enabled, shows confirmation, and clears blocks.
    returnToSettingsFromPractice()
    app.openPage("Words it learns")
    let resetButton = app.buttons["Reset learned blocks"]
    scrollToElement(resetButton)
    eventually("Reset learned blocks enabled") { resetButton.isEnabled }
    resetButton.tap()

    let alert = app.alerts["Reset learned blocks?"]
    XCTAssertTrue(alert.appears(within: 5))
    capture("\(shotPrefix)reset-confirm")

    let confirmAction = alert.buttons["Confirm reset learned blocks"].firstMatch
    XCTAssertTrue(confirmAction.appears(within: 5))
    confirmAction.tap()

    XCTAssertTrue(
      app.staticTexts["Learned blocks reset. Your dictionary words were kept."].appears(within: 10))
    eventually("Reset learned blocks disabled after clear") { !resetButton.isEnabled }

    // Turn Learn words I fix OFF and confirm keyboard does not learn or show pill.
    let toggle = app.switches["Learn words I fix"]
    XCTAssertTrue(toggle.appears(within: 5))
    toggleSwitch(toggle, to: "0")
    XCTAssertEqual(toggle.value as? String, "0")

    app.launchArguments = [
      "-firstRun", "finished",
      "-simulatorSpeech", "Ask prianka.",
    ]
    reopen(app)
    app.launchArguments = []
    showOurKeyboardInPractice()
    dictateNextPhraseAndCorrect(
      expectedSuffix: "prianka.",
      heardLength: 8,
      replacement: "Priyanka "
    )

    let practice = app.descendants(matching: .any)["practice"]
    eventually("corrected text Ask Priyanka is in practice") {
      (practice.value as? String ?? "").contains("Ask Priyanka")
    }

    let noPill = app.staticTexts.matching(
      NSPredicate(
        format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@",
        "added to dictionary", "updated in dictionary")
    ).firstMatch
    // deadline-fallback: waits past KeyboardLearning's pause window to prove no pill appears.
    XCTAssertFalse(noPill.waitForExistence(timeout: 4))

    // Leave the field to trigger final finish()/save(), then confirm Dictionary has no Priyanka.
    returnToSettingsFromPractice()
    app.openDictionary()
    XCTAssertFalse(app.buttons["Priyanka"].appears(within: 3))

    // Restore toggle back to ON.
    app.openPage("Words it learns")
    XCTAssertTrue(toggle.appears(within: 10))
    toggleSwitch(toggle, to: "1")
    XCTAssertEqual(toggle.value as? String, "1")
  }

  func test3Accessibility5Layout() throws {
    app.launchArguments += [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    reopen(app)
    app.openTab("Settings")

    let card = app.buttons["Words it learns"]
    XCTAssertTrue(card.appears(within: 10))
    app.bringOnScreen(card, named: "Words it learns")
    capture("\(shotPrefix)ax5-settings")
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    card.tap()
    XCTAssertTrue(app.navigationBars["Words it learns"].appears(within: 10))

    let toggle = app.switches["Learn words I fix"]
    XCTAssertTrue(toggle.appears(within: 10))
    let resetButton = app.buttons["Reset learned blocks"]
    scrollToElement(resetButton)

    capture("\(shotPrefix)ax5-self-learning")
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
  }

  private func toggleSwitch(_ toggle: XCUIElement, to expectedValue: String) {
    if (toggle.value as? String) == expectedValue { return }
    // On normal text sizes SwiftUI Form rows span the full width; tap near the switch control.
    toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    if (toggle.value as? String) != expectedValue {
      toggle.tap()
    }
    eventually("toggle value becomes \(expectedValue)") {
      (toggle.value as? String) == expectedValue
    }
  }

  private func dictateNextPhraseAndCorrect(
    expectedSuffix: String,
    heardLength: Int,
    replacement: String
  ) {
    let practice = app.descendants(matching: .any)["practice"]
    let startMic = app.buttons["Start dictation"]
    XCTAssertTrue(startMic.appears(within: 10))
    startMic.tap()
    // deadline-fallback: wait for SimulatorSpeech session to enter Listening.
    XCTAssertTrue(app.staticTexts["Listening"].waitForExistence(timeout: 15))
    app.buttons["Finish dictation"].tap()
    eventually("dictated text contains \(expectedSuffix)") {
      (practice.value as? String ?? "").contains(expectedSuffix)
    }
    XCTAssertTrue(startMic.appears(within: 15))

    for _ in 0..<heardLength {
      app.keys["Delete"].tap()
    }
    for char in replacement {
      if char == " " {
        app.keys["Space"].tap()
      } else {
        let key = String(char)
        if key.first?.isUppercase == true && !app.keys[key].exists {
          if app.keys["Shift"].exists {
            app.keys["Shift"].tap()
          }
        }
        if app.keys[key].exists {
          app.keys[key].tap()
        } else {
          app.keys[key.lowercased()].tap()
        }
      }
    }
  }

  private func scrollToElement(_ element: XCUIElement, maxSwipes: Int = 6) {
    for _ in 0..<maxSwipes {
      if element.exists && element.isHittable { return }
      app.swipeUp()
    }
    XCTAssertTrue(
      element.exists && element.isHittable, "Element not reachable after scrolling: \(element)")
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
    guard let shotsDirectory else { return }
    let folder = URL(fileURLWithPath: shotsDirectory, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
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
