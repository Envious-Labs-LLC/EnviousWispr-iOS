import XCTest

@MainActor final class StarPartyCardUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVED5_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func test1CardShowsOnlyAfterSetupAndNoThanksPersistsAcrossReopen() throws {
    // 1. Negative control: while keyboard setup is incomplete, Star card never shows.
    app.launchArguments = [
      "-simulatorKeyboardReady", "NO", "-simulatorStarCard", "YES",
      "-simulatorStarCardReset", "YES",
    ]
    reopen(app)
    app.launchArguments = []
    XCTAssertTrue(app.buttons["Turn on the keyboard"].appears(within: 10))
    XCTAssertFalse(app.buttons["Star on GitHub"].exists)

    // 2. Complete keyboard setup; EG-1 offer takes priority until dismissed.
    app.launchArguments = [
      "-simulatorKeyboardReady", "YES", "-simulatorStarCard", "YES",
      "-simulatorStarCardReset", "YES",
    ]
    reopen(app)
    app.launchArguments = []
    XCTAssertTrue(app.buttons["dictate"].appears(within: 10))

    if app.buttons["EG-1 offer"].appears(within: 3) {
      XCTAssertFalse(app.buttons["Star on GitHub"].exists)
      app.buttons["Not now"].tap()
    }

    let starButton = app.buttons["Star on GitHub"]
    XCTAssertTrue(starButton.appears(within: 10))
    XCTAssertTrue(app.buttons["No thanks"].exists)
    XCTAssertTrue(
      app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "1,240 words by voice!"))
        .firstMatch.exists)
    XCTAssertTrue(
      app.staticTexts.matching(
        NSPredicate(format: "label CONTAINS %@", "That's about 5 pages you didn't type.")
      ).firstMatch.exists)
    XCTAssertTrue(app.staticTexts["Enjoying it? A star helps others find us."].exists)
    try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    capture("01-star-card-light")

    // 3. "No thanks" dismisses immediately and persists across reopen.
    app.buttons["No thanks"].tap()
    XCTAssertTrue(starButton.waitForNonExistence(timeout: 5))

    app.launchArguments = ["-simulatorKeyboardReady", "YES", "-simulatorStarCard", "YES"]
    reopen(app)
    app.launchArguments = []
    XCTAssertTrue(app.buttons["dictate"].appears(within: 10))
    // deadline-fallback: confirms Star card stays gone after async Keychain and history checks settle.
    XCTAssertFalse(starButton.waitForExistence(timeout: 3))
  }

  func test2StarOnGitHubDismissesImmediatelyInState() throws {
    app.launchArguments = [
      "-simulatorKeyboardReady", "YES", "-simulatorStarCard", "YES",
      "-simulatorStarCardReset", "YES",
    ]
    reopen(app)
    app.launchArguments = []
    XCTAssertTrue(app.buttons["dictate"].appears(within: 10))

    if app.buttons["EG-1 offer"].appears(within: 3) {
      app.buttons["Not now"].tap()
    }

    let starButton = app.buttons["Star on GitHub"]
    XCTAssertTrue(starButton.appears(within: 10))
    starButton.tap()

    // Returning from Safari without reopening must already show the card dismissed in @State.
    app.activate()
    XCTAssertTrue(app.buttons["dictate"].appears(within: 10))
    XCTAssertFalse(starButton.exists)

    app.launchArguments = ["-simulatorKeyboardReady", "YES", "-simulatorStarCard", "YES"]
    reopen(app)
    app.launchArguments = []
    XCTAssertTrue(app.buttons["dictate"].appears(within: 10))
    // deadline-fallback: confirms Star outcome persisted across relaunch.
    XCTAssertFalse(starButton.waitForExistence(timeout: 3))
  }

  func test3DarkAndAccessibility5Layouts() throws {
    addTeardownBlock { @MainActor in
      // Restore System appearance if left on Dark.
      self.app.launchArguments = ["-simulatorKeyboardReady", "YES"]
      self.reopen(self.app)
      self.app.launchArguments = []
      self.app.openTab("Settings")
      let picker = self.app.segmentedControls["Appearance"]
      if picker.appears(within: 10) {
        self.app.bringOnScreen(picker, named: "Appearance")
        picker.buttons["System"].tap()
      }
    }

    app.launchArguments = [
      "-simulatorKeyboardReady", "YES", "-simulatorStarCard", "YES",
      "-simulatorStarCardReset", "YES",
    ]
    reopen(app)
    app.launchArguments = []
    XCTAssertTrue(app.buttons["dictate"].appears(within: 10))
    if app.buttons["EG-1 offer"].appears(within: 3) {
      app.buttons["Not now"].tap()
    }

    // Dark mode check + screenshot.
    app.openTab("Settings")
    let picker = app.segmentedControls["Appearance"]
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    picker.buttons["Dark"].tap()
    app.openTab("Home")
    let starButton = app.buttons["Star on GitHub"]
    XCTAssertTrue(starButton.appears(within: 10))
    capture("02-star-card-dark")
    try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    // Restore System before accessibility5 launch.
    app.openTab("Settings")
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    picker.buttons["System"].tap()

    app.launchArguments = [
      "-simulatorKeyboardReady", "YES", "-simulatorStarCard", "YES",
      "-simulatorStarCardReset", "YES",
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    reopen(app)
    app.launchArguments = []
    XCTAssertTrue(app.buttons["dictate"].appears(within: 10))
    if app.buttons["EG-1 offer"].appears(within: 3) {
      app.buttons["Not now"].tap()
    }
    XCTAssertTrue(starButton.appears(within: 10))
    capture("03-star-card-ax5")
    try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
  }

  private func capture(_ name: String) {
    guard let shotsDirectory else { return }
    let folder = URL(fileURLWithPath: shotsDirectory, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(shotPrefix)\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
  }
}
