import XCTest

/// Verifies the Lock Screen and Dynamic Island Live Activity controls while dictating.
///
/// Phase 2B adds direct `DictationControlState` unit tests once `Project.swift` includes
/// `DictationControlState.swift` in `EnviousWisprUITests`.
@MainActor final class DictationActivityAndControlTests: XCTestCase {
  private static var checkedLiveActivityPermission = false
  private let app = XCUIApplication()
  private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEI4_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws { continueAfterFailure = false }

  func testLiveActivityShowsCancelAndStopButtonsAndStopsCleanly() {
    let spoken = "Testing the live activity stop control."
    app.launchArguments = ["-simulatorFirstRun", "finished", "-simulatorSpeech", spoken]
    reopen(app)
    app.launchArguments = []

    app.startDictating()
    // settle: let the simulator microphone capture initial samples before leaving the app.
    Thread.sleep(forTimeInterval: 0.8)

    let (stop, cancel) = showInteractiveLiveActivity(checkingLockScreen: true)
    stop.tap()
    XCTAssertTrue(
      stop.waitForNonExistence(timeout: 10),
      "Tapping Stop on the Live Activity should finish listening")

    XCUIDevice.shared.press(.home)
    app.activate()
    XCTAssertTrue(app.dictate.appears(within: 30))
    XCTAssertTrue(app.dictation(reading: spoken).appears(within: 10))
    XCTAssertFalse(cancel.exists)
  }

  func testLiveActivityCancelDiscardsWithoutSaving() {
    let cancelled = "Words that must be cancelled."
    app.launchArguments = ["-simulatorFirstRun", "finished", "-simulatorSpeech", cancelled]
    reopen(app)
    app.launchArguments = []

    app.startDictating()
    // settle: let the simulator microphone capture initial samples before leaving the app.
    Thread.sleep(forTimeInterval: 0.8)

    let (_, cancel) = showInteractiveLiveActivity(checkingLockScreen: false)
    cancel.tap()
    XCTAssertTrue(
      cancel.waitForNonExistence(timeout: 10),
      "Tapping Cancel dictation on the Live Activity should dismiss it")

    XCUIDevice.shared.press(.home)
    app.activate()
    XCTAssertTrue(app.dictate.appears(within: 15))
    XCTAssertFalse(
      app.dictation(reading: cancelled).waitForExistence(timeout: 3),
      "Cancelled dictation must not be saved to History")
  }

  private func showInteractiveLiveActivity(
    checkingLockScreen: Bool
  ) -> (stop: XCUIElement, cancel: XCUIElement) {
    // Go to Home Screen first so unlocking returns directly to Home Screen rather than the app.
    XCUIDevice.shared.press(.home)
    XCTAssertTrue(springboard.icons.firstMatch.appears(within: 10))

    let stop = springboard.buttons["Stop"].firstMatch
    let cancel = springboard.buttons["Cancel dictation"].firstMatch
    let allowLabels = NSPredicate(format: "label IN %@", ["Allow", "Always Allow"])
    let allow = springboard.buttons.matching(allowLabels).firstMatch

    if checkingLockScreen || !Self.checkedLiveActivityPermission {
      lockScreen(untilVisible: stop, or: allow)
      if allow.exists {
        allow.tap()
        unlockScreen()
        XCTAssertTrue(springboard.icons.firstMatch.appears(within: 10))
        lockScreen(untilVisible: stop, or: allow)
      }
      Self.checkedLiveActivityPermission = true

      if checkingLockScreen {
        XCTAssertTrue(stop.appears(within: 10), "Lock Screen Stop button should appear")
        XCTAssertTrue(cancel.appears(within: 5), "Lock Screen Cancel button should appear")
        let cancelFrame = cancel.frame
        XCTAssertGreaterThanOrEqual(cancelFrame.width, 44, "Cancel button width >= 44pt")
        XCTAssertGreaterThanOrEqual(cancelFrame.height, 44, "Cancel button height >= 44pt")
        capture("lockscreen")
      }

      unlockScreen()
    }

    let hasDynamicIsland = springboard.otherElements.matching(
      NSPredicate(format: "identifier BEGINSWITH 'jindo-container-view'")
    ).firstMatch.exists

    if hasDynamicIsland {
      springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.035))
        .press(forDuration: 0.6)
    } else {
      // Non-island devices (such as iPhone SE) show the Live Activity in Notification Center.
      springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.0))
        .press(
          forDuration: 0.05,
          thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)))
      if allow.waitForExistence(timeout: 2) { allow.tap() }
    }

    XCTAssertTrue(stop.appears(within: 10), "Stop should be interactive in Live Activity")
    XCTAssertTrue(cancel.appears(within: 5), "Cancel should be interactive in Live Activity")
    let interactiveCancelFrame = cancel.frame
    XCTAssertGreaterThanOrEqual(interactiveCancelFrame.width, 44, "Cancel width >= 44pt")
    XCTAssertGreaterThanOrEqual(interactiveCancelFrame.height, 44, "Cancel height >= 44pt")
    if checkingLockScreen { capture("live-activity") }
    return (stop, cancel)
  }

  private func capture(_ name: String) {
    guard let shotsDirectory else { return }
    // settle: allow Live Activity presentation animation to complete before capturing.
    Thread.sleep(forTimeInterval: 0.4)
    let folder = URL(fileURLWithPath: shotsDirectory, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(shotPrefix)\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
  }

  private func lockScreen(untilVisible stop: XCUIElement, or allow: XCUIElement) {
    XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
    // settle: wait for Lock Screen presentation on AOD devices.
    Thread.sleep(forTimeInterval: 1.0)
    // Non-AOD devices (such as iPhone SE) turn the screen off on lock; press Home once to wake.
    if !stop.exists && !allow.exists {
      XCUIDevice.shared.press(.home)
      // settle: wait for Lock Screen wake transition.
      Thread.sleep(forTimeInterval: 1.0)
    }
  }

  private func unlockScreen() {
    for _ in 0..<3 where !springboard.icons.firstMatch.exists {
      XCUIDevice.shared.press(.home)
      // settle: let SpringBoard advance from Lock Screen to Home Screen.
      Thread.sleep(forTimeInterval: 0.8)
    }
    XCTAssertTrue(springboard.icons.firstMatch.appears(within: 10))
  }
}
