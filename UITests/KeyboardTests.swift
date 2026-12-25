import XCTest

/// Sets the keyboard up through Settings, the way a person does, then dictates with it.
/// The Simulator has a fake microphone and no speech engine, so this proves that a
/// recording made inside the keyboard becomes text in the field, not that the words are right.
@MainActor final class KeyboardTests: XCTestCase {
  private let app = XCUIApplication()
  private let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
  private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

  private var practice: XCUIElement { app.descendants(matching: .any)["practice"] }
  private var typed: String { practice.value as? String ?? "" }

  override func setUp() async throws {
    continueAfterFailure = false
    app.launch()
    allowMicrophone()
    turnOnKeyboard()
    showKeyboard()
  }

  func testDictatingTypesIntoTheField() {
    startListening()
    app.buttons["Finish dictation"].tap()
    eventually("the recording's text is in the field") {
      self.typed.hasPrefix("Simulator recording")
    }
  }

  func testCancellingTypesNothing() {
    startListening()
    app.buttons["Cancel dictation"].tap()
    XCTAssertTrue(app.staticTexts["Tap to speak"].waitForExistence(timeout: 5))
    XCTAssertFalse(typed.contains("Simulator recording"))
  }

  func testLeavingMidSentenceKeepsTheWordsBehindInsert() {
    startListening()
    XCUIDevice.shared.press(.home)
    app.activate()
    let insert = app.buttons["Insert"]
    XCTAssertTrue(insert.waitForExistence(timeout: 15))
    XCTAssertFalse(typed.contains("Simulator recording"))
    insert.tap()
    eventually("the kept words are in the field") { self.typed.contains("Simulator recording") }
  }

  private func startListening() {
    app.buttons["Start dictation"].tap()
    XCTAssertTrue(app.staticTexts["Listening"].waitForExistence(timeout: 15))
  }

  private func allowMicrophone() {
    let allow = app.buttons["Allow"]
    guard allow.waitForExistence(timeout: 5) else { return }
    allow.tap()
    let grant = springboard.alerts.buttons["Allow"].firstMatch
    XCTAssertTrue(grant.waitForExistence(timeout: 10))
    grant.tap()
  }

  private func turnOnKeyboard() {
    app.buttons["Open Settings"].firstMatch.tap()
    let row = settings.buttons["Keyboards"]
    if !row.waitForExistence(timeout: 10) { findOurPageByHand() }
    XCTAssertTrue(row.waitForExistence(timeout: 10))
    row.tap()
    let keyboard = settings.switches["EnviousWispr"]
    XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
    if keyboard.isOff { keyboard.flip() }
    let access = settings.switches["Allow Full Access"]
    XCTAssertTrue(access.waitForExistence(timeout: 10))
    if access.isOff {
      access.flip()
      let allow = settings.alerts.buttons["Allow"].firstMatch
      XCTAssertTrue(allow.waitForExistence(timeout: 10))
      allow.tap()
    }
    eventually("Full Access is on") { !access.isOff }
    settings.terminate()
    app.launch()
  }

  /// On a new iPhone iOS can open the main Settings page instead of ours.
  private func findOurPageByHand() {
    let apps = settings.buttons["Apps"]
    for _ in 0..<6 where !apps.isHittable { settings.swipeUp() }
    apps.tap()
    let ours = settings.buttons["EnviousWispr"].firstMatch
    XCTAssertTrue(ours.waitForExistence(timeout: 10))
    ours.tap()
  }

  private func showKeyboard() {
    practice.tap()
    let dictation = app.buttons["Start dictation"]
    for _ in 0..<4 where !dictation.waitForExistence(timeout: 5) {
      let next = app.buttons["Next keyboard"]
      XCTAssertTrue(next.waitForExistence(timeout: 10))
      next.tap()
    }
    XCTAssertTrue(dictation.waitForExistence(timeout: 10))
    eventually("the microphone key is ready") { dictation.isEnabled }
  }

  /// Returns as soon as the condition holds, and fails if it never does.
  private func eventually(_ what: String, _ condition: @escaping @MainActor () -> Bool) {
    let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { condition() } }
    let holds = XCTNSPredicateExpectation(predicate: predicate, object: nil)
    // deadline-fallback: the signal is the condition itself, polled by XCTest
    let result = XCTWaiter.wait(for: [holds], timeout: 15)
    XCTAssertEqual(result, .completed, "Never happened: \(what)")
  }
}

extension XCUIElement {
  fileprivate var isOff: Bool { value as? String == "0" }
  /// A Settings row answers taps only on the switch at its trailing edge.
  fileprivate func flip() {
    coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
  }
}
