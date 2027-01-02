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
    let spoken = "Testing stop control \(Self.uniqueTag())."
    app.terminate()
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
    let saved = app.dictation(reading: spoken)
    if !saved.appears(within: 10), app.collectionViews.firstMatch.exists {
      // On small screens at AX5, the setup card above History pushes the newest row below the fold.
      for _ in 0..<4 where !saved.exists {
        app.collectionViews.firstMatch.swipeUp()
      }
    }
    XCTAssertTrue(saved.appears(within: 10))
    XCTAssertFalse(cancel.exists)
  }

  func testLiveActivityCancelDiscardsWithoutSaving() {
    let cancelled = "Cancelled phrase \(Self.uniqueTag())."
    app.terminate()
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

  private var isClassicHomeButtonPhone: Bool {
    springboard.frame.height < 750
  }

  private var isUnlockedHomeScreen: Bool {
    let settings = springboard.icons["Settings"].firstMatch
    if settings.exists { return settings.isHittable }
    return springboard.icons.firstMatch.exists && springboard.icons.firstMatch.isHittable
  }

  private func showInteractiveLiveActivity(
    checkingLockScreen: Bool
  ) -> (stop: XCUIElement, cancel: XCUIElement) {
    // Go to Home Screen first so unlocking returns directly to Home Screen rather than the app.
    XCUIDevice.shared.press(.home)
    unlockScreen()

    let stop = springboard.buttons["Stop"].firstMatch
    let cancel = springboard.buttons["Cancel dictation"].firstMatch
    let allowLabels = NSPredicate(format: "label IN %@", ["Allow", "Always Allow"])
    let allow = springboard.buttons.matching(allowLabels).firstMatch

    if checkingLockScreen || !Self.checkedLiveActivityPermission {
      lockScreen(untilVisible: stop, or: allow)
      let deadline = Date.now + 15
      while !stop.exists && !allow.exists && Date.now < deadline {
        // deadline-fallback: wait for Chrono to cold-start the Live Activity or prompt.
        RunLoop.current.run(until: .now + 0.3)
      }
      if allow.appears(within: 3) {
        allow.tap()
        _ = allow.waitForNonExistence(timeout: 5)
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

    let jindo = springboard.otherElements.matching(
      NSPredicate(format: "identifier BEGINSWITH 'jindo-container-view'")
    ).firstMatch

    if isClassicHomeButtonPhone {
      // Non-island devices (such as iPhone SE) show the Live Activity in Notification Center.
      springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.0))
        .press(
          forDuration: 0.05,
          thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)))
      if allow.waitForExistence(timeout: 2) { allow.tap() }
    } else {
      XCTAssertTrue(
        jindo.appears(within: 10),
        "Dynamic Island container (jindo-container-view) should be visible on Home Screen")
      jindo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.7)
    }

    XCTAssertTrue(stop.appears(within: 10), "Stop should be interactive in Live Activity")
    XCTAssertTrue(cancel.appears(within: 5), "Cancel should be interactive in Live Activity")
    if !isClassicHomeButtonPhone {
      XCTAssertLessThan(
        stop.frame.minY, 280,
        "Expanded Dynamic Island Stop button should appear near the top of the screen")
    }
    let interactiveCancelFrame = cancel.frame
    XCTAssertGreaterThanOrEqual(interactiveCancelFrame.width, 44, "Cancel width >= 44pt")
    XCTAssertGreaterThanOrEqual(interactiveCancelFrame.height, 44, "Cancel height >= 44pt")
    if checkingLockScreen { capture("live-activity") }
    return (stop, cancel)
  }

  private static func uniqueTag() -> String {
    let letters = Array("bcdfghjkmnpqrstvwxz")
    return String((0..<6).compactMap { _ in letters.randomElement() })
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
    if isClassicHomeButtonPhone {
      // Non-AOD devices (such as iPhone SE) turn the screen off on lock; press Home once to wake.
      if !stop.exists && !allow.exists {
        XCUIDevice.shared.press(.home)
        // settle: wait for Lock Screen wake transition.
        Thread.sleep(forTimeInterval: 1.0)
      }
    } else {
      // Wake AOD Lock Screen so lit Light/Dark wallpaper shows cleanly.
      springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
      // settle: wait for Lock Screen wake transition.
      Thread.sleep(forTimeInterval: 0.8)
    }
  }

  private func unlockScreen() {
    for attempt in 0..<4 where !isUnlockedHomeScreen {
      if isClassicHomeButtonPhone || attempt % 2 == 0 {
        XCUIDevice.shared.press(.home)
      } else {
        // Face ID devices unlock with an upward swipe from the bottom edge.
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.96))
          .press(
            forDuration: 0.05,
            thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
      }
      // settle: let SpringBoard advance from Lock Screen to Home Screen.
      Thread.sleep(forTimeInterval: 0.8)
    }
    XCTAssertTrue(springboard.icons.firstMatch.appears(within: 10))
    XCTAssertTrue(
      isUnlockedHomeScreen,
      "SpringBoard Home Screen icons should be hittable after unlocking")
  }
}
