import XCTest

@MainActor final class OtherAudioUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEF2_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testOtherAudioPickerPersistsAndSearchNavigates() throws {
    reopen(app)
    app.openTab("Settings")

    let picker = app.buttons["Other audio while dictating"]
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Other audio while dictating")

    if (picker.value as? String) != "Pause" {
      selectMode("Pause", on: picker)
    }
    XCTAssertEqual(picker.value as? String, "Pause")
    capture("other-audio-light")

    if shotPrefix.isEmpty {
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    // Open menu, confirm all 3 options exist, and pick "Turn down".
    picker.tap()
    for option in ["Pause", "Turn down", "Keep playing"] {
      XCTAssertTrue(app.buttons[option].appears(within: 5), "Missing option \(option)")
    }
    capture("other-audio-menu")
    app.buttons["Turn down"].tap()
    eventually("Turn down is selected") {
      (picker.value as? String) == "Turn down"
    }

    // Reopen and verify persistence across relaunch.
    reopen(app)
    app.openTab("Settings")
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Other audio while dictating")
    XCTAssertEqual(picker.value as? String, "Turn down")

    // Switch to "Keep playing" and verify persistence across relaunch.
    selectMode("Keep playing", on: picker)
    reopen(app)
    app.openTab("Settings")
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Other audio while dictating")
    XCTAssertEqual(picker.value as? String, "Keep playing")

    // Dark appearance screenshot check.
    let appearancePicker = app.segmentedControls["Appearance"]
    XCTAssertTrue(appearancePicker.appears(within: 5))
    app.bringOnScreen(appearancePicker, named: "Appearance")
    appearancePicker.buttons["Dark"].tap()
    eventually("Dark appearance selected") { appearancePicker.buttons["Dark"].isSelected }
    app.bringOnScreen(picker, named: "Other audio while dictating")
    capture("other-audio-dark")
    app.bringOnScreen(appearancePicker, named: "Appearance")
    appearancePicker.buttons["System"].tap()
    eventually("System appearance selected") { appearancePicker.buttons["System"].isSelected }

    // Restore default "Pause".
    app.bringOnScreen(picker, named: "Other audio while dictating")
    selectMode("Pause", on: picker)

    // Search Settings for "turn down" -> tap result -> scrolls back to card.
    let searchField = app.searchFields["Search settings"]
    XCTAssertTrue(searchField.appears(within: 10))
    searchField.tap()
    searchField.typeText("turn down")
    dismissSearchKeyboardIfPresent()

    let resultsScroll = app.scrollViews.firstMatch
    let result = resultsScroll.buttons["Other audio while dictating"]
    XCTAssertTrue(result.appears(within: 5))
    result.tap()
    XCTAssertTrue(picker.appears(within: 5))
    eventually("Other audio picker is hittable after search scroll") {
      picker.isHittable
    }

    // Search Settings for "podcast" also surfaces the card.
    searchField.tap()
    searchField.typeText("podcast")
    dismissSearchKeyboardIfPresent()
    XCTAssertTrue(resultsScroll.buttons["Other audio while dictating"].appears(within: 5))
    clearSearch(searchField)
  }

  func testAccessibility5OtherAudioCardLayout() throws {
    app.launchArguments += [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    reopen(app)
    app.openTab("Settings")

    let picker = app.buttons["Other audio while dictating"]
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Other audio while dictating")
    XCTAssertTrue(app.staticTexts["Other audio while dictating"].exists)

    if (picker.value as? String) != "Pause" {
      selectMode("Pause", on: picker)
    }

    selectMode("Keep playing", on: picker)
    XCTAssertEqual(picker.value as? String, "Keep playing")
    capture("other-audio-ax5")

    if shotPrefix.isEmpty {
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    selectMode("Pause", on: picker)
  }

  private func selectMode(_ mode: String, on picker: XCUIElement) {
    picker.tap()
    let item = app.buttons[mode]
    XCTAssertTrue(item.appears(within: 5), "Missing menu item \(mode)")
    item.tap()
    eventually("\(mode) is selected") {
      (picker.value as? String) == mode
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

  private func clearSearch(_ searchField: XCUIElement) {
    let close = app.buttons["Close"]
    let cancel = app.buttons["Cancel"]
    if close.exists && close.isHittable {
      close.tap()
    } else if cancel.exists && cancel.isHittable {
      cancel.tap()
    } else {
      let clearButton = searchField.buttons["Clear text"]
      if clearButton.appears(within: 2) {
        clearButton.tap()
      }
      if close.appears(within: 2) && close.isHittable {
        close.tap()
      } else if cancel.appears(within: 2) && cancel.isHittable {
        cancel.tap()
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
