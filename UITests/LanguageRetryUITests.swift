import XCTest

@MainActor final class LanguageRetryUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEG5_SHOTS_DIR"]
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

  func test1OfflineReadinessGatingFailureAndRetryLightAndDark() throws {
    addTeardownBlock { @MainActor in
      self.restoreSystemAppearance()
    }

    // 1. Verify readiness value never flashes "Needs download" before initial read finishes.
    app.launchArguments = [
      "-simulatorAnswerAfter", "6",
      "-simulatorResetDownloadedLanguages", "YES",
    ]
    reopen(app)
    app.launchArguments = []

    app.openLanguages()
    let tile = englishTile
    XCTAssertTrue(tile.appears(within: 10))
    if let initialValue = tile.value as? String, !initialValue.isEmpty {
      XCTAssertEqual(initialValue, "Ready offline")
    }
    eventually("language tile reports Ready offline after read", timeout: 20) {
      (tile.value as? String) == "Ready offline"
    }

    // 2. Light mode: force missing language + one-shot failure, then recover with Retry all.
    app.launchArguments = [
      "-simulatorNoLanguage", "YES",
      "-simulatorResetDownloadedLanguages", "YES",
      "-simulatorFailLanguageDownloadOnce", "YES",
    ]
    reopen(app)
    app.launchArguments = []

    app.openLanguages()
    XCTAssertTrue(tile.appears(within: 10))
    eventually("tile reports Needs download after read") {
      (tile.value as? String) == "Needs download"
    }
    capture("01-needs-download-light")

    tile.tap()
    let retryButton = app.buttons["retry failed downloads"]
    XCTAssertTrue(retryButton.appears(within: 10))
    eventually("tile reports Download failed") {
      (tile.value as? String) == "Download failed"
    }
    XCTAssertTrue(
      app.staticTexts["The download did not finish. Try again later."].appears(within: 5))
    app.bringOnScreen(retryButton, named: "Retry failed downloads")
    XCTAssertGreaterThanOrEqual(retryButton.frame.height, 44)
    XCTAssertGreaterThanOrEqual(tile.frame.height, 44)
    capture("02-failed-light")

    if !isPictureOnlyRun {
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    retryButton.tap()
    eventually("tile recovers to Ready offline and retry card clears", timeout: 20) {
      (tile.value as? String) == "Ready offline" && !retryButton.exists
    }
    capture("03-ready-light")

    // 3. Dark mode: repeat failure -> retry recovery and audit.
    setAppearance("Dark")
    app.launchArguments = [
      "-simulatorNoLanguage", "YES",
      "-simulatorResetDownloadedLanguages", "YES",
      "-simulatorFailLanguageDownloadOnce", "YES",
    ]
    reopen(app)
    app.launchArguments = []

    app.openLanguages()
    XCTAssertTrue(tile.appears(within: 10))
    eventually("tile reports Needs download in Dark mode") {
      (tile.value as? String) == "Needs download"
    }
    tile.tap()
    XCTAssertTrue(retryButton.appears(within: 10))
    eventually("tile reports Download failed in Dark mode") {
      (tile.value as? String) == "Download failed"
    }
    app.bringOnScreen(retryButton, named: "Retry failed downloads")
    capture("04-failed-dark")

    if !isPictureOnlyRun {
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    retryButton.tap()
    eventually("tile recovers to Ready offline in Dark mode", timeout: 20) {
      (tile.value as? String) == "Ready offline" && !retryButton.exists
    }
    capture("05-ready-dark")
  }

  func test2Accessibility5LayoutAndRetryRecovery() throws {
    app.launchArguments = [
      "-simulatorNoLanguage", "YES",
      "-simulatorResetDownloadedLanguages", "YES",
      "-simulatorFailLanguageDownloadOnce", "YES",
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    reopen(app)
    app.launchArguments = [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]

    app.openLanguages()
    let tile = englishTile
    XCTAssertTrue(tile.appears(within: 10))
    eventually("tile reports Needs download at AX5") {
      (tile.value as? String) == "Needs download"
    }

    tile.tap()
    let retryButton = app.buttons["retry failed downloads"]
    XCTAssertTrue(retryButton.appears(within: 10))
    eventually("tile reports Download failed at AX5") {
      (tile.value as? String) == "Download failed"
    }
    app.bringOnScreen(retryButton, named: "Retry failed downloads")
    XCTAssertGreaterThanOrEqual(retryButton.frame.height, 44)
    capture("06-failed-ax5")

    if !isPictureOnlyRun {
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    retryButton.tap()
    eventually("tile recovers to Ready offline at AX5", timeout: 20) {
      (tile.value as? String) == "Ready offline" && !retryButton.exists
    }
    app.bringOnScreen(tile, named: "English")
    capture("07-ready-ax5")
  }

  private var englishTile: XCUIElement {
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'English'")).firstMatch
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

  private func restoreSystemAppearance() {
    app.openTab("Settings")
    let picker = app.segmentedControls["Appearance"]
    if picker.appears(within: 5) {
      app.bringOnScreen(picker, named: "Appearance")
      let system = picker.buttons["System"]
      if system.exists, !system.isSelected { system.tap() }
    }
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
