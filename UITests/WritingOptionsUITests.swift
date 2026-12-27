import XCTest

/// Verifies the Cleanup switches under AI polish and Casual-mode consecutive microphone dictation
/// join + Undo in the live keyboard.
@MainActor final class WritingOptionsUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WRITING_OPTIONS_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  private var isPictureOnlyRun: Bool {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_WRITING_OPTIONS_PICTURES_ONLY"] == "1"
  }

  override func setUp() async throws {
    continueAfterFailure = false
    reopen(app)
  }

  func testCleanupSectionAndCasualJoin() throws {
    // 1. Open AI polish as a person reaches it and scroll CleanupSection into view.
    app.openAIPolish()
    let cleanupSwitch = app.switches["Clean up my words"]
    let emojiSwitch = app.switches["Spoken emoji"]
    let punctSwitch = app.switches["Spoken punctuation"]
    let casualSwitch = app.switches["Casual mode"]

    XCTAssertTrue(scrollUntilExists(cleanupSwitch))
    XCTAssertTrue(scrollUntilExists(emojiSwitch))
    if shotPrefix == "ax5-" {
      capture("cleanup-section-top")
    }
    XCTAssertTrue(scrollUntilExists(punctSwitch))
    XCTAssertTrue(scrollUntilExists(casualSwitch))

    if shotPrefix == "ax5-" {
      // Nudge past the floating tab bar so Casual mode's note and switch sit unobstructed.
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        .press(
          forDuration: 0.05,
          thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)),
          withVelocity: .default, thenHoldForDuration: 0.1)
      capture("cleanup-section-bottom")
    } else {
      capture("cleanup-section-top")
    }

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    if isPictureOnlyRun {
      return
    }

    addTeardownBlock { @MainActor in
      self.app.launchArguments = ["-simulatorSpeech", ""]
    }

    // Verify expected default states and American wording.
    XCTAssertEqual(cleanupSwitch.value as? String, "1")
    XCTAssertEqual(emojiSwitch.value as? String, "1")
    XCTAssertEqual(punctSwitch.value as? String, "0")
    XCTAssertEqual(casualSwitch.value as? String, "0")
    XCTAssertFalse(
      app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "full stop"))
        .firstMatch.exists
    )

    // 2. Enable Casual mode in the UI, ensure keyboard is active, then dictate twice in same field.
    setSwitch(casualSwitch, to: true)
    ensureKeyboardReadyAndOpenPractice()

    app.launchArguments = [
      "-firstRun", "finished",
      "-simulatorSpeech", "See you soon.|||Bring the keys.",
    ]
    reopen(app)
    app.launchArguments = []
    showOurKeyboardInPractice()

    if app.buttons["Dismiss"].appears(within: 1) {
      app.buttons["Dismiss"].tap()
    }

    let practice = app.descendants(matching: .any)["practice"]
    let startMic = app.buttons["Start dictation"]
    XCTAssertTrue(startMic.appears(within: 10))
    startMic.tap()
    XCTAssertTrue(app.staticTexts["Listening"].waitForExistence(timeout: 15))
    app.buttons["Finish dictation"].tap()
    waitUntil("first Casual dictation leaves off period") {
      (practice.value as? String ?? "") == "See you soon"
    }

    // Second consecutive microphone tap preserves the pending period and joins cleanly.
    XCTAssertTrue(startMic.appears(within: 10))
    startMic.tap()
    XCTAssertTrue(app.staticTexts["Listening"].waitForExistence(timeout: 15))
    app.buttons["Finish dictation"].tap()
    waitUntil("second Casual dictation restores period before next sentence") {
      (practice.value as? String ?? "") == "See you soon. Bring the keys"
    }

    // Undo removes the second dictation along with its restored period.
    let undo = app.buttons["Undo dictation"]
    XCTAssertTrue(undo.appears(within: 10))
    undo.tap()
    waitUntil("Undo restores text before joined dictation") {
      (practice.value as? String ?? "") == "See you soon"
    }

    // 3. Turn Casual mode back off so later tests start from shipped defaults.
    app.launchArguments = ["-simulatorSpeech", ""]
    reopen(app)
    app.launchArguments = []
    app.openAIPolish()
    XCTAssertTrue(scrollUntilExists(casualSwitch))
    setSwitch(casualSwitch, to: false)
  }

  private func setSwitch(_ element: XCUIElement, to on: Bool) {
    let target = on ? "1" : "0"
    if (element.value as? String) == target { return }
    // Side-by-side layout has the switch at the trailing edge; accessibility stacked layout puts
    // the switch alone at its element frame.
    if element.frame.width > 80 {
      element.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
    } else {
      element.tap()
    }
    waitUntil("switch updated to \(target)") { (element.value as? String) == target }
  }

  private func ensureKeyboardReadyAndOpenPractice() {
    app.openPage("Typing")
    let practice = app.descendants(matching: .any)["practice"]
    XCTAssertTrue(practice.appears(within: 10))
    let either = app.buttons.matching(
      NSPredicate(format: "label IN %@", ["Emoji", "Next keyboard", "Start dictation"])
    ).firstMatch
    KeyboardOpening(for: practice).open(until: either)
    if app.buttons["Start dictation"].appears(within: 2) { return }

    let next = app.buttons["Next keyboard"]
    let choice = app.tables.staticTexts["EnviousWispr"]
    if next.appears(within: 2) {
      next.press(forDuration: 1.5)
      if choice.appears(within: 3) {
        choice.tap()
        if app.buttons["Start dictation"].appears(within: 5) { return }
      }
    }

    let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    app.launchArguments = ["-simulatorFirstRun", "pending"]
    reopen(app, showingFirstRun: true)
    app.launchArguments = []
    if app.buttons["Continue"].appears(within: 5) {
      app.buttons["Continue"].tap()
      let allow = springboard.alerts.buttons["Allow"].firstMatch
      if allow.waitForExistence(timeout: 10) { allow.tap() }
    }
    settings.terminate()
    let row = settings.buttons["Keyboards"]
    for _ in 0..<3 {
      app.activate()
      if app.buttons["Start dictation"].exists { app.buttons["Next keyboard"].firstMatch.tap() }
      if app.buttons["EnviousWispr is not in the list"].appears(within: 2) {
        app.buttons["EnviousWispr is not in the list"].tap()
      }
      if app.buttons["Open Settings"].firstMatch.appears(within: 10) {
        app.buttons["Open Settings"].firstMatch.tap()
      }
      if row.appears(within: 20) { break }
    }
    XCTAssertTrue(row.exists)
    row.tap()
    let keyboard = settings.switches["EnviousWispr"]
    XCTAssertTrue(keyboard.appears(within: 10))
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
      if allow.waitForExistence(timeout: 10) { allow.tap() }
    }
    waitUntil("Full Access enabled") { (access.value as? String) != "0" }
    settings.terminate()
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
    waitUntil("microphone key ready") { (dictation.value as? String) != "Unavailable" }
  }

  private func waitUntil(_ description: String, _ condition: @escaping @MainActor () -> Bool) {
    if condition() { return }
    let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { condition() } }
    let exp = XCTNSPredicateExpectation(predicate: predicate, object: nil)
    // deadline-fallback: the signal is the condition itself, polled by XCTest
    let result = XCTWaiter.wait(for: [exp], timeout: 15)
    XCTAssertTrue(result == .completed || condition(), "Timed out: \(description)")
  }

  private func scrollUntilExists(_ element: XCUIElement) -> Bool {
    if element.exists && element.isHittable { return true }
    for _ in 0..<12 {
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        .press(
          forDuration: 0.05,
          thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)),
          withVelocity: .default, thenHoldForDuration: 0.1)
      if element.exists && element.isHittable { return true }
    }
    return false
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
