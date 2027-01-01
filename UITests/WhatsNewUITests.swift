import XCTest

/// Verifies the What's New row in Help and privacy, unread badge clearing, release highlights,
/// and persistence across app relaunch.
@MainActor final class WhatsNewUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVED4_SHOTS_DIR"]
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

  func testWhatsNewBadgeClearsOnOpenAndPersistsAcrossRelaunch() throws {
    app.launchArguments = ["-simulatorResetWhatsNew", "YES"]
    reopen(app)
    app.launchArguments = []

    app.openPage("Help and privacy")
    XCTAssertTrue(app.navigationBars["Help and privacy"].appears(within: 10))

    let row = app.buttons["What's new"]
    XCTAssertTrue(scrollUntilExists(row), "What's new row not found\n\(app.debugDescription)")
    app.bringOnScreen(row, named: "What's new")
    XCTAssertTrue(row.label.contains("New"), "Expected New badge on row, got: \(row.label)")
    capture("help-unread")

    if !isPictureOnlyRun {
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
      ) { issue in
        // Existing email address text in HelpView's "Write to us" section.
        issue.element?.label == "hello@enviouswispr.com"
      }
    }
    row.tap()
    XCTAssertTrue(app.navigationBars["What's new"].appears(within: 10))
    XCTAssertTrue(app.staticTexts["Version 0.1.0"].appears(within: 5))
    XCTAssertTrue(
      app.staticTexts.matching(
        NSPredicate(format: "label CONTAINS %@", "Dictation inside your keyboard")
      ).firstMatch.appears(within: 5))
    capture("whats-new-top")
    let releases = app.links["All releases on GitHub"].firstMatch
    XCTAssertTrue(scrollUntilExists(releases), "Releases link not found\n\(app.debugDescription)")
    app.bringOnScreen(releases, named: "All releases on GitHub")
    XCTAssertTrue(releases.exists)
    capture("whats-new")

    if !isPictureOnlyRun {
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    if isPictureOnlyRun {
      return
    }

    let back = app.navigationBars["What's new"].buttons.element(boundBy: 0)
    XCTAssertTrue(back.appears(within: 5))
    back.tap()

    XCTAssertTrue(app.navigationBars["Help and privacy"].appears(within: 10))
    XCTAssertTrue(scrollUntilExists(row), "What's new row not found after back")
    app.bringOnScreen(row, named: "What's new")
    eventually("New badge cleared after opening What's new") {
      !row.label.contains("New")
    }
    capture("help-read")

    // Reopen without resetting and verify the seen state persisted.
    reopen(app)
    app.openPage("Help and privacy")
    XCTAssertTrue(app.navigationBars["Help and privacy"].appears(within: 10))
    XCTAssertTrue(scrollUntilExists(row), "What's new row not found after reopen")
    app.bringOnScreen(row, named: "What's new")
    XCTAssertFalse(row.label.contains("New"), "Expected badge to stay cleared, got: \(row.label)")
  }

  private func scrollUntilExists(_ element: XCUIElement, maxSwipes: Int = 10) -> Bool {
    if element.appears(within: 2) { return true }
    for _ in 0..<maxSwipes {
      app.swipeUp()
      if element.appears(within: 1) { return true }
    }
    return false
  }

  private func capture(_ name: String) {
    guard let shotsDirectory else { return }
    let folder = URL(fileURLWithPath: shotsDirectory, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(shotPrefix)\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
  }

  private func eventually(
    _ what: String, _ condition: @escaping @MainActor () -> Bool
  ) {
    if condition() { return }
    let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { condition() } }
    let holds = XCTNSPredicateExpectation(predicate: predicate, object: nil)
    // deadline-fallback: the signal is the condition itself, polled by XCTest
    let result = XCTWaiter.wait(for: [holds], timeout: 10)
    XCTAssertTrue(
      result == .completed || condition(), "Never happened: \(what)\n\(app.debugDescription)")
  }
}
