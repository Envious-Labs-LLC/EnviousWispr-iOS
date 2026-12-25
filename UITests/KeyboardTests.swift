import XCTest

/// Sets the keyboard up through Settings, the way a person does, then types and dictates with it.
/// The Simulator has a fake microphone and no speech engine, so this proves that a
/// recording made inside the keyboard becomes text in the field, not that the words are right.
@MainActor final class KeyboardTests: XCTestCase {
  private static var isSetUp = false
  private let app = XCUIApplication()
  private let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
  private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

  private var practice: XCUIElement { app.descendants(matching: .any)["practice"] }
  private var typed: String { practice.value as? String ?? "" }

  override func setUp() async throws {
    continueAfterFailure = false
    app.launch()
    if !Self.isSetUp {
      allowMicrophone()
      turnOnKeyboard()
      Self.isSetUp = true
    }
    showKeyboard()
  }

  func testSetupShowsThatTheKeyboardIsOn() {
    eventually("the step is done") { self.app.staticTexts["Keyboard, Done"].exists }
  }

  func testTypingIsCorrectedAndDictationFollowsIt() {
    for key in ["T", "e", "h", "Space"] { app.keys[key].tap() }
    eventually("the misspelling was put right") { self.typed == "The " }
    startListening()
    app.buttons["Finish dictation"].tap()
    eventually("the recording's text follows the typed word") {
      self.typed.hasPrefix("The Simulator recording")
    }
  }

  /// Typed, and said: the word is also heard as what the Simulator always hears.
  func testWordsFromTheDictionaryAreSpelledTheirWay() {
    app.launch()
    app.openDictionary()
    app.addToDictionary("SimCorder")
    app.changeInDictionary("SimCorder", heardAs: "simulator recording")
    app.launch()
    showKeyboard()
    for key in "Simcorder".map(String.init) + ["Space"] { app.keys[key].tap() }
    eventually("the typed word has its capitals") { self.typed == "SimCorder " }
    startListening()
    app.buttons["Finish dictation"].tap()
    eventually("so has the spoken one") { self.typed.hasPrefix("SimCorder SimCorder, ") }
    app.launch()
    app.openDictionary()
    app.deleteFromDictionary("SimCorder")
  }

  func testDictatingTypesIntoTheField() {
    startListening()
    app.buttons["Finish dictation"].tap()
    eventually("the recording's text is in the field") {
      self.typed.hasPrefix("Simulator recording")
    }
  }

  func testWhatWasTypedIsInTheHistoryUntilItIsDeleted() {
    startListening()
    app.buttons["Finish dictation"].tap()
    eventually("the recording's text is in the field") {
      self.typed.hasPrefix("Simulator recording")
    }
    let words = typed
    app.launch()
    app.openPage("History")
    // The day above it is a cell too.
    let newest = app.cells.buttons.firstMatch
    XCTAssertTrue(newest.waitForExistence(timeout: 10))
    newest.tap()
    XCTAssertTrue(app.buttons["Copy"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["words"].label, words)
    // At the top, or at the side on a folded iPhone Duo.
    app.buttons["BackButton"].tap()
    app.buttons["Delete all"].tap()
    let question = app.sheets["Delete everything you dictated from this iPhone?"]
    XCTAssertTrue(question.waitForExistence(timeout: 5))
    question.buttons["Delete all"].tap()
    XCTAssertTrue(app.staticTexts["Nothing dictated yet"].waitForExistence(timeout: 10))
  }

  func testHoldingTheMicrophoneTypesWhenTheFingerLifts() {
    app.buttons["Start dictation"].press(forDuration: 6)
    eventually("the recording's text is in the field") {
      self.typed.hasPrefix("Simulator recording")
    }
  }

  /// With a key no company knows, and with no network either, the words arrive as they were.
  func testTheWordsAreTypedWhenAIPolishFails() {
    app.launch()
    app.openAIPolish()
    app.turnOnAIPolish(key: "not-a-real-key")
    app.launch()
    showKeyboard()
    startListening()
    app.buttons["Finish dictation"].tap()
    eventually("the recording's text is in the field") {
      self.typed.hasPrefix("Simulator recording")
    }
    XCTAssertTrue(app.polishStatus("Typed without AI polish.").waitForExistence(timeout: 5))
    app.launch()
    app.openAIPolish()
    app.turnOffAIPolish()
  }

  /// As with the Action button: the app listens while the keyboard is on screen.
  func testWordsDictatedInTheAppAreOfferedInTheKeyboard() {
    let insert = app.buttons["Insert"]
    if insert.exists { app.buttons["Dismiss"].tap() }
    XCTAssertTrue(insert.waitForNonExistence(timeout: 5))
    let status = app.staticTexts["dictation status"]
    // iOS has a hidden key of the same name.
    app.scrollViews.buttons["Dictate"].tap()
    eventually("the app is listening") { status.exists && status.label == "Listening" }
    app.buttons["Finish"].tap()
    eventually("the words are copied") {
      status.exists && status.label == "Copied to the clipboard."
    }
    XCTAssertTrue(app.staticTexts["dictated words"].label.hasPrefix("Simulator recording"))
    XCTAssertTrue(insert.waitForExistence(timeout: 5))
    insert.tap()
    eventually("the words are in the field") { self.typed.hasPrefix("Simulator recording") }
  }

  func testCancellingTypesNothing() {
    startListening()
    app.buttons["Cancel dictation"].tap()
    XCTAssertTrue(app.buttons["Start dictation"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.staticTexts["Listening"].exists)
    XCTAssertFalse(typed.contains("Simulator recording"))
  }

  func testLeavingMidSentenceKeepsTheWordsBehindInsert() {
    let insert = app.buttons["Insert"]
    // Words that an earlier test left would pass for the ones below.
    if insert.exists { app.buttons["Dismiss"].tap() }
    XCTAssertTrue(insert.waitForNonExistence(timeout: 5))
    startListening()
    leaveAndComeBack()
    XCTAssertTrue(insert.waitForExistence(timeout: 5))
    XCTAssertFalse(typed.contains("Simulator recording"))
    insert.tap()
    eventually("the kept words are in the field") { self.typed.contains("Simulator recording") }
  }

  func testClosingTheAppEndsTheRecordingAndKeepsTheWords() {
    startListening()
    app.terminate()
    app.launch()
    showKeyboard()
    XCTAssertFalse(app.staticTexts["Listening"].exists)
    XCTAssertFalse(app.buttons["Finish dictation"].exists)
    // A keyboard that iOS closed with its app leaves its recording to the next one, which waits
    // ten seconds to be sure.
    let insert = app.buttons["Insert"]
    XCTAssertTrue(insert.waitForExistence(timeout: 30))
    insert.tap()
    eventually("the kept words are in the field") { self.typed.contains("Simulator recording") }
  }

  private func startListening() {
    app.buttons["Start dictation"].tap()
    XCTAssertTrue(app.staticTexts["Listening"].waitForExistence(timeout: 15))
  }

  private func leaveAndComeBack() {
    let microphoneKey = app.buttons["Start dictation"]
    // iOS sometimes tells a test nothing about what is in a keyboard on screen, not even its
    // letters. Only then does it leave once more.
    for _ in 0..<3 {
      // Not the Home button: the simulated iPhone Duo ignores it.
      settings.activate()
      XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 15))
      app.activate()
      if microphoneKey.waitForExistence(timeout: 15) { return }
    }
    XCTFail("The keyboard never came back")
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
    // As it is when the tests run again on the same iPhone.
    if app.staticTexts["Keyboard, Done"].exists { return }
    let row = settings.buttons["Keyboards"]
    // While Settings starts for the first time on a busy Mac, iOS can land on its main page
    // instead of the app's.
    for _ in 0..<3 {
      app.activate()
      app.buttons["Open Settings"].firstMatch.tap()
      if row.waitForExistence(timeout: 30) { break }
    }
    XCTAssertTrue(row.exists)
    row.tap()
    let keyboard = settings.switches["EnviousWispr"]
    XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
    let access = settings.switches["Allow Full Access"]
    // On a busy Mac, Settings can miss the tap or take long to show what it did.
    for _ in 0..<3 {
      if keyboard.isOff { keyboard.flip() }
      if access.waitForExistence(timeout: 20) { break }
    }
    XCTAssertTrue(access.exists)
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

  private func showKeyboard() {
    let next = app.buttons["Next keyboard"]
    // The first keyboard on a new simulator can close again while it loads; tap again, as a
    // person would.
    for _ in 0..<3 {
      practice.tap()
      if next.waitForExistence(timeout: 30) { break }
    }
    // As the app's setup screen says: hold the globe key and choose EnviousWispr.
    let dictation = app.buttons["Start dictation"]
    let choice = app.tables.staticTexts["EnviousWispr"]
    // iOS's own tip about changing keyboards, shown once in place of the list.
    let tip = app.buttons["Continue"]
    // iOS goes back to its own keyboard after some six seconds when ours is slow to open, as it is
    // the first time on a new, busy Mac.
    for _ in 0..<8 where !dictation.waitForExistence(timeout: 10) {
      XCTAssertTrue(next.waitForExistence(timeout: 10))
      next.press(forDuration: 1.5)
      if choice.waitForExistence(timeout: 5) { choice.tap() } else if tip.exists { tip.tap() }
    }
    XCTAssertTrue(dictation.waitForExistence(timeout: 10))
    eventually("the microphone key is ready") { dictation.value as? String != "Unavailable" }
    eventually("the keyboard does not cover the field") {
      self.practice.frame.maxY <= dictation.frame.minY
    }
  }

  /// Returns as soon as the condition holds, and fails if it never does.
  private func eventually(_ what: String, _ condition: @escaping @MainActor () -> Bool) {
    let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { condition() } }
    let holds = XCTNSPredicateExpectation(predicate: predicate, object: nil)
    // deadline-fallback: the signal is the condition itself, polled by XCTest
    let result = XCTWaiter.wait(for: [holds], timeout: 15)
    // On a busy Mac one look at the app can outlast the whole wait, so a last look decides.
    XCTAssertTrue(
      result == .completed || condition(), "Never happened: \(what)\n\(app.debugDescription)")
  }
}

extension XCUIElement {
  fileprivate var isOff: Bool { value as? String == "0" }
  /// A Settings row answers taps only on the switch at its trailing edge.
  fileprivate func flip() {
    coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
  }
}
