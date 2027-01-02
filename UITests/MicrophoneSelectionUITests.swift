import XCTest

/// Verifies Microphone selection in Settings, persistence across relaunch, disconnected pinned
/// badge rendering, Settings search navigation, Light/Dark/AX5 screenshots, and accessibility
/// audits.
@MainActor final class MicrophoneSelectionUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEK1_SHOTS_DIR"]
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

  func testSelectPersistDisconnectedAndSearch() throws {
    registerTeardownRestore()
    let fullInputs =
      "built-in|iPhone Microphone|builtIn|1;bt-airpods|AirPods Pro|bluetooth|0;usb-mv7|Shure MV7|usb|0"
    let disconnectedInputs = "built-in|iPhone Microphone|builtIn|1"

    launchWithInputs(fullInputs)
    app.openTab("Settings")

    let micRow = app.buttons["Microphone"]
    XCTAssertTrue(micRow.appears(within: 10))
    app.bringOnScreen(micRow, named: "Microphone")
    micRow.tap()
    XCTAssertTrue(app.navigationBars["Microphone"].appears(within: 10))

    // Start from Automatic so state is deterministic across repeated test runs.
    let automatic = app.buttons["mic.option.automatic"]
    XCTAssertTrue(automatic.appears(within: 5))
    app.bringOnScreen(automatic, named: "Automatic")
    automatic.tap()

    let airpods = app.buttons["mic.option.bt-airpods"]
    XCTAssertTrue(airpods.appears(within: 5))
    XCTAssertTrue(app.buttons["mic.option.usb-mv7"].appears(within: 5))
    XCTAssertTrue(
      app.staticTexts.matching(
        NSPredicate(format: "label CONTAINS %@", "Keyboard dictation always follows")
      ).firstMatch.appears(within: 5))

    app.bringOnScreen(airpods, named: "AirPods Pro")
    airpods.tap()
    XCTAssertTrue(airpods.isSelected)
    capture("microphone-light")

    if !isPictureOnlyRun {
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    // Back to Settings: row value shows AirPods Pro.
    app.navigationBars["Microphone"].buttons.element(boundBy: 0).tap()
    XCTAssertTrue(app.navigationBars["Settings"].appears(within: 10))
    XCTAssertEqual(micRow.value as? String, "AirPods Pro")

    // Relaunch with the same inputs: AirPods Pro persists.
    launchWithInputs(fullInputs)
    app.openTab("Settings")
    XCTAssertTrue(micRow.appears(within: 10))
    XCTAssertEqual(micRow.value as? String, "AirPods Pro")

    // Relaunch with AirPods disconnected: saved choice stays visible with "Not connected" badge.
    launchWithInputs(disconnectedInputs)
    app.openTab("Settings")
    XCTAssertTrue(micRow.appears(within: 10))
    app.bringOnScreen(micRow, named: "Microphone")
    micRow.tap()
    XCTAssertTrue(app.navigationBars["Microphone"].appears(within: 10))

    let disconnected = app.descendants(matching: .any)["mic.option.disconnected"]
    XCTAssertTrue(disconnected.appears(within: 5))
    XCTAssertTrue(disconnected.label.contains("AirPods Pro"))
    XCTAssertTrue(disconnected.label.contains("Not connected"))
    capture("microphone-disconnected-light")

    // Dark mode check on MicrophoneView.
    app.navigationBars["Microphone"].buttons.element(boundBy: 0).tap()
    XCTAssertTrue(app.navigationBars["Settings"].appears(within: 10))

    let appearancePicker = app.segmentedControls["Appearance"]
    XCTAssertTrue(appearancePicker.appears(within: 5))
    app.bringOnScreen(appearancePicker, named: "Appearance")
    appearancePicker.buttons["Dark"].tap()
    eventually("Dark appearance selected") { appearancePicker.buttons["Dark"].isSelected }

    app.bringOnScreen(micRow, named: "Microphone")
    micRow.tap()
    XCTAssertTrue(app.navigationBars["Microphone"].appears(within: 10))
    capture("microphone-dark")

    if !isPictureOnlyRun {
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    // Restore Automatic and System appearance.
    XCTAssertTrue(automatic.appears(within: 5))
    app.bringOnScreen(automatic, named: "Automatic")
    automatic.tap()
    app.navigationBars["Microphone"].buttons.element(boundBy: 0).tap()
    XCTAssertTrue(app.navigationBars["Settings"].appears(within: 10))
    app.bringOnScreen(appearancePicker, named: "Appearance")
    appearancePicker.buttons["System"].tap()
    eventually("System appearance selected") { appearancePicker.buttons["System"].isSelected }

    // Search Settings for "microphone" -> opens MicrophoneView.
    let searchField = app.searchFields["Search settings"]
    XCTAssertTrue(searchField.appears(within: 10))
    searchField.tap()
    searchField.typeText("microphone")
    dismissSearchKeyboardIfPresent()

    let result = app.scrollViews.firstMatch.buttons["Microphone"]
    XCTAssertTrue(result.appears(within: 5))
    result.tap()
    XCTAssertTrue(app.navigationBars["Microphone"].appears(within: 10))
  }

  func testAccessibility5MicrophoneLayout() throws {
    registerTeardownRestore()
    app.launchArguments += [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    let inputs = "built-in|iPhone Microphone|builtIn|1;bt-airpods|AirPods Pro|bluetooth|0"
    launchWithInputs(inputs)
    app.openTab("Settings")

    let micRow = app.buttons["Microphone"]
    XCTAssertTrue(micRow.appears(within: 10))
    app.bringOnScreen(micRow, named: "Microphone")
    micRow.tap()
    XCTAssertTrue(app.navigationBars["Microphone"].appears(within: 10))

    let airpods = app.buttons["mic.option.bt-airpods"]
    XCTAssertTrue(airpods.appears(within: 5))
    app.bringOnScreen(airpods, named: "AirPods Pro")
    airpods.tap()
    capture("microphone-ax5")

    if !isPictureOnlyRun {
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    let automatic = app.buttons["mic.option.automatic"]
    XCTAssertTrue(automatic.appears(within: 5))
    app.bringOnScreen(automatic, named: "Automatic")
    automatic.tap()
  }

  private func registerTeardownRestore() {
    addTeardownBlock { @MainActor in
      self.clearLaunchOverrideFlags()
      self.reopen(self.app)
      self.app.openTab("Settings")

      let micRow = self.app.buttons["Microphone"]
      if micRow.appears(within: 5), (micRow.value as? String) != "Automatic" {
        self.app.bringOnScreen(micRow, named: "Microphone")
        micRow.tap()
        let automatic = self.app.buttons["mic.option.automatic"]
        if self.app.navigationBars["Microphone"].appears(within: 5), automatic.appears(within: 5) {
          self.app.bringOnScreen(automatic, named: "Automatic")
          automatic.tap()
          self.app.navigationBars["Microphone"].buttons.element(boundBy: 0).tap()
        }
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
  }

  private func clearLaunchOverrideFlags() {
    for flag in ["-simulatorAudioInputs", "-UIPreferredContentSizeCategoryName"] {
      if let index = app.launchArguments.firstIndex(of: flag), index + 1 < app.launchArguments.count
      {
        app.launchArguments.removeSubrange(index...(index + 1))
      }
    }
  }

  private func launchWithInputs(_ inputs: String) {
    if let index = app.launchArguments.firstIndex(of: "-simulatorAudioInputs"),
      index + 1 < app.launchArguments.count
    {
      app.launchArguments.removeSubrange(index...(index + 1))
    }
    app.launchArguments += ["-simulatorAudioInputs", inputs]
    reopen(app)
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
