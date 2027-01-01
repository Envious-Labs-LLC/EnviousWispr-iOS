import UIKit
import XCTest

@MainActor final class PasteLastDictationUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func test1InsertLastDictationPriorityAndNoClipboardMutation() throws {
    ensureKeyboardReadyWithFullAccess()

    // Dictate in the app so a spoken phrase is saved.
    app.launchArguments = [
      "-firstRun", "finished",
      "-simulatorSpeech", "Hello from EnviousWispr.",
    ]
    reopen(app)
    app.launchArguments = []

    app.startDictating()
    app.finishDictating(reading: "Hello from EnviousWispr.")

    // Open Typing practice and switch to the EnviousWispr keyboard.
    app.openTab("Settings")
    showOurKeyboardInPractice()

    // First settle the waiting app dictation via the DictationStrip Insert button so it moves to .delivered.
    let stripInsert = app.buttons["Insert"]
    if stripInsert.appears(within: 5) {
      stripInsert.tap()
      eventually("waiting dictation was inserted into practice") {
        (self.practiceValue).contains("Hello from EnviousWispr.")
      }
      let undoButton = app.buttons["Undo dictation"]
      if undoButton.appears(within: 5) {
        undoButton.tap()
        eventually("Undo completed") { !undoButton.exists }
      }
    }

    // Reopen Practice so the strip starts idle with an empty field.
    returnToSettingsFromPractice()
    showOurKeyboardInPractice()

    let insertLast = app.buttons["Insert last dictation"]
    XCTAssertTrue(
      insertLast.appears(within: 10),
      "Expected Insert last dictation pill in idle strip\n\(app.debugDescription)")
    capture("\(shotPrefix)idle-light")

    // Capture Dark mode keyboard strip while Insert last dictation is shown.
    returnToSettingsFromPractice()
    setAppearance("Dark")
    showOurKeyboardInPractice()
    XCTAssertTrue(insertLast.appears(within: 10))
    capture("\(shotPrefix)idle-dark")

    // Restore System appearance before functional assertions.
    returnToSettingsFromPractice()
    setAppearance("System")
    showOurKeyboardInPractice()
    XCTAssertTrue(insertLast.appears(within: 10))

    // Typing suggestions take priority over Insert last dictation.
    app.keys["W"].tap()
    app.keys["o"].tap()
    app.keys["r"].tap()
    eventually("Insert last dictation hides when typing suggestions appear") {
      !insertLast.exists
    }

    // Reset Practice field via navigation so the strip returns to idle.
    returnToSettingsFromPractice()
    showOurKeyboardInPractice()
    XCTAssertTrue(insertLast.appears(within: 10))

    // Verify inserting last dictation does not mutate UIPasteboard.general.
    let sentinel = "Preserve existing clipboard text"
    UIPasteboard.general.string = sentinel
    insertLast.tap()

    eventually("practice field receives last dictation") {
      self.practiceValue.contains("Hello from EnviousWispr.")
    }
    XCTAssertTrue(app.buttons["Undo dictation"].appears(within: 5))
    XCTAssertEqual(UIPasteboard.general.string, sentinel)
  }

  func test2Accessibility5Layout() throws {
    ensureKeyboardReadyWithFullAccess()

    app.launchArguments = [
      "-firstRun", "finished",
      "-simulatorSpeech", "Accessible dictation phrase.",
    ]
    reopen(app)
    app.launchArguments = []

    app.startDictating()
    app.finishDictating(reading: "Accessible dictation phrase.")
    app.openTab("Settings")
    showOurKeyboardInPractice()
    let stripInsert = app.buttons["Insert"]
    if stripInsert.appears(within: 5) {
      stripInsert.tap()
      eventually("waiting dictation inserted") {
        self.practiceValue.contains("Accessible dictation phrase.")
      }
    }

    app.launchArguments = [
      "-firstRun", "finished",
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    reopen(app)
    app.launchArguments = []
    app.openTab("Settings")
    showOurKeyboardInPractice()

    let insertLast = app.buttons["Insert last dictation"]
    XCTAssertTrue(insertLast.appears(within: 10))
    capture("\(shotPrefix)ax5-idle")
  }

  private var practiceValue: String {
    app.descendants(matching: .any)["practice"].value as? String ?? ""
  }

  private func setAppearance(_ mode: String) {
    let picker = app.segmentedControls["Appearance"]
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    picker.buttons[mode].tap()
    eventually("\(mode) segment selected") { picker.buttons[mode].isSelected }
  }

  private func ensureKeyboardReadyWithFullAccess() {
    let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    app.launchArguments = ["-simulatorFirstRun", "pending"]
    reopen(app, showingFirstRun: true)
    app.launchArguments = []
    if app.buttons["Continue"].appears(within: 5) {
      app.buttons["Continue"].tap()
      let allow = springboard.alerts.buttons["Allow"].firstMatch
      if allow.appears(within: 10) {
        for _ in 0..<4 where allow.exists {
          allow.tap()
        }
        eventually("microphone alert dismissed") { !allow.exists }
      }
    }
    settings.terminate()
    let row = settings.buttons["Keyboards"]
    for _ in 0..<3 {
      app.activate()
      if app.buttons["Start dictation"].exists { app.buttons["Next keyboard"].firstMatch.tap() }
      if app.buttons["Not in the list?"].appears(within: 2) {
        app.buttons["Not in the list?"].tap()
      }
      if app.buttons["Open Settings"].firstMatch.appears(within: 10) {
        app.buttons["Open Settings"].firstMatch.tap()
      }
      if settings.cells.firstMatch.appears(within: 15) {
        for _ in 0..<6 where !(row.exists && row.isHittable) {
          settings.swipeUp()
        }
        if row.exists { break }
      }
    }
    XCTAssertTrue(row.exists)
    if !row.isHittable { settings.swipeUp() }
    row.tap()
    let keyboard = settings.switches["EnviousWispr"]
    XCTAssertTrue(keyboard.appears(within: 10))
    if !keyboard.isHittable { settings.swipeUp() }
    let access = settings.switches["Allow Full Access"]
    for _ in 0..<3 {
      if (keyboard.value as? String) == "0" {
        keyboard.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
      }
      if access.appears(within: 15) { break }
    }
    XCTAssertTrue(access.exists)
    if (access.value as? String) == "0" {
      access.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
      let allow = settings.alerts.buttons["Allow"].firstMatch
      if allow.appears(within: 10) { allow.tap() }
    }
    eventually("Full Access enabled") { (access.value as? String) != "0" }
    settings.terminate()
    reopen(app)
  }

  private func showOurKeyboardInPractice() {
    app.openPage("Typing")
    let practice = app.descendants(matching: .any)["practice"]
    XCTAssertTrue(practice.appears(within: 10))
    let next = app.buttons["Next keyboard"]
    let dictation = app.buttons["Start dictation"]
    let either = app.buttons.matching(
      NSPredicate(format: "label IN %@", ["Next keyboard", "Start dictation"])
    ).firstMatch
    let opener = KeyboardOpening(for: practice)
    opener.open(until: either)
    let choice = app.tables.staticTexts["EnviousWispr"]
    let tip = app.buttons["Continue"]
    for _ in 0..<8 {
      if dictation.appears(within: 8) { break }
      opener.restore(until: either)
      if !next.appears(within: 8) { opener.restore(until: next) }
      XCTAssertTrue(next.exists, app.debugDescription)
      next.press(forDuration: 1.5)
      if choice.appears(within: 5) { choice.tap() } else if tip.exists { tip.tap() }
    }
    XCTAssertTrue(dictation.appears(within: 10), app.debugDescription)
    XCTAssertTrue(app.keys["Space"].appears(within: 10), app.debugDescription)
  }

  private func returnToSettingsFromPractice() {
    let back = app.navigationBars["Typing"].buttons.element(boundBy: 0)
    if back.exists { back.tap() }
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
    // deadline-fallback: the signal is the condition itself, polled by XCTest.
    let result = XCTWaiter.wait(for: [holds], timeout: 15)
    XCTAssertTrue(
      result == .completed || condition(), "Never happened: \(what)\n\(app.debugDescription)")
  }
}
