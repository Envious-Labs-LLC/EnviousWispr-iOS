import XCTest

@MainActor final class SettingsSearchUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw =
      ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEH5_SHOTS_DIR"]
      ?? ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVED3_SHOTS_DIR"]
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

    // 5. Open Wave E-H destinations directly from Settings search.
    let waveDestinations: [(query: String, title: String, navTitle: String)] = [
      ("check setup", "Check setup", "Check setup"),
      ("bluetooth", "Using Bluetooth earbuds", "Using Bluetooth earbuds"),
      ("what's new", "What's new", "What's new"),
      ("transcribe", "Transcribe a file", "Transcribe a file"),
      ("vocabulary packs", "Vocabulary packs", "Vocabulary packs"),
    ]
    for item in waveDestinations {
      searchField.tap()
      searchField.typeText(item.query)
      dismissSearchKeyboardIfPresent()

      let resultButton = resultsScroll.buttons[item.title]
      XCTAssertTrue(resultButton.appears(within: 5), "Missing search result \(item.title)")
      resultButton.tap()
      XCTAssertTrue(
        app.navigationBars[item.navTitle].appears(within: 10),
        "Failed to navigate to \(item.navTitle)")
      app.navigationBars[item.navTitle].buttons.element(boundBy: 0).tap()
      XCTAssertTrue(app.navigationBars["Settings"].appears(within: 10))
      XCTAssertTrue(app.buttons["Dictate from anywhere"].appears(within: 5))
    }

    // 6. Search "setup info" -> open Help and privacy -> verify Email us and Copy setup info.
    searchField.tap()
    searchField.typeText("setup info")
    dismissSearchKeyboardIfPresent()
    let helpResult = resultsScroll.buttons["Help and privacy"]
    XCTAssertTrue(helpResult.appears(within: 5))
    capture("\(shotPrefix)settings-search-setup-info-light")
    helpResult.tap()
    XCTAssertTrue(app.navigationBars["Help and privacy"].appears(within: 10))

    let emailButton = app.buttons["Email us"]
    XCTAssertTrue(scrollUntilExists(emailButton), "Email us button not found in HelpView")
    app.bringOnScreen(emailButton, named: "Email us")
    XCTAssertTrue(emailButton.appears(within: 5))
    let copyInfoButton = app.buttons["Copy setup info"]
    XCTAssertTrue(scrollUntilExists(copyInfoButton), "Copy setup info button not found in HelpView")
    app.bringOnScreen(copyInfoButton, named: "Copy setup info")
    XCTAssertTrue(copyInfoButton.appears(within: 5))
    let footerNote = app.staticTexts.matching(
      NSPredicate(format: "label CONTAINS %@", "Never your words or keys.")
    ).firstMatch
    XCTAssertTrue(scrollUntilExists(footerNote), "Diagnostics footer not found in HelpView")
    app.bringOnScreen(footerNote, named: "Diagnostics footer")
    XCTAssertTrue(footerNote.appears(within: 5))
    capture("\(shotPrefix)help-diagnostics-light")
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    ) { issue in
      issue.element?.label == "hello@enviouswispr.com"
    }

    copyInfoButton.tap()
    XCTAssertTrue(app.staticTexts["Setup info copied"].appears(within: 5))

    app.navigationBars["Help and privacy"].buttons.element(boundBy: 0).tap()
    XCTAssertTrue(app.navigationBars["Settings"].appears(within: 10))

    // 7. Switch to Dark mode and verify search results + Help diagnostics rendering.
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
    app.openPage("Help and privacy")
    XCTAssertTrue(app.navigationBars["Help and privacy"].appears(within: 10))
    XCTAssertTrue(
      scrollUntilExists(copyInfoButton), "Copy setup info button not found in Dark HelpView")
    app.bringOnScreen(copyInfoButton, named: "Copy setup info")
    XCTAssertTrue(copyInfoButton.appears(within: 5))
    capture("\(shotPrefix)help-diagnostics-dark")
    app.navigationBars["Help and privacy"].buttons.element(boundBy: 0).tap()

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
    app.openPage("Help and privacy")
    XCTAssertTrue(app.navigationBars["Help and privacy"].appears(within: 10))
    let copyInfoButton = app.buttons["Copy setup info"]
    XCTAssertTrue(
      scrollUntilExists(copyInfoButton, maxSwipes: 20),
      "Copy setup info button not found in AX5 HelpView")
    app.bringOnScreen(copyInfoButton, named: "Copy setup info")
    XCTAssertTrue(copyInfoButton.appears(within: 5))
    capture("\(shotPrefix)help-diagnostics-ax5")
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    ) { issue in
      issue.element?.label == "hello@enviouswispr.com"
    }
    app.navigationBars["Help and privacy"].buttons.element(boundBy: 0).tap()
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

  private func scrollUntilExists(_ element: XCUIElement, maxSwipes: Int = 14) -> Bool {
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
