import XCTest

/// End-to-end verification of cursor-box file-name matching (`WaveF-4`) through the real
/// EnviousWispr keyboard extension (`KeyboardViewController.written` -> `NearbyWriting`).
@MainActor final class ScreenAwareFileNamesUITests: XCTestCase {
  private let app = XCUIApplication()

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testVisibleFileNamesAndSavedWordsProtection() {
    ensureKeyboardReadyWithFullAccess()

    // 1. Visible file name in cursor box converts spoken "session store dot swift".
    app.launchArguments = [
      "-firstRun", "finished",
      "-simulatorSpeech", "See SessionStore.swift.|||Open session store dot swift.",
    ]
    reopen(app)
    app.launchArguments = []

    showOurKeyboardInPractice()
    dictateNextPhrase(expecting: "See SessionStore.swift.")
    dictateNextPhrase(expecting: "See SessionStore.swift. Open SessionStore.swift.")

    // 2. Saved multi-word Custom Dictionary entry is never overridden by a similar visible file.
    returnToSettingsFromPractice()
    app.openDictionary()
    app.addToDictionary("Brian Keller")

    app.launchArguments = [
      "-firstRun", "finished",
      "-simulatorSpeech", "See Kellar.swift.|||Open Brian Keller dot swift.",
    ]
    reopen(app)
    app.launchArguments = []

    showOurKeyboardInPractice()
    dictateNextPhrase(expecting: "See Kellar.swift.")
    dictateNextPhrase(expecting: "See Kellar.swift. Open Brian Keller dot swift.")
    XCTAssertFalse(practiceValue.hasSuffix("Kellar.swift."))
  }

  private var practiceValue: String {
    app.descendants(matching: .any)["practice"].value as? String ?? ""
  }

  private func dictateNextPhrase(expecting expectedText: String) {
    let startMic = app.buttons["Start dictation"]
    XCTAssertTrue(startMic.appears(within: 10), app.debugDescription)
    startMic.tap()
    XCTAssertTrue(app.staticTexts["Listening"].appears(within: 15), app.debugDescription)
    app.buttons["Finish dictation"].tap()
    eventually("practice contains \(expectedText)") {
      self.practiceValue.contains(expectedText)
    }
    XCTAssertTrue(startMic.appears(within: 15), app.debugDescription)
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
