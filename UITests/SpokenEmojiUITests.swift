import XCTest

@MainActor final class SpokenEmojiUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_SPOKEN_EMOJI_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func test1SpokenEmojiTogglePersistsAndAppliesToDictation() throws {
    app.launchArguments = [
      "-simulatorKeyboardReady", "YES",
      "-simulatorSpeech", "I approve thumbs up emoji.|||I approve thumbs up emoji.",
    ]
    reopen(app)
    app.launchArguments = []

    app.openAIPolish()

    let mainSwitch = app.switches["Clean up my words"].firstMatch
    XCTAssertTrue(scrollDownUntilExists(mainSwitch))
    app.bringOnScreen(mainSwitch, named: "Clean up my words")
    setSwitch(mainSwitch, to: "1")

    let spokenEmoji = app.switches["Spoken emoji"].firstMatch
    XCTAssertTrue(scrollDownUntilExists(spokenEmoji))
    app.bringOnScreen(spokenEmoji, named: "Spoken emoji")
    XCTAssertEqual(spokenEmoji.value as? String, "1")
    capture("light-spoken-emoji-on")
    try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    // Turning off main cleanup hides Spoken emoji while keeping its saved choice.
    app.bringOnScreen(mainSwitch, named: "Clean up my words")
    setSwitch(mainSwitch, to: "0")
    XCTAssertTrue(spokenEmoji.waitForNonExistence(timeout: 5))

    setSwitch(mainSwitch, to: "1")
    XCTAssertTrue(scrollDownUntilExists(spokenEmoji))
    XCTAssertEqual(spokenEmoji.value as? String, "1")

    // Dictate with Spoken emoji ON -> converts to 👍.
    app.openTab("Home")
    app.startDictating()
    app.finishDictating(reading: "I approve 👍.")
    XCTAssertEqual(app.newestDictation, "I approve 👍.")

    // Turn Spoken emoji OFF, reopen, verify persistence, and dictate literal text.
    app.openAIPolish()
    XCTAssertTrue(scrollDownUntilExists(spokenEmoji))
    app.bringOnScreen(spokenEmoji, named: "Spoken emoji")
    setSwitch(spokenEmoji, to: "0")

    app.launchArguments = ["-simulatorKeyboardReady", "YES"]
    reopen(app)
    app.launchArguments = []

    app.openAIPolish()
    XCTAssertTrue(scrollDownUntilExists(spokenEmoji))
    app.bringOnScreen(spokenEmoji, named: "Spoken emoji")
    XCTAssertEqual(spokenEmoji.value as? String, "0")

    app.openTab("Home")
    app.startDictating()
    app.finishDictating(reading: "I approve thumbs up emoji.")
    XCTAssertEqual(app.newestDictation, "I approve thumbs up emoji.")

    // Dark appearance screenshot with Spoken emoji restored to default ON.
    setAppearance("Dark")
    app.openAIPolish()
    XCTAssertTrue(scrollDownUntilExists(spokenEmoji))
    app.bringOnScreen(spokenEmoji, named: "Spoken emoji")
    setSwitch(spokenEmoji, to: "1")
    capture("dark-spoken-emoji-on")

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

    let spokenEmoji = app.switches["Spoken emoji"].firstMatch
    XCTAssertTrue(scrollDownUntilExists(spokenEmoji))
    app.bringOnScreen(spokenEmoji, named: "Spoken emoji")
    setSwitch(spokenEmoji, to: "1")

    capture("ax5-spoken-emoji-on")
    try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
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
