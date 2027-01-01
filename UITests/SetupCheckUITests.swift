import XCTest

@MainActor final class SetupCheckUITests: XCTestCase {
  private let app = XCUIApplication()
  private let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
  private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEG6_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  private var isPictureOnlyRun: Bool {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_PICTURES_ONLY"] == "1"
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func test1SetupCheckCardsUnreadableKeychainAndAppearances() throws {
    app.launchArguments = [
      "-simulatorKeyboardReady", "NO",
      "-simulatorSetupUnreadableKeychain", "YES",
    ]
    reopen(app)
    app.launchArguments = []

    openCheckSetup()

    let micStatus = app.staticTexts["setup.microphone.status"]
    let keyboardStatus = app.staticTexts["setup.keyboard.status"]
    let languageStatus = app.staticTexts["setup.language.status"]
    let polishStatus = app.staticTexts["setup.polish.status"]

    XCTAssertTrue(micStatus.appears(within: 10))
    XCTAssertTrue(keyboardStatus.appears(within: 10))
    XCTAssertTrue(languageStatus.appears(within: 10))
    XCTAssertTrue(polishStatus.appears(within: 10))

    XCTAssertEqual(keyboardStatus.label, "Not used yet")
    XCTAssertTrue(app.buttons["setup.keyboard.settings"].appears(within: 5))
    let practice = app.descendants(matching: .any)["practice"]
    XCTAssertTrue(practice.appears(within: 5))

    eventually("Speech language finishes initial read") {
      languageStatus.exists && languageStatus.label != "Checking..."
    }
    XCTAssertTrue(
      languageStatus.label.hasPrefix("Ready ("),
      "Unexpected language status before/after read: \(languageStatus.label)")
    XCTAssertFalse(languageStatus.label.contains("Needs download"))

    XCTAssertEqual(
      polishStatus.label,
      "Keychain unavailable. Unlock iPhone and refresh.")
    XCTAssertFalse(app.staticTexts["Needs API key"].exists)

    let polishRefresh = app.buttons["setup.polish.refresh"]
    app.bringOnScreen(polishRefresh, named: "Refresh")
    XCTAssertTrue(polishRefresh.appears(within: 5))
    capture("light-unreadable-bottom")

    app.bringOnScreen(micStatus, named: "Microphone")
    capture("light-unreadable-top")

    if !isPictureOnlyRun {
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
      polishRefresh.tap()
      XCTAssertEqual(
        polishStatus.label,
        "Keychain unavailable. Unlock iPhone and refresh.")
      XCTAssertFalse(app.staticTexts["Needs API key"].exists)
    }

    // Verify Dark appearance rendering, then restore System.
    setAppearance("Dark")
    app.launchArguments = [
      "-simulatorKeyboardReady", "NO",
      "-simulatorSetupUnreadableKeychain", "YES",
    ]
    reopen(app)
    app.launchArguments = []

    openCheckSetup()
    XCTAssertTrue(polishStatus.appears(within: 10))
    XCTAssertEqual(
      polishStatus.label,
      "Keychain unavailable. Unlock iPhone and refresh.")
    app.bringOnScreen(micStatus, named: "Microphone")
    capture("dark-unreadable-top")
    app.bringOnScreen(polishRefresh, named: "Refresh")
    capture("dark-unreadable-bottom")

    if !isPictureOnlyRun {
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    setAppearance("System")
  }

  func test2Accessibility5LayoutAndOffPolishState() throws {
    app.launchArguments = [
      "-simulatorKeyboardReady", "YES",
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    reopen(app)
    app.launchArguments = []

    openCheckSetup()

    let micStatus = app.staticTexts["setup.microphone.status"]
    let keyboardStatus = app.staticTexts["setup.keyboard.status"]
    let languageStatus = app.staticTexts["setup.language.status"]
    let polishStatus = app.staticTexts["setup.polish.status"]

    XCTAssertTrue(micStatus.appears(within: 10))
    XCTAssertEqual(keyboardStatus.label, "Used before")
    XCTAssertTrue(app.buttons["setup.keyboard.settings"].appears(within: 5))

    app.bringOnScreen(micStatus, named: "Microphone")
    capture("ax5-top")

    eventually("Speech language finishes read at AX5") {
      languageStatus.exists && languageStatus.label.hasPrefix("Ready (")
    }

    app.bringOnScreen(polishStatus, named: "AI polish")
    eventually("AI polish finishes Keychain check at AX5") {
      polishStatus.exists && polishStatus.label != "Checking..."
    }
    XCTAssertTrue(
      polishStatus.label == "Off (using on-device cleanup)"
        || polishStatus.label == "Off (key saved)",
      "Unexpected AI polish status: \(polishStatus.label)")
    let tabBarTop = app.tabBars.firstMatch.frame.minY
    if polishStatus.frame.maxY > tabBarTop - 24 {
      app.swipeUp()
    }
    capture("ax5-bottom")

    if !isPictureOnlyRun {
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }
  }

  func test3LiveKeyboardReadinessAndActions() throws {
    app.launchArguments = ["-simulatorResetKeyboardSetup", "YES"]
    reopen(app)
    app.launchArguments = []

    openCheckSetup()

    let micStatus = app.staticTexts["setup.microphone.status"]
    let keyboardStatus = app.staticTexts["setup.keyboard.status"]
    let polishStatus = app.staticTexts["setup.polish.status"]

    XCTAssertTrue(micStatus.appears(within: 10))
    XCTAssertEqual(keyboardStatus.label, "Not used yet")

    let allowMic = app.buttons["setup.microphone.allow"]
    if allowMic.appears(within: 2) {
      allowMic.tap()
      let allowAlert = springboard.alerts.buttons["Allow"].firstMatch
      if allowAlert.appears(within: 10) {
        for _ in 0..<4 where allowAlert.exists {
          allowAlert.tap()
        }
        eventually("microphone alert dismissed") { !allowAlert.exists }
      }
      eventually("Microphone card updates live to Allowed") {
        micStatus.exists && micStatus.label == "Allowed"
      }
    }

    ensureOurKeyboardOpensInInlinePractice()

    eventually("Keyboard card updates live to Used before") {
      keyboardStatus.exists && keyboardStatus.label == "Used before"
    }
    // Honest past-use state preserves the Open Settings recovery action.
    XCTAssertTrue(app.buttons["setup.keyboard.settings"].appears(within: 5))

    // Dismiss the keyboard via Refresh (which clears focus) so all 4 cards are unobstructed.
    app.buttons["setup.refresh"].tap()
    eventually("keyboard dismissed before screenshot") {
      !self.app.keyboards.firstMatch.exists
        && !self.app.buttons["Start dictation"].exists
    }
    eventually("AI polish settled") {
      polishStatus.exists && polishStatus.label != "Checking..."
    }
    app.bringOnScreen(micStatus, named: "Microphone")
    capture("light-ready-top")
    app.bringOnScreen(polishStatus, named: "AI polish")
    capture("light-ready-bottom")
  }

  func test4DelayedSpeechReadShowsCheckingThenReady() throws {
    app.launchArguments = [
      "-simulatorFirstRun", "pending",
      "-simulatorAnswerAfter", "12",
    ]
    reopen(app, showingFirstRun: true)
    app.launchArguments = []

    let help = app.buttons["Help"]
    XCTAssertTrue(help.appears(within: 10))
    help.tap()
    XCTAssertTrue(app.navigationBars["Help and privacy"].appears(within: 10))

    let checkSetup = app.buttons["Check setup"]
    XCTAssertTrue(checkSetup.appears(within: 5))
    checkSetup.tap()
    XCTAssertTrue(app.navigationBars["Check setup"].appears(within: 10))

    let languageStatus = app.staticTexts["setup.language.status"]
    XCTAssertTrue(languageStatus.appears(within: 5))
    XCTAssertEqual(languageStatus.label, "Checking...")
    XCTAssertFalse(
      app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Needs download"))
        .firstMatch.exists)

    eventually("Speech language transitions from Checking... to Ready", timeout: 25) {
      languageStatus.exists && languageStatus.label.hasPrefix("Ready (")
    }
  }

  private func openCheckSetup() {
    app.openPage("Help and privacy")
    XCTAssertTrue(app.navigationBars["Help and privacy"].appears(within: 10))
    let row = app.buttons["Check setup"]
    XCTAssertTrue(row.appears(within: 10))
    app.bringOnScreen(row, named: "Check setup")
    row.tap()
    XCTAssertTrue(app.navigationBars["Check setup"].appears(within: 10))
  }

  private func setAppearance(_ segment: String) {
    app.openTab("Settings")
    let picker = app.segmentedControls["Appearance"]
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    let button = picker.buttons[segment]
    XCTAssertTrue(button.appears(within: 5))
    button.tap()
    eventually("\(segment) appearance selected") { button.isSelected }
  }

  private func ensureOurKeyboardOpensInInlinePractice() {
    let practice = app.descendants(matching: .any)["practice"]
    app.bringOnScreen(practice, named: "Try keyboard")
    XCTAssertTrue(practice.appears(within: 10))

    // Verify tapping near the outer edge of the 44pt PracticeField container focuses it.
    practice.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
      .withOffset(CGVector(dx: 0, dy: 16))
      .tap()
    eventually("tapping near PracticeField edge focuses field") {
      (practice.value(forKey: "hasKeyboardFocus") as? Bool) == true
    }

    let next = app.buttons["Next keyboard"]
    let dictation = app.buttons["Start dictation"]
    let either = app.buttons.matching(
      NSPredicate(format: "label IN %@", ["Emoji", "Next keyboard", "Start dictation"])
    ).firstMatch
    let opener = KeyboardOpening(for: practice)
    opener.open(until: either)

    if dictation.appears(within: 2) { return }

    let choice = app.tables.staticTexts["EnviousWispr"]
    let tip = app.buttons["Continue"]
    if next.appears(within: 2) {
      next.press(forDuration: 1.5)
      if choice.appears(within: 3) {
        choice.tap()
        if dictation.appears(within: 5) { return }
      } else if tip.exists {
        tip.tap()
      }
    }

    // Keyboard is not enabled in iOS Settings yet: tap Open Settings on the Keyboard card.
    settings.terminate()
    let openSettings = app.buttons["setup.keyboard.settings"]
    if !openSettings.isHittable, app.keyboards.firstMatch.exists {
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.22))
        .press(
          forDuration: 0.05,
          thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)),
          withVelocity: .default, thenHoldForDuration: 0.1)
    }
    app.bringOnScreen(openSettings, named: "Open Settings")
    XCTAssertTrue(openSettings.appears(within: 5))
    openSettings.tap()

    let keyboardsRow = settings.buttons["Keyboards"]
    XCTAssertTrue(settings.cells.firstMatch.appears(within: 15))
    for _ in 0..<6 where !(keyboardsRow.exists && keyboardsRow.isHittable) {
      settings.swipeUp()
    }
    XCTAssertTrue(keyboardsRow.appears(within: 5))
    keyboardsRow.tap()

    let keyboardSwitch = settings.switches["EnviousWispr"]
    XCTAssertTrue(keyboardSwitch.appears(within: 10))
    if !keyboardSwitch.isHittable { settings.swipeUp() }
    let fullAccess = settings.switches["Allow Full Access"]
    for _ in 0..<3 {
      if (keyboardSwitch.value as? String) == "0" {
        keyboardSwitch.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
      }
      if fullAccess.appears(within: 10) { break }
    }
    XCTAssertTrue(fullAccess.exists)
    if (fullAccess.value as? String) == "0" {
      fullAccess.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
      let allow = settings.alerts.buttons["Allow"].firstMatch
      XCTAssertTrue(allow.appears(within: 10))
      allow.tap()
    }
    eventually("Allow Full Access is on") { (fullAccess.value as? String) != "0" }
    settings.terminate()

    // iOS can restart the app after keyboard permissions change in Settings; relaunch with
    // KeyboardSetup still reset so we verify the live Announcement.keyboardChanged transition
    // inside SetupCheckView when EnviousWispr keyboard opens in the inline PracticeField.
    app.launchArguments = ["-simulatorResetKeyboardSetup", "YES"]
    reopen(app)
    app.launchArguments = []
    openCheckSetup()
    XCTAssertEqual(app.staticTexts["setup.keyboard.status"].label, "Not used yet")
    app.bringOnScreen(practice, named: "Try keyboard")

    let secondOpener = KeyboardOpening(for: practice)
    secondOpener.open(until: either)
    for _ in 0..<8 {
      if dictation.appears(within: 8) { break }
      secondOpener.restore(until: either)
      if !next.appears(within: 8) { secondOpener.restore(until: next) }
      XCTAssertTrue(next.exists, app.debugDescription)
      next.press(forDuration: 1.5)
      if choice.appears(within: 5) { choice.tap() } else if tip.exists { tip.tap() }
    }
    XCTAssertTrue(dictation.appears(within: 10), app.debugDescription)
  }

  private func eventually(
    _ what: String,
    timeout: TimeInterval = 15,
    _ condition: @escaping @MainActor () -> Bool
  ) {
    if condition() { return }
    let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { condition() } }
    let holds = XCTNSPredicateExpectation(predicate: predicate, object: nil)
    // deadline-fallback: the signal is the condition itself, polled by XCTest
    let result = XCTWaiter.wait(for: [holds], timeout: timeout)
    XCTAssertTrue(
      result == .completed || condition(), "Never happened: \(what)\n\(app.debugDescription)")
  }

  private func capture(_ name: String) {
    guard let shotsDirectory else { return }
    let folder = URL(fileURLWithPath: shotsDirectory, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(shotPrefix)\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
  }
}
