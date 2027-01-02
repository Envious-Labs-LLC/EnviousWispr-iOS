import XCTest

@MainActor final class SilenceStopUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_SILENCE_STOP_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testSilenceStopPickerPersistsAndAuditsCleanly() throws {
    reopen(app)
    app.openTab("Settings")

    addTeardownBlock { @MainActor in
      self.app.openTab("Settings")
      let picker = self.app.buttons["Auto-stop on silence"]
      if picker.appears(within: 5), (picker.value as? String) != "Off" {
        self.app.bringOnScreen(picker, named: "Auto-stop on silence")
        self.selectDelay("Off", on: picker)
      }
      let appearance = self.app.segmentedControls["Appearance"]
      if appearance.appears(within: 5) {
        self.app.bringOnScreen(appearance, named: "Appearance")
        let system = appearance.buttons["System"]
        if system.appears(within: 3), !system.isSelected {
          system.tap()
        }
      }
    }

    let picker = app.buttons["Auto-stop on silence"]
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Auto-stop on silence")

    if (picker.value as? String) != "Off" {
      selectDelay("Off", on: picker)
    }
    XCTAssertEqual(picker.value as? String, "Off")
    capture("silence-stop-light")
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    // Open menu, confirm all 4 options exist, and pick "3 seconds".
    picker.tap()
    for option in ["Off", "2 seconds", "3 seconds", "5 seconds"] {
      XCTAssertTrue(app.buttons[option].appears(within: 5), "Missing option \(option)")
    }
    capture("silence-stop-menu")
    app.buttons["3 seconds"].tap()
    eventually("3 seconds is selected") {
      (picker.value as? String) == "3 seconds"
    }

    // Reopen and verify persistence across relaunch.
    reopen(app)
    app.openTab("Settings")
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Auto-stop on silence")
    XCTAssertEqual(picker.value as? String, "3 seconds")

    // Switch to "5 seconds" and verify persistence across relaunch.
    selectDelay("5 seconds", on: picker)
    reopen(app)
    app.openTab("Settings")
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Auto-stop on silence")
    XCTAssertEqual(picker.value as? String, "5 seconds")

    // Dark appearance screenshot & accessibility audit.
    let appearancePicker = app.segmentedControls["Appearance"]
    XCTAssertTrue(appearancePicker.appears(within: 5))
    app.bringOnScreen(appearancePicker, named: "Appearance")
    appearancePicker.buttons["Dark"].tap()
    eventually("Dark appearance selected") { appearancePicker.buttons["Dark"].isSelected }
    app.bringOnScreen(picker, named: "Auto-stop on silence")
    capture("silence-stop-dark")
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    app.bringOnScreen(appearancePicker, named: "Appearance")
    appearancePicker.buttons["System"].tap()
    eventually("System appearance selected") { appearancePicker.buttons["System"].isSelected }

    // Restore default "Off".
    app.bringOnScreen(picker, named: "Auto-stop on silence")
    selectDelay("Off", on: picker)
  }

  func testSilenceStopSearchNavigatesToCard() throws {
    reopen(app)
    app.openTab("Settings")

    let searchField = app.searchFields["Search settings"]
    XCTAssertTrue(searchField.appears(within: 10))
    searchField.tap()
    searchField.typeText("silence")
    dismissSearchKeyboardIfPresent()

    let resultsScroll = app.scrollViews.firstMatch
    let result = resultsScroll.buttons["Auto-stop on silence"]
    XCTAssertTrue(result.appears(within: 5))
    capture("silence-stop-search")
    result.tap()

    let picker = app.buttons["Auto-stop on silence"]
    XCTAssertTrue(picker.appears(within: 5))
    eventually("Auto-stop on silence picker is hittable after search scroll") {
      picker.isHittable
    }
  }

  func testAccessibility5SilenceStopCardLayout() throws {
    app.launchArguments += [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    reopen(app)
    app.openTab("Settings")

    let picker = app.buttons["Auto-stop on silence"]
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Auto-stop on silence")
    XCTAssertTrue(app.staticTexts["Auto-stop on silence"].exists)

    if (picker.value as? String) != "Off" {
      selectDelay("Off", on: picker)
    }

    selectDelay("2 seconds", on: picker)
    XCTAssertEqual(picker.value as? String, "2 seconds")
    capture("silence-stop-ax5")
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    selectDelay("Off", on: picker)
  }

  private func selectDelay(_ delay: String, on picker: XCUIElement) {
    picker.tap()
    let item = app.buttons[delay]
    XCTAssertTrue(item.appears(within: 5), "Missing menu item \(delay)")
    item.tap()
    eventually("\(delay) is selected") {
      (picker.value as? String) == delay
    }
  }

  private func dismissSearchKeyboardIfPresent() {
    if app.keyboards.firstMatch.exists {
      if app.buttons["Search"].exists {
        app.buttons["Search"].tap()
      } else {
        app.typeText("\n")
      }
    }
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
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
    let result = XCTWaiter.wait(for: [holds], timeout: 15)
    XCTAssertTrue(
      result == .completed || condition(), "Never happened: \(what)\n\(app.debugDescription)")
  }
}
