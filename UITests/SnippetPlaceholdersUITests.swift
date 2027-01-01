import XCTest

@MainActor final class SnippetPlaceholdersUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_SNIPPET_PLACEHOLDERS_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func test1DateMonthYearPlaceholderChipsAndDarkMode() throws {
    reopen(app)
    openSnippets()

    app.buttons["Add snippet"].firstMatch.tap()
    let triggerField = app.textFields["snippet trigger"]
    XCTAssertTrue(triggerField.appears(within: 10))
    triggerField.tap()
    triggerField.typeText("date parts")

    let editor = app.textViews["snippet expansion"]
    XCTAssertTrue(editor.appears(within: 10))
    editor.tap()

    let chipSpecs: [(id: String, label: String)] = [
      ("snippet fill-in date", "Date"),
      ("snippet fill-in time", "Time"),
      ("snippet fill-in day", "Day"),
      ("snippet fill-in month", "Month"),
      ("snippet fill-in year", "Year"),
    ]
    for spec in chipSpecs {
      let chip = app.buttons[spec.id]
      XCTAssertTrue(chip.appears(within: 5), "Missing chip \(spec.id)")
      XCTAssertEqual(chip.label, spec.label)
      app.bringOnScreen(chip, named: spec.label)
      XCTAssertGreaterThanOrEqual(chip.frame.height, 44)
      XCTAssertGreaterThanOrEqual(chip.frame.width, 44)
    }

    for id in ["snippet fill-in day", "snippet fill-in month", "snippet fill-in year"] {
      let chip = app.buttons[id]
      app.bringOnScreen(chip, named: id)
      if id == "snippet fill-in day" {
        // Verify the leading capsule padding activates the chip too.
        chip.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).tap()
      } else {
        chip.tap()
      }
    }

    let now = Date()
    let expectedDay = now.formatted(
      Date.FormatStyle(
        date: nil, time: nil, locale: .current, calendar: Locale.current.calendar,
        timeZone: .current
      ).weekday(.wide))
    let expectedMonth = now.formatted(
      Date.FormatStyle(
        date: nil, time: nil, locale: .current, calendar: Locale.current.calendar,
        timeZone: .current
      ).month(.wide))
    let expectedYear = now.formatted(
      Date.FormatStyle(
        date: nil, time: nil, locale: .current, calendar: Locale.current.calendar,
        timeZone: .current
      ).year(.defaultDigits))

    let editedText = editor.value as? String ?? ""
    XCTAssertTrue(editedText.contains(expectedDay), "Expected \(expectedDay) in \(editedText)")
    XCTAssertTrue(editedText.contains(expectedMonth), "Expected \(expectedMonth) in \(editedText)")
    XCTAssertTrue(editedText.contains(expectedYear), "Expected \(expectedYear) in \(editedText)")
    XCTAssertFalse(editedText.contains("{{"), editedText)

    dismissKeyboardAndShowTop()
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )
    capture("01-editor-light")

    app.buttons["Save"].tap()

    let savedCard = card("date parts")
    XCTAssertTrue(scrollUntilExists(savedCard), "Saved date parts card not found")
    let cardLabel = savedCard.label
    XCTAssertTrue(cardLabel.contains(expectedDay), "Card missing day: \(cardLabel)")
    XCTAssertTrue(cardLabel.contains(expectedMonth), "Card missing month: \(cardLabel)")
    XCTAssertTrue(cardLabel.contains(expectedYear), "Card missing year: \(cardLabel)")
    XCTAssertFalse(cardLabel.contains("{{"), cardLabel)
    capture("02-list-light")

    // Re-open saved card and confirm placeholders stay resolved cleanly on reload.
    savedCard.tap()
    XCTAssertTrue(editor.appears(within: 10))
    let reloadedText = editor.value as? String ?? ""
    XCTAssertTrue(reloadedText.contains(expectedDay), reloadedText)
    XCTAssertTrue(reloadedText.contains(expectedMonth), reloadedText)
    XCTAssertTrue(reloadedText.contains(expectedYear), reloadedText)
    XCTAssertFalse(reloadedText.contains("{{"), reloadedText)

    // Switch to Dark appearance and capture editor and list.
    let back = app.navigationBars.buttons.element(boundBy: 0)
    if back.exists { back.tap() }
    setAppearance("Dark")
    reopen(app)
    openSnippets()
    XCTAssertTrue(scrollUntilExists(card("date parts")))
    capture("04-list-dark")

    card("date parts").tap()
    XCTAssertTrue(editor.appears(within: 10))
    app.bringOnScreen(app.buttons["snippet fill-in year"], named: "Year")
    for id in [
      "snippet fill-in date", "snippet fill-in time", "snippet fill-in day",
      "snippet fill-in month", "snippet fill-in year",
    ] {
      let chip = app.buttons[id]
      XCTAssertTrue(chip.exists, "Missing chip \(id) in Dark editor")
      XCTAssertGreaterThanOrEqual(chip.frame.height, 44)
    }
    capture("03-editor-dark")

    // Clean up saved test snippet and restore System appearance.
    XCTAssertTrue(scrollUntilExists(app.buttons["Delete"]))
    app.buttons["Delete"].tap()
    setAppearance("System")
  }

  func test2Accessibility5PlaceholderChipsLayout() throws {
    app.launchArguments = [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    reopen(app)
    app.launchArguments = []
    openSnippets()

    app.buttons["Add snippet"].firstMatch.tap()
    let triggerField = app.textFields["snippet trigger"]
    XCTAssertTrue(triggerField.appears(within: 10))
    triggerField.tap()
    triggerField.typeText("ax5 date parts")

    let editor = app.textViews["snippet expansion"]
    XCTAssertTrue(editor.appears(within: 10))
    editor.tap()

    for id in [
      "snippet fill-in day", "snippet fill-in month", "snippet fill-in year",
    ] {
      let chip = app.buttons[id]
      XCTAssertTrue(chip.appears(within: 10), "Missing chip \(id) at AX5")
      app.bringOnScreen(chip, named: id)
      XCTAssertGreaterThanOrEqual(chip.frame.height, 44)
      chip.tap()
    }

    let now = Date()
    let expectedDay = now.formatted(
      Date.FormatStyle(
        date: nil, time: nil, locale: .current, calendar: Locale.current.calendar,
        timeZone: .current
      ).weekday(.wide))
    let expectedMonth = now.formatted(
      Date.FormatStyle(
        date: nil, time: nil, locale: .current, calendar: Locale.current.calendar,
        timeZone: .current
      ).month(.wide))
    let expectedYear = now.formatted(
      Date.FormatStyle(
        date: nil, time: nil, locale: .current, calendar: Locale.current.calendar,
        timeZone: .current
      ).year(.defaultDigits))

    let editedText = editor.value as? String ?? ""
    XCTAssertTrue(editedText.contains(expectedDay), "Expected \(expectedDay) in \(editedText)")
    XCTAssertTrue(editedText.contains(expectedMonth), "Expected \(expectedMonth) in \(editedText)")
    XCTAssertTrue(editedText.contains(expectedYear), "Expected \(expectedYear) in \(editedText)")
    XCTAssertFalse(editedText.contains("{{"), editedText)
    dismissKeyboardAndShowTop()
    app.bringOnScreen(app.buttons["snippet fill-in year"], named: "Year")
    capture("05-editor-ax5")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    app.buttons["Save"].tap()
    let savedCard = card("ax5 date parts")
    XCTAssertTrue(scrollUntilExists(savedCard), "Saved ax5 card not found")
    let cardLabel = savedCard.label
    XCTAssertTrue(cardLabel.contains(expectedDay), "AX5 card missing day: \(cardLabel)")
    XCTAssertTrue(cardLabel.contains(expectedMonth), "AX5 card missing month: \(cardLabel)")
    XCTAssertTrue(cardLabel.contains(expectedYear), "AX5 card missing year: \(cardLabel)")
    XCTAssertFalse(cardLabel.contains("{{"), cardLabel)
    capture("06-list-ax5")

    savedCard.tap()
    XCTAssertTrue(scrollUntilExists(app.buttons["Delete"]))
    app.buttons["Delete"].tap()
  }

  private func openSnippets() {
    app.openDictionary()
    let snippetsSegment = app.buttons["Snippets"]
    XCTAssertTrue(snippetsSegment.appears(within: 10))
    snippetsSegment.tap()
    XCTAssertTrue(app.buttons["Add snippet"].firstMatch.appears(within: 10))
  }

  private func card(_ words: String, keyword: String = "backslash") -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Say \(keyword) \(words)"))
      .firstMatch
  }

  private func setAppearance(_ segment: String) {
    app.openTab("Settings")
    let picker = app.segmentedControls["Appearance"]
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    let button = picker.buttons[segment]
    XCTAssertTrue(button.appears(within: 5))
    button.tap()
    eventually("\(segment) appearance selected") { button.isSelected }
  }

  private func scrollUntilExists(_ element: XCUIElement) -> Bool {
    if element.appears(within: 2) { return true }
    for _ in 0..<6 {
      app.swipeUp()
      if element.appears(within: 1) { return true }
    }
    return false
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

  private func dismissKeyboardAndShowTop() {
    for _ in 0..<4 where app.keyboards.firstMatch.exists {
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        .press(
          forDuration: 0.05,
          thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)),
          withVelocity: .default, thenHoldForDuration: 0.1)
    }
    _ = app.keyboards.firstMatch.waitForNonExistence(timeout: 3)
  }

  private func capture(_ name: String) {
    guard let shotsDirectory else { return }
    let folder = URL(fileURLWithPath: shotsDirectory, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(shotPrefix)\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
  }
}
