import XCTest

@MainActor final class SnippetsImportExportUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_SNIPPETS_TRANSFER_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
    reopen(app)
  }

  func testPasteImportDuplicatesPersistenceAndAccessibilityAudit() throws {
    app.openDictionary()
    let snippetsSegment = app.buttons["Snippets"]
    XCTAssertTrue(snippetsSegment.appears(within: 10))
    snippetsSegment.tap()

    // Top-level "Add snippet" remains standalone alongside "Import or export" menu.
    XCTAssertTrue(app.buttons["Add snippet"].firstMatch.appears(within: 10))
    let transferMenu = app.buttons["Import or export"].firstMatch
    XCTAssertTrue(transferMenu.appears(within: 10))
    XCTAssertTrue(scrollUntilExists(app.buttons["Change \u{201C}backslash\u{201D}"]))
    capture("01-snippets-list-with-menu")

    // 1. Open Paste snippets, enter new + duplicate snippet lines.
    transferMenu.tap()
    let pasteOption = app.buttons["Paste snippets"]
    XCTAssertTrue(pasteOption.appears(within: 5))
    XCTAssertTrue(app.buttons["Import file"].exists)
    XCTAssertTrue(app.buttons["Export snippets"].exists)
    capture("02-import-export-menu")
    pasteOption.tap()

    let editor = app.textViews["paste snippets editor"]
    XCTAssertTrue(editor.appears(within: 10))
    XCTAssertTrue(app.buttons["Paste"].appears(within: 5))

    // Audit our sheet before the system software keyboard opens.
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    editor.tap()
    editor.typeText("my email => ignored@example.com\nmeeting link => https://meet.example.com")
    if app.buttons["Done"].appears(within: 3) {
      app.buttons["Done"].tap()
    }

    XCTAssertTrue(
      app.staticTexts["1 new, 1 already in your list"].appears(within: 5)
    )

    let importButton = app.buttons["Import"]
    app.bringOnScreen(importButton, named: "Import")
    capture("03-paste-sheet-preview")
    importButton.tap()

    // Verify new snippet imported, starter preserved under Skip duplicates, and keyword unchanged.
    let meetingCard = card("meeting link", expansionPrefix: "https://meet.example.com")
    XCTAssertTrue(scrollDownUntilExists(meetingCard) || scrollUntilExists(meetingCard))
    let starterCard = card("my email", expansionPrefix: "john.doe@example.com")
    XCTAssertTrue(scrollUntilExists(starterCard) || scrollDownUntilExists(starterCard))
    XCTAssertTrue(
      scrollUntilExists(app.buttons["Change \u{201C}backslash\u{201D}"])
        || scrollDownUntilExists(app.buttons["Change \u{201C}backslash\u{201D}"])
    )
    capture("04-after-import")

    // 2. Verify persistence across relaunch.
    reopen(app)
    app.openTab("Dictionary")
    XCTAssertTrue(app.buttons["Snippets"].appears(within: 10))
    app.buttons["Snippets"].tap()
    XCTAssertTrue(scrollDownUntilExists(meetingCard) || scrollUntilExists(meetingCard))

    // 3. Replace existing duplicate ("meeting link") without modifying starter examples.
    app.buttons["Import or export"].firstMatch.tap()
    XCTAssertTrue(app.buttons["Paste snippets"].appears(within: 5))
    app.buttons["Paste snippets"].tap()

    XCTAssertTrue(editor.appears(within: 10))
    editor.tap()
    editor.typeText("meeting link => https://updated.example.com")
    if app.buttons["Done"].appears(within: 3) {
      app.buttons["Done"].tap()
    }
    app.bringOnScreen(
      app.staticTexts["1 already in your list"], named: "1 already in your list")
    XCTAssertTrue(app.staticTexts["1 already in your list"].appears(within: 5))
    XCTAssertFalse(importButton.isEnabled)

    let replaceSegment = app.buttons["Replace existing"]
    app.bringOnScreen(replaceSegment, named: "Replace existing")
    replaceSegment.tap()
    waitUntil("Replace existing selected") { replaceSegment.isSelected && importButton.isEnabled }
    XCTAssertTrue(replaceSegment.isSelected)
    XCTAssertTrue(importButton.isEnabled)
    capture("05-replace-existing")
    app.bringOnScreen(importButton, named: "Import")
    importButton.tap()

    let updatedMeetingCard = card("meeting link", expansionPrefix: "https://updated.example.com")
    XCTAssertTrue(
      scrollDownUntilExists(updatedMeetingCard) || scrollUntilExists(updatedMeetingCard))
    XCTAssertTrue(scrollUntilExists(starterCard) || scrollDownUntilExists(starterCard))

    // 4. Verify explicit CSV format option preserves => inside an expansion cell.
    app.buttons["Import or export"].firstMatch.tap()
    XCTAssertTrue(app.buttons["Paste snippets"].appears(within: 5))
    app.buttons["Paste snippets"].tap()
    XCTAssertTrue(editor.appears(within: 10))
    editor.tap()
    editor.typeText("code example,input => output")
    if app.buttons["Done"].appears(within: 3) {
      app.buttons["Done"].tap()
    }
    let formatPicker = app.buttons["import format picker"].firstMatch
    XCTAssertTrue(formatPicker.appears(within: 5))
    app.bringOnScreen(formatPicker, named: "Import format")
    formatPicker.tap()
    let csvChoice = app.buttons["CSV"]
    XCTAssertTrue(csvChoice.appears(within: 5))
    csvChoice.tap()
    XCTAssertTrue(app.staticTexts["1 new"].appears(within: 5))
    app.bringOnScreen(importButton, named: "Import")
    importButton.tap()
    let csvCard = card("code example", expansionPrefix: "input => output")
    XCTAssertTrue(scrollDownUntilExists(csvCard) || scrollUntilExists(csvCard))

    // 5. Clean up imported test snippets so shared simulator state returns to the two starters.
    for trigger in ["meeting link", "code example"] {
      let importedCard = card(trigger)
      XCTAssertTrue(scrollDownUntilExists(importedCard) || scrollUntilExists(importedCard))
      importedCard.tap()
      let deleteButton = app.buttons["Delete"]
      XCTAssertTrue(deleteButton.appears(within: 10))
      app.bringOnScreen(deleteButton, named: "Delete")
      deleteButton.tap()
    }
    XCTAssertTrue(scrollUntilExists(app.buttons["Change \u{201C}backslash\u{201D}"]))
  }

  private func scrollUntilExists(_ element: XCUIElement) -> Bool {
    if element.appears(within: 2) { return true }
    for _ in 0..<6 {
      app.swipeUp()
      if element.appears(within: 1) { return true }
    }
    return false
  }

  private func scrollDownUntilExists(_ element: XCUIElement) -> Bool {
    if element.appears(within: 2) { return true }
    for _ in 0..<6 {
      app.swipeDown()
      if element.appears(within: 1) { return true }
    }
    return false
  }

  private func card(_ trigger: String, expansionPrefix: String? = nil) -> XCUIElement {
    let prefix =
      expansionPrefix.map { "Say backslash \(trigger), get \($0)" } ?? "Say backslash \(trigger)"
    return app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
  }

  private func waitUntil(_ description: String, _ condition: @escaping @MainActor () -> Bool) {
    if condition() { return }
    let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { condition() } }
    let exp = XCTNSPredicateExpectation(predicate: predicate, object: nil)
    // deadline-fallback: the signal is the condition itself, polled by XCTest
    let result = XCTWaiter.wait(for: [exp], timeout: 5)
    XCTAssertTrue(result == .completed || condition(), "Timed out: \(description)")
  }

  private func capture(_ name: String) {
    guard let dir = shotsDirectory else { return }
    let folder = URL(fileURLWithPath: dir, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(shotPrefix)\(name).png")
    let data = XCUIScreen.main.screenshot().pngRepresentation
    try? data.write(to: file)
  }
}
