import XCTest

/// The voice note widget on the Home Screen, with the app closed: what only iOS can show. Like the
/// end to end run, it runs when a change touches recording or the widget:
/// `scripts/test-app.sh "iPhone 17" -only-testing:EnviousWisprUITests/VoiceNoteWidgetTests`.
///
/// Words and microphone are the Simulator's own, so this says nothing about a real iPhone's.
@MainActor final class VoiceNoteWidgetTests: XCTestCase {
  private let app = XCUIApplication()
  private let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
  /// Where each of the two lies on the Home Screen.
  private var wide = CGRect.zero
  private var small = CGRect.zero

  override func setUp() async throws { continueAfterFailure = false }

  func testNotesOnTheHomeScreen() {
    let said =
      "Um, call the landlord about the boiler. It gets fixed on Friday morning. "
      + "Also ask him about the parking spot, and send him the insurance paper before the tenth. "
      + "Then book the back room for the birthday, for eight people, and bring our own cake."
    // Its first sentence only: from three notes on, and other tests leave some, the wide widget
    // shows what follows on a line of its own.
    let note = "Call the landlord about the boiler."
    // The first one is for the microphone's permission.
    app.launchArguments = [
      "-simulatorFirstRun", "finished", "-simulatorSpeech",
      "Hello there.|||\(said)|||The other way round.",
    ]
    reopen(app)
    app.launchArguments = []
    app.startDictating()
    app.finishDictating(reading: "Hello there.")
    app.terminate()

    XCUIDevice.shared.press(.home)
    place(small: false)
    place(small: true)
    let panels = home.buttons.matching(identifier: record).allElementsBoundByIndex.map(\.frame)
    let upright = panels.first { $0.height > $0.width }
    let flat = panels.first { $0.height < $0.width }
    guard let upright, let flat else { return XCTFail("both are there") }
    wide = upright
    wide.size.width = home.frame.width - 2 * upright.minX
    small = flat
    small.size.height = flat.width
    take("1 one note")
    XCTAssertTrue(shows("Hello there.", in: wide))
    XCTAssertTrue(shows("Hello there.", in: small))
    tapAllOver(wide, "one note")
    tapAllOver(small, "one note")
    // Left open, for the end.
    if button("Back to your notes", in: small) == nil {
      tap("Hello there.", in: small, until: "Back to your notes")
    }

    // The app is closed. A double tap in the middle of the button starts one recording, and does
    // not end it.
    button(record, in: wide)?.doubleTap()
    XCTAssertTrue(shows(stop, in: wide, within: 30))
    XCTAssertEqual(app.state, .runningBackground, "nothing but the Home Screen is on screen")
    // The words come while the person talks.
    XCTAssertTrue(shows("Um, call the landlord", in: wide))
    take("2 talking")
    // What scrolled away can be looked at, and stays there while more is said.
    XCTAssertTrue(shows("Earlier words", in: wide, within: 30))
    XCTAssertFalse(shows("Um, call", in: wide, within: 0))
    tap("Earlier words", in: wide, until: "Um, call")
    take("3 looking back")
    tapAllOver(wide, "talking", to: 0.7)
    XCTAssertTrue(shows("our own cake", in: small, within: 30))
    XCTAssertTrue(shows("Um, call", in: wide), "still looking back")
    take("4 still looking back")
    tap(stop, in: small, until: "Copy")
    take("5 saved")
    // Right away, while the lips still move.
    tap("Copy", in: small, until: "Copied")
    XCTAssertNotEqual(app.state, .runningForeground, "still nothing but the Home Screen")
    XCTAssertTrue(shows(note, in: wide), "tidied")

    // By itself, without the app.
    XCTAssertTrue(shows("Hello there.", in: wide, within: 30), "both notes")
    take("6 two notes")

    // Read and copied right there.
    tap(note, in: wide, until: "Page down")
    take("7 open")
    tap("Page down", in: wide, until: "Page up")
    take("8 next page")
    tap("Copy", in: wide, until: "Copied")
    take("9 copied")
    XCTAssertTrue(goesAway("Copied"))
    tapAllOver(wide, "open")
    // The last taps may have closed it.
    if button("Back to your notes", in: wide) != nil {
      tap("Back to your notes", in: wide, until: "Hello there.")
    }

    // A note that is deleted in the app leaves the widget.
    app.activate()
    let row = app.dictation(reading: note)
    XCTAssertTrue(row.appears(within: 15))
    row.tap()
    XCTAssertTrue(app.navigationBars["Dictation"].appears(within: 15))
    app.buttons["Delete"].firstMatch.tap()
    app.sheets.buttons["Delete"].firstMatch.tap()
    XCTAssertTrue(app.dictation(reading: "Hello there.").appears(within: 10))
    XCUIDevice.shared.press(.home)
    XCTAssertTrue(goesAway(note))
    XCTAssertTrue(shows("Hello there.", in: small))
    XCTAssertNil(button("Back to your notes", in: small), "the list, not what was open long ago")
    take("10 one left")

    // The other two buttons.
    tap(record, in: small, until: stop)
    tap(stop, in: wide, until: "Copy")
    XCTAssertTrue(shows("The other way round.", in: wide))
    XCTAssertNotEqual(app.state, .runningForeground, "still nothing but the Home Screen")
    take("11 the other way round")
  }

  private let record = "Record a voice note"
  private let stop = "Finish the note"

  /// A person who tries to scroll or misses a button stays on the Home Screen.
  private func tapAllOver(_ widget: CGRect, _ when: String, to right: Double = 1) {
    let isWide = widget.width > 1.5 * widget.height
    // Beside the record button.
    let across = isWide ? [0.32, 0.55, 0.83, 0.97] : [0.04, 0.3, 0.6, 0.96]
    for y in isWide ? [0.05, 0.34, 0.67, 0.95] : [0.36, 0.7, 0.95] {
      for x in across where x < right {
        point(x, y, in: widget).tap()
        XCTAssertNotEqual(app.state, .runningForeground, "\(when): \(x), \(y)")
      }
    }
    point(0.6, 0.9, in: widget).press(forDuration: 0.02, thenDragTo: point(0.6, 0.4, in: widget))
    XCTAssertNotEqual(app.state, .runningForeground, "\(when): scrolling")
  }

  private func point(_ x: Double, _ y: Double, in widget: CGRect) -> XCUICoordinate {
    home.coordinate(withNormalizedOffset: .zero).withOffset(
      CGVector(dx: widget.minX + x * widget.width, dy: widget.minY + y * widget.height))
  }

  /// iOS can lose a tap while it draws the widget again. A person would tap once more.
  private func tap(_ label: String, in widget: CGRect, until next: String) {
    for _ in 0..<4 {
      button(label, in: widget)?.tap()
      if shows(next, in: widget, within: 5) { return }
    }
    XCTFail("\(label) does not lead to \(next)")
  }

  /// iOS shows the widgets to a test as part of the Home Screen, and both have the same buttons.
  private func button(_ label: String, in widget: CGRect) -> XCUIElement? {
    first(home.buttons, label, in: widget)
  }

  private func first(_ query: XCUIElementQuery, _ label: String, in widget: CGRect) -> XCUIElement?
  {
    let found = query.matching(NSPredicate(format: "label CONTAINS %@", label))
    return found.allElementsBoundByIndex.first {
      widget.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY))
    }
  }

  private func shows(_ label: String, in widget: CGRect, within seconds: TimeInterval = 15) -> Bool
  {
    // Words that are no button too.
    wait(within: seconds) { first(home.descendants(matching: .any), label, in: widget) != nil }
  }

  /// Gone from both widgets. Only counts: to ask a button where it is just as it goes ends the test.
  private func goesAway(_ label: String) -> Bool {
    let found = home.buttons.matching(NSPredicate(format: "label CONTAINS %@", label))
    return wait(within: 15) { found.count == 0 }
  }

  private func wait(within seconds: TimeInterval, until isSo: () -> Bool) -> Bool {
    let end = Date.now + seconds
    while !isSo() {
      guard Date.now < end else { return false }
      // deadline-fallback: iOS does not say when a widget has changed, so this looks again.
      RunLoop.current.run(until: .now + 0.3)
    }
    return true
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
    let found = home.cells.containing(NSPredicate(format: "label CONTAINS 'EnviousWispr'"))
    // iOS may not have read the widgets of a new app yet. Then the same search finds them later.
    for _ in 0..<3 where !found.firstMatch.appears(within: 5) {
      search.buttons.firstMatch.tap()
      search.typeText("EnviousWispr")
    }
    tap(found)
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
    XCTAssertTrue(home.buttons[record].firstMatch.appears(within: 15))
  }

  private func tap(_ found: XCUIElementQuery) { tap(found.firstMatch) }

  private func tap(_ element: XCUIElement) {
    XCTAssertTrue(element.appears(within: 15), "\(element)")
    element.tap()
  }

  private func take(_ name: String) {
    // settle: iOS blends the old look into the new one. No check depends on it.
    _ = wait(within: 0.7) { false }
    let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    picture.name = name
    picture.lifetime = .keepAlways
    add(picture)
  }
}
