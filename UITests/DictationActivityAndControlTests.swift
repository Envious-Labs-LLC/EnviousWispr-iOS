import XCTest

/// Verifies the Lock Screen Live Activity controls while dictating.
///
/// Phase 2 adds `DictationControlState` unit tests (once `Project.swift` includes
/// `DictationControlState.swift` in `EnviousWisprUITests`) and end-to-end cancel verification
/// (once `AppDictation.swift` wires `DictationCommands.cancel`).
@MainActor final class DictationActivityAndControlTests: XCTestCase {
  private let app = XCUIApplication()
  private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

  override func setUp() async throws { continueAfterFailure = false }

  func testLiveActivityShowsCancelAndStopButtonsAndStopsCleanly() {
    let spoken = "Testing the live activity controls."
    app.launchArguments = ["-simulatorSpeech", spoken]
    reopen(app)
    app.launchArguments = []

    app.startDictating()
    // settle: let the simulator microphone capture initial samples before leaving the app.
    Thread.sleep(forTimeInterval: 0.8)

    // Go to Home Screen first so unlocking returns directly to Home Screen rather than the app.
    XCUIDevice.shared.press(.home)
    XCTAssertTrue(springboard.icons.firstMatch.appears(within: 10))

    // Verify the Lock Screen Live Activity exposes both Stop and >= 44pt Cancel dictation.
    lockScreen()
    let allowLabels = NSPredicate(format: "label IN %@", ["Allow", "Always Allow"])
    let allow = springboard.buttons.matching(allowLabels).firstMatch
    if allow.waitForExistence(timeout: 3) {
      allow.tap()
      unlockScreen()
      XCTAssertTrue(springboard.icons.firstMatch.appears(within: 10))
      lockScreen()
    }

    let stop = springboard.buttons["Stop"].firstMatch
    let cancel = springboard.buttons["Cancel dictation"].firstMatch
    XCTAssertTrue(stop.appears(within: 10), "Live Activity Stop button should appear")
    XCTAssertTrue(cancel.appears(within: 5), "Live Activity Cancel button should appear")

    let cancelFrame = cancel.frame
    XCTAssertGreaterThanOrEqual(cancelFrame.width, 44, "Cancel button width >= 44pt")
    XCTAssertGreaterThanOrEqual(cancelFrame.height, 44, "Cancel button height >= 44pt")

    // Unlock to the Home Screen and expand the Dynamic Island (or pull down Notification Center
    // on non-island devices) so the Live Activity is lit and interactive.
    unlockScreen()
    if !springboard.icons.firstMatch.appears(within: 5) {
      XCUIDevice.shared.press(.home)
    }
    XCTAssertTrue(springboard.icons.firstMatch.appears(within: 10))
    springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.035))
      .press(forDuration: 0.6)
    if !stop.appears(within: 3) {
      springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.002))
        .press(
          forDuration: 0.05,
          thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.7)))
    }

    XCTAssertTrue(stop.appears(within: 10), "Stop should be interactive in Live Activity")
    XCTAssertTrue(cancel.appears(within: 5), "Cancel should be visible in Live Activity")
    stop.tap()
    XCTAssertTrue(
      stop.waitForNonExistence(timeout: 10),
      "Tapping Stop on the Live Activity should finish listening")
    XCUIDevice.shared.press(.home)
    app.activate()
    XCTAssertTrue(app.dictate.appears(within: 30))
    XCTAssertTrue(app.dictation(reading: spoken).appears(within: 10))
  }

  private func lockScreen() {
    XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
    // settle: wait for Lock Screen presentation.
    Thread.sleep(forTimeInterval: 1.0)
  }

  private func unlockScreen() {
    XCUIDevice.shared.press(.home)
    // settle: let SpringBoard wake from Always-On Display.
    Thread.sleep(forTimeInterval: 0.8)
    XCUIDevice.shared.press(.home)
    // settle: let SpringBoard dismiss the Lock Screen to Home.
    Thread.sleep(forTimeInterval: 0.8)
  }
}
