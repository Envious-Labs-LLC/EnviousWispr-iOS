import XCTest

@MainActor final class WritingOptionsUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVED1_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func test1WritingOptionsPersistAndApplyToDictation() throws {
    app.launchArguments = [
      "-simulatorKeyboardReady", "YES",
      "-simulatorSpeech", "hello comma world.|||hello comma world period|||see you tomorrow.",
    ]
    reopen(app)
    app.launchArguments = []

    app.openAIPolish()

    let mainSwitch = app.switches["Clean up my words"].firstMatch
    XCTAssertTrue(scrollDownUntilExists(mainSwitch))
    app.bringOnScreen(mainSwitch, named: "Clean up my words")
    setSwitch(mainSwitch, to: "1")

    let sayPunctuation = app.switches["Say punctuation"].firstMatch
    let casualMode = app.switches["Casual mode"].firstMatch
    XCTAssertTrue(scrollDownUntilExists(sayPunctuation))
    XCTAssertTrue(scrollDownUntilExists(casualMode))

    app.bringOnScreen(sayPunctuation, named: "Say punctuation")
    setSwitch(sayPunctuation, to: "1")
    app.bringOnScreen(casualMode, named: "Casual mode")
    setSwitch(casualMode, to: "1")
    capture("light-cleanup-options-on")
    try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    // Turning off main cleanup hides the nested switches while keeping their saved choices.
    app.bringOnScreen(mainSwitch, named: "Clean up my words")
    setSwitch(mainSwitch, to: "0")
    XCTAssertTrue(sayPunctuation.waitForNonExistence(timeout: 5))
    XCTAssertTrue(casualMode.waitForNonExistence(timeout: 5))

    setSwitch(mainSwitch, to: "1")
    XCTAssertTrue(scrollDownUntilExists(sayPunctuation))
    XCTAssertTrue(scrollDownUntilExists(casualMode))
    XCTAssertEqual(sayPunctuation.value as? String, "1")
    XCTAssertEqual(casualMode.value as? String, "1")

    // Reopen without touching the queued SimulatorSpeech script and verify settings persisted.
    app.launchArguments = ["-simulatorKeyboardReady", "YES"]
    reopen(app)
    app.launchArguments = []

    app.openAIPolish()
    XCTAssertTrue(scrollDownUntilExists(sayPunctuation))
    app.bringOnScreen(sayPunctuation, named: "Say punctuation")
    XCTAssertEqual(sayPunctuation.value as? String, "1")
    XCTAssertTrue(scrollDownUntilExists(casualMode))
    app.bringOnScreen(casualMode, named: "Casual mode")
    XCTAssertEqual(casualMode.value as? String, "1")

    // Verify spoken punctuation and Casual mode rules on real dictations from Home.
    app.openTab("Home")

    app.startDictating()
    app.finishDictating(reading: "hello, world")
    XCTAssertEqual(app.newestDictation, "hello, world")

    app.startDictating()
    app.finishDictating(reading: "hello, world.")
    XCTAssertEqual(app.newestDictation, "hello, world.")

    app.startDictating()
    app.finishDictating(reading: "see you tomorrow")
    XCTAssertEqual(app.newestDictation, "see you tomorrow")

    // Dark appearance verification + screenshot when requested.
    setAppearance("Dark")
    app.openAIPolish()
    XCTAssertTrue(scrollDownUntilExists(casualMode))
    app.bringOnScreen(casualMode, named: "Casual mode")
    capture("dark-cleanup-options-on")

    // Restore default OFF state for the two optional switches and System appearance.
    setSwitch(casualMode, to: "0")
    app.bringOnScreen(sayPunctuation, named: "Say punctuation")
    setSwitch(sayPunctuation, to: "0")
    setAppearance("System")
  }

  func test2Accessibility5Layout() throws {
    app.launchArguments = [
      "-simulatorKeyboardReady", "YES",
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    reopen(app)
    app.launchArguments = []

    app.openAIPolish()
    let mainSwitch = app.switches["Clean up my words"].firstMatch
    XCTAssertTrue(scrollDownUntilExists(mainSwitch))
    app.bringOnScreen(mainSwitch, named: "Clean up my words")
    setSwitch(mainSwitch, to: "1")

    let sayPunctuation = app.switches["Say punctuation"].firstMatch
    let casualMode = app.switches["Casual mode"].firstMatch
    XCTAssertTrue(scrollDownUntilExists(sayPunctuation))
    app.bringOnScreen(sayPunctuation, named: "Say punctuation")
    setSwitch(sayPunctuation, to: "1")
    XCTAssertTrue(scrollDownUntilExists(casualMode))
    app.bringOnScreen(casualMode, named: "Casual mode")
    setSwitch(casualMode, to: "1")

    capture("ax5-cleanup-options")
    try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    setSwitch(casualMode, to: "0")
    app.bringOnScreen(sayPunctuation, named: "Say punctuation")
    setSwitch(sayPunctuation, to: "0")
  }

  private func setAppearance(_ segment: String) {
    app.openTab("Settings")
    let picker = app.segmentedControls["Appearance"]
    XCTAssertTrue(scrollDownUntilExists(picker))
    app.bringOnScreen(picker, named: "Appearance")
    let button = picker.buttons[segment]
    XCTAssertTrue(button.appears(within: 5))
    button.tap()
    eventually("\(segment) appearance selected") { button.isSelected }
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
    } else {
      toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
      if (toggle.value as? String) != expectedValue {
        toggle.tap()
      }
    }
    eventually("switch value becomes \(expectedValue)") {
      (toggle.value as? String) == expectedValue
    }
  }

  private func eventually(_ what: String, _ condition: @escaping @MainActor () -> Bool) {
    if condition() { return }
    let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { condition() } }
    let holds = XCTNSPredicateExpectation(predicate: predicate, object: nil)
    // deadline-fallback: the signal is the condition itself, polled by XCTest
    let result = XCTWaiter.wait(for: [holds], timeout: 15)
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
