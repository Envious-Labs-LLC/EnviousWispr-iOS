import XCTest

/// Verifies the Diagnostic log screen from Help and privacy: off-by-default toggle,
/// persistence across relaunch, clear/copy/export actions, empty state, and Light/Dark/AX5 audits.
@MainActor final class DiagnosticLogUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEK4_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testDiagnosticLogTogglePersistenceAndEmptyState() throws {
    reopen(app)
    openDiagnosticLog()

    let toggle = app.switches["Save diagnostic log"].firstMatch
    XCTAssertTrue(toggle.appears(within: 10), "Save diagnostic log toggle missing")
    XCTAssertEqual(toggle.value as? String, "0", "Diagnostic log must start off by default")
    XCTAssertTrue(
      app.staticTexts.matching(
        NSPredicate(format: "label CONTAINS %@", "Logging is off")
      ).firstMatch.appears(within: 5)
    )
    capture("diagnostic-log-off")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    toggle.tap()
    eventually("Diagnostic log switch turns on") { (toggle.value as? String) == "1" }
    XCTAssertTrue(
      app.staticTexts.matching(
        NSPredicate(format: "label CONTAINS %@", "No entries yet")
      ).firstMatch.appears(within: 5)
    )
    capture("diagnostic-log-empty-on")

    reopen(app)
    openDiagnosticLog()
    XCTAssertTrue(toggle.appears(within: 10))
    XCTAssertEqual(toggle.value as? String, "1", "Toggle state should persist across relaunch")

    toggle.tap()
    eventually("Diagnostic log switch turns off") { (toggle.value as? String) == "0" }
    XCTAssertTrue(
      app.staticTexts.matching(
        NSPredicate(format: "label CONTAINS %@", "Logging is off")
      ).firstMatch.appears(within: 5)
    )
  }

  func testDiagnosticLogSeededEntriesClearAndLightDarkAX5Audits() throws {
    try runAuditPass(darkMode: false, contentSize: nil, prefix: "light-")
    try runAuditPass(darkMode: true, contentSize: nil, prefix: "dark-")
    try runAuditPass(
      darkMode: false,
      contentSize: "UICTContentSizeCategoryAccessibilityXXXL",
      prefix: "ax5-"
    )
  }

  private func runAuditPass(
    darkMode: Bool,
    contentSize: String?,
    prefix: String
  ) throws {
    var args = ["-simulatorSeedDiagnosticLog", "YES"]
    if let contentSize {
      args += ["-UIPreferredContentSizeCategoryName", contentSize]
    }
    app.launchArguments = args
    reopen(app)
    app.launchArguments = contentSize.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []

    addTeardownBlock { @MainActor in
      self.app.openTab("Settings")
      let picker = self.app.segmentedControls["Appearance"]
      if picker.appears(within: 5) {
        self.app.bringOnScreen(picker, named: "Appearance")
        picker.buttons["System"].tap()
      }
    }
    setAppearance(darkMode ? "Dark" : "Light")

    openDiagnosticLog()
    XCTAssertTrue(
      app.staticTexts.matching(
        NSPredicate(format: "label CONTAINS %@", "Recent entries (2)")
      ).firstMatch.appears(within: 5)
    )

    let copyButton = app.buttons["Copy log"]
    let exportButton = app.buttons["Export log"]
    let clearButton = app.buttons["Clear log"]
    XCTAssertTrue(copyButton.appears(within: 5))
    XCTAssertTrue(exportButton.appears(within: 5))
    XCTAssertTrue(clearButton.appears(within: 5))
    XCTAssertGreaterThanOrEqual(copyButton.frame.height, 44)
    XCTAssertGreaterThanOrEqual(exportButton.frame.height, 44)
    XCTAssertGreaterThanOrEqual(clearButton.frame.height, 44)

    capture("\(prefix)diagnostic-log-entries")
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    copyButton.tap()
    XCTAssertTrue(app.buttons["Log copied"].appears(within: 5))

    clearButton.tap()
    XCTAssertTrue(
      app.staticTexts.matching(
        NSPredicate(format: "label CONTAINS %@", "No entries yet")
      ).firstMatch.appears(within: 5)
    )

    let toggle = app.switches["Save diagnostic log"].firstMatch
    XCTAssertTrue(toggle.appears(within: 5))
    app.bringOnScreen(toggle, named: "Save diagnostic log")
    toggle.tap()
    eventually("Diagnostic log switch turns off") { (toggle.value as? String) == "0" }
  }

  private func openDiagnosticLog() {
    app.openPage("Help and privacy")
    XCTAssertTrue(app.navigationBars["Help and privacy"].appears(within: 10))
    let row = app.buttons["Diagnostic log"]
    XCTAssertTrue(
      scrollUntilExists(row), "Diagnostic log row not found\n\(app.debugDescription)"
    )
    app.bringOnScreen(row, named: "Diagnostic log")
    row.tap()
    XCTAssertTrue(app.navigationBars["Diagnostic log"].appears(within: 10))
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
      result == .completed || condition(), "Never happened: \(what)\n\(app.debugDescription)"
    )
  }
}
