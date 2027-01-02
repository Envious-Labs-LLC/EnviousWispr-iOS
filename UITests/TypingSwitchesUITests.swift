import XCTest

@MainActor final class TypingSwitchesUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let env = ProcessInfo.processInfo.environment
    let raw = env["ENVIOUSWISPR_WAVEF5_SHOTS_DIR"] ?? env["ENVIOUSWISPR_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func test1TypingSwitchesPersistAndSearchNavigates() throws {
    reopen(app)
    app.openTab("Settings")

    // 1. Search "swipe typing" -> tap "Typing" -> arrives on TypingView.
    let searchField = app.searchFields["Search settings"]
    XCTAssertTrue(searchField.appears(within: 10))
    searchField.tap()
    searchField.typeText("swipe typing")
    dismissSearchKeyboardIfPresent()

    let resultsScroll = app.scrollViews.firstMatch
    let typingResult = resultsScroll.buttons["Typing"]
    XCTAssertTrue(typingResult.appears(within: 5))
    typingResult.tap()
    XCTAssertTrue(app.navigationBars["Typing"].appears(within: 10))

    let swipeSwitch = app.switches["Swipe typing"].firstMatch
    let smartSwitch = app.switches["Smart punctuation"].firstMatch
    XCTAssertTrue(scrollDownUntilExists(swipeSwitch))
    XCTAssertTrue(scrollDownUntilExists(smartSwitch))

    app.bringOnScreen(swipeSwitch, named: "Swipe typing")
    app.bringOnScreen(smartSwitch, named: "Smart punctuation")
    let footer = app.staticTexts["Applies right away to your keyboard."]
    XCTAssertTrue(scrollDownUntilExists(footer))
    setSwitch(swipeSwitch, to: "1")
    setSwitch(smartSwitch, to: "1")
    capture("typing-switches-light")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    // 2. Turn both switches off, reopen app, and verify persistence.
    setSwitch(swipeSwitch, to: "0")
    setSwitch(smartSwitch, to: "0")

    reopen(app)
    app.openPage("Typing")
    XCTAssertTrue(app.navigationBars["Typing"].appears(within: 10))
    XCTAssertTrue(scrollDownUntilExists(swipeSwitch))
    XCTAssertTrue(scrollDownUntilExists(smartSwitch))
    app.bringOnScreen(swipeSwitch, named: "Swipe typing")
    XCTAssertEqual(swipeSwitch.value as? String, "0")
    app.bringOnScreen(smartSwitch, named: "Smart punctuation")
    XCTAssertEqual(smartSwitch.value as? String, "0")

    // Restore defaults ("1") and verify Dark mode rendering.
    setSwitch(swipeSwitch, to: "1")
    setSwitch(smartSwitch, to: "1")

    setAppearance("Dark")
    app.openPage("Typing")
    XCTAssertTrue(app.navigationBars["Typing"].appears(within: 10))
    XCTAssertTrue(scrollDownUntilExists(swipeSwitch))
    app.bringOnScreen(swipeSwitch, named: "Swipe typing")
    XCTAssertTrue(scrollDownUntilExists(smartSwitch))
    app.bringOnScreen(smartSwitch, named: "Smart punctuation")
    capture("typing-switches-dark")

    setAppearance("System")

    // 3. Search Settings for "smart punctuation" -> tap result -> opens TypingView.
    app.openTab("Settings")
    XCTAssertTrue(searchField.appears(within: 10))
    searchField.tap()
    searchField.typeText("smart punctuation")
    dismissSearchKeyboardIfPresent()
    XCTAssertTrue(resultsScroll.buttons["Typing"].appears(within: 5))
    resultsScroll.buttons["Typing"].tap()
    XCTAssertTrue(app.navigationBars["Typing"].appears(within: 10))
  }

  func test2Accessibility5TypingSwitchesLayout() throws {
    app.launchArguments += [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    reopen(app)
    app.openPage("Typing")
    XCTAssertTrue(app.navigationBars["Typing"].appears(within: 10))

    let swipeSwitch = app.switches["Swipe typing"].firstMatch
    let smartSwitch = app.switches["Smart punctuation"].firstMatch
    XCTAssertTrue(scrollDownUntilExists(swipeSwitch))
    app.bringOnScreen(swipeSwitch, named: "Swipe typing")
    setSwitch(swipeSwitch, to: "1")
    XCTAssertEqual(swipeSwitch.value as? String, "1")
    capture("typing-switches-ax5-swipe")

    XCTAssertTrue(scrollDownUntilExists(smartSwitch))
    app.bringOnScreen(smartSwitch, named: "Smart punctuation")
    setSwitch(smartSwitch, to: "1")
    XCTAssertEqual(smartSwitch.value as? String, "1")
    capture("typing-switches-ax5-smart")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
  }

  private func scrollDownUntilExists(_ element: XCUIElement, maxSwipes: Int = 8) -> Bool {
    if element.appears(within: 2) { return true }
    for _ in 0..<maxSwipes {
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
        .press(
          forDuration: 0.05,
          thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)),
          withVelocity: .default, thenHoldForDuration: 0.1)
      if element.appears(within: 2) { return true }
    }
    return false
  }

  private func setAppearance(_ segment: String) {
    app.openTab("Settings")
    let picker = app.segmentedControls["Appearance"]
    XCTAssertTrue(picker.appears(within: 5))
    app.bringOnScreen(picker, named: "Appearance")
    let button = picker.buttons[segment]
    XCTAssertTrue(button.appears(within: 5))
    button.tap()
    eventually("\(segment) appearance selected") { button.isSelected }
  }

  private func setSwitch(_ toggle: XCUIElement, to expectedValue: String) {
    if (toggle.value as? String) == expectedValue { return }
    let control = toggle.switches.firstMatch.exists ? toggle.switches.firstMatch : toggle
    let navBarBottom = app.navigationBars.firstMatch.frame.maxY
    let tabBarTop = app.tabBars.firstMatch.frame.minY
    for _ in 0..<6 where control.frame.maxY > tabBarTop - 12 {
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
        .press(
          forDuration: 0.05,
          thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)),
          withVelocity: .default, thenHoldForDuration: 0.1)
    }
    for _ in 0..<6 where control.frame.minY < navBarBottom + 12 {
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        .press(
          forDuration: 0.05,
          thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)),
          withVelocity: .default, thenHoldForDuration: 0.1)
    }
    if control !== toggle {
      control.tap()
    } else if toggle.frame.width > 120 {
      toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    } else {
      toggle.tap()
    }
    eventually("switch value becomes \(expectedValue)") {
      (toggle.value as? String) == expectedValue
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
