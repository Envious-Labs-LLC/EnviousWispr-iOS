import XCTest

@MainActor final class SettingsSearchUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVED3_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testSettingsSearchFlowsAndAudit() throws {
    reopen(app)
    app.openTab("Settings")

    let searchField = app.searchFields["Search settings"]
    XCTAssertTrue(searchField.appears(within: 10))
    capture("\(shotPrefix)settings-bento-light")

    // 1. Search "vibration" -> tap "Typing" -> arrives on TypingView.
    searchField.tap()
    searchField.typeText("vibration")
    dismissSearchKeyboardIfPresent()

    let resultsScroll = app.scrollViews.firstMatch
    let typingResult = resultsScroll.buttons["Typing"]
    XCTAssertTrue(typingResult.appears(within: 5))
    capture("\(shotPrefix)settings-search-vibration-light")
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    typingResult.tap()
    XCTAssertTrue(app.navigationBars["Typing"].appears(within: 10))
    app.navigationBars["Typing"].buttons.element(boundBy: 0).tap()
    XCTAssertTrue(app.navigationBars["Settings"].appears(within: 10))
    XCTAssertTrue(app.buttons["Dictate from anywhere"].appears(within: 5))

    // 2. Search "api key" -> tap "AI polish" -> dismisses search and switches to AI polish tab.
    searchField.tap()
    searchField.typeText("api key")
    dismissSearchKeyboardIfPresent()

    let polishResult = resultsScroll.buttons["AI polish"]
    XCTAssertTrue(polishResult.appears(within: 5))
    polishResult.tap()
    XCTAssertTrue(app.navigationBars["AI polish"].appears(within: 10))

    // Returning to Settings shows the Bento grid with search cleared.
    app.openTab("Settings")
    XCTAssertTrue(app.buttons["Dictate from anywhere"].appears(within: 5))

    // 3. Search "appearance" -> tap "Appearance" -> dismisses search and scrolls to Appearance card.
    searchField.tap()
    searchField.typeText("appearance")
    dismissSearchKeyboardIfPresent()

    let appearanceResult = resultsScroll.buttons["Appearance"]
    XCTAssertTrue(appearanceResult.appears(within: 5))
    appearanceResult.tap()

    let appearancePicker = app.segmentedControls["Appearance"]
    XCTAssertTrue(appearancePicker.appears(within: 5))
    eventually("Appearance picker is hittable after search scroll") {
      appearancePicker.isHittable
    }

    // 4. Empty-match search shows ContentUnavailableView, clearing restores Bento grid.
    searchField.tap()
    searchField.typeText("zzznonexistent")
    dismissSearchKeyboardIfPresent()
    let noResults = app.staticTexts.matching(
      NSPredicate(format: "label CONTAINS[c] %@", "No Results")
    ).firstMatch
    XCTAssertTrue(noResults.appears(within: 5))

    clearSearch(searchField)
    XCTAssertTrue(app.buttons["Dictate from anywhere"].appears(within: 5))

    // 5. Switch to Dark mode and verify search results rendering.
    app.bringOnScreen(appearancePicker, named: "Appearance")
    appearancePicker.buttons["Dark"].tap()
    eventually("Dark segment selected") { appearancePicker.buttons["Dark"].isSelected }

    searchField.tap()
    searchField.typeText("learned")
    dismissSearchKeyboardIfPresent()
    XCTAssertTrue(resultsScroll.buttons["Words it learns"].appears(within: 5))
    capture("\(shotPrefix)settings-search-learned-dark")
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    clearSearch(searchField)
    app.bringOnScreen(appearancePicker, named: "Appearance")
    appearancePicker.buttons["System"].tap()
    eventually("System segment selected") { appearancePicker.buttons["System"].isSelected }
  }

  func testAccessibility5SettingsSearchLayout() throws {
    app.launchArguments += [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    reopen(app)
    app.openTab("Settings")

    let searchField = app.searchFields["Search settings"]
    XCTAssertTrue(searchField.appears(within: 10))
    searchField.tap()
    searchField.typeText("dictionary")
    dismissSearchKeyboardIfPresent()

    let dictionaryResult = app.scrollViews.firstMatch.buttons["Dictionary"]
    XCTAssertTrue(dictionaryResult.appears(within: 5))
    capture("\(shotPrefix)settings-search-ax5")
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    clearSearch(searchField)
    XCTAssertTrue(app.buttons["Dictate from anywhere"].appears(within: 5))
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
    let file = folder.appendingPathComponent("\(name).png")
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
