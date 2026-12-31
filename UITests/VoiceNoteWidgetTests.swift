import XCTest

/// The voice note widget on the Home Screen, with the app closed: what only iOS can show. Like the
/// end to end run, it runs when a change touches recording or the widget:
/// `scripts/test-app.sh "iPhone 17" -only-testing:EnviousWisprUITests/VoiceNoteWidgetTests`.
///
/// Words and microphone are the Simulator's own, so this says nothing about a real iPhone's.
@MainActor final class VoiceNoteWidgetTests: XCTestCase {
  private let app = XCUIApplication()
  private let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
  /// iOS shows these to a test as part of the Home Screen.
  private var record: XCUIElement { home.buttons["Record a voice note"].firstMatch }
  private var stop: XCUIElement { home.buttons["Finish the note"].firstMatch }

  /// iOS lays its own banner over the upper widget for a moment.
  private var lowerStop: XCUIElement? {
    home.buttons.matching(identifier: "Finish the note").allElementsBoundByIndex
      .max { $0.frame.minY < $1.frame.minY }
  }

  override func setUp() async throws { continueAfterFailure = false }

  func testANoteFromTheHomeScreen() {
    let said = "Um, call the landlord about the boiler. It gets fixed on Friday morning."
    let note = "Call the landlord about the boiler. It gets fixed on Friday morning."
    // The first one is for the microphone's permission.
    app.launchArguments = [
      "-simulatorFirstRun", "finished", "-simulatorSpeech", "Hello there.|||\(said)",
    ]
    reopen(app)
    app.launchArguments = []
    app.startDictating()
    app.finishDictating(reading: "Hello there.")
    app.terminate()

    XCUIDevice.shared.press(.home)
    place(small: false)
    place(small: true)
    take("1 at rest")
    XCTAssertTrue(text("Hello there.").appears(within: 10), "the last note is there")

    // The app is closed. A double tap starts one recording, and does not end it.
    record.doubleTap()
    XCTAssertTrue(stop.appears(within: 30))
    XCTAssertEqual(app.state, .runningBackground, "nothing but the Home Screen is on screen")
    // The words come while the person talks.
    XCTAssertTrue(text("Um, call the landlord").appears(within: 15))
    take("2 talking")
    XCTAssertTrue(text("boiler. It gets fixed on Friday morning.").appears(within: 20))
    take("3 more words")
    // iOS can lose a tap while it draws the widget again. A person would tap once more.
    for _ in 0..<3 where stop.exists {
      lowerStop?.tap()
      if stop.waitForNonExistence(timeout: 5) { break }
    }
    XCTAssertEqual(app.state, .runningBackground, "still nothing but the Home Screen")
    // On both, and the one that was tapped is the last to know.
    XCTAssertTrue(
      home.staticTexts.matching(identifier: "Saved").element(boundBy: 1).appears(within: 20))
    take("4 saved")
    XCTAssertTrue(text(note).exists, "tidied")
    XCTAssertFalse(text(said).exists)

    // By itself, without the app.
    XCTAssertTrue(home.staticTexts["Saved"].firstMatch.waitForNonExistence(timeout: 30))
    take("5 at rest again")

    // The note opens in the app, and leaves the widget when it is deleted there.
    text(note).tap()
    XCTAssertTrue(app.navigationBars["Dictation"].appears(within: 15))
    XCTAssertEqual(app.staticTexts["words"].label, note)
    app.buttons["Delete"].firstMatch.tap()
    app.sheets.buttons["Delete"].firstMatch.tap()
    XCTAssertTrue(app.dictation(reading: "Hello there.").appears(within: 10))
    XCUIDevice.shared.press(.home)
    XCTAssertTrue(text(note).waitForNonExistence(timeout: 15))
    take("6 nothing left")
  }

  /// Words on the Home Screen, however many come after them.
  private func text(_ words: String) -> XCUIElement {
    home.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
  }

  /// Puts the widget there as a person does.
  private func place(small: Bool) {
    XCTAssertTrue(home.icons.firstMatch.appears(within: 15))
    home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.66)).press(forDuration: 2)
    tap(home.buttons["Edit"])
    tap(home.buttons["Add Widget"])
    let search = home.searchFields.firstMatch
    tap(search)
    search.typeText("EnviousWispr")
    tap(home.cells.containing(NSPredicate(format: "label CONTAINS 'EnviousWispr'")))
    let add = home.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'"))
    XCTAssertTrue(add.firstMatch.appears(within: 15))
    take(small ? "0 gallery small" : "0 gallery")
    if !small {
      home.swipeLeft()
      take("0 gallery medium")
    }
    tap(add)
    // Ends the editing on every iPhone. Not all have a button for it on screen.
    XCTAssertTrue(add.firstMatch.waitForNonExistence(timeout: 10))
    XCUIDevice.shared.press(.home)
    XCTAssertTrue(record.appears(within: 15))
  }

  private func tap(_ found: XCUIElementQuery) { tap(found.firstMatch) }

  private func tap(_ element: XCUIElement) {
    XCTAssertTrue(element.appears(within: 15), "\(element)")
    element.tap()
  }

  private func take(_ name: String) {
    let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    picture.name = name
    picture.lifetime = .keepAlways
    add(picture)
  }
}
