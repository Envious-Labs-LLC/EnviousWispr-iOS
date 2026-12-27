import XCTest

/// Verifies the Dictionary tab Words/Snippets switch, starters, editing, keyword checks, empty state, and VoiceOver audit.
@MainActor final class SnippetsUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_SNIPPETS_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  private var isPictureOnlyRun: Bool {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SNIPPETS_PICTURES_ONLY"] == "1"
  }

  override func setUp() async throws {
    continueAfterFailure = false
    reopen(app)
  }

  func testSnippetsFlowPersistenceAndAudit() throws {
    // 1. Dictionary opens on Words by default.
    app.openDictionary()
    capture("00-dictionary-words-default")

    // 2. Switching to Snippets shows both Example starters and default keyword.
    let snippetsSegment = app.buttons["Snippets"]
    XCTAssertTrue(snippetsSegment.appears(within: 10))
    snippetsSegment.tap()
    XCTAssertTrue(app.buttons["Add snippet"].appears(within: 10))
    XCTAssertTrue(rowContaining("Keyword").appears(within: 10))
    XCTAssertTrue(rowContaining("backslash").appears(within: 5))
    capture("01-two-examples")

    // Accessibility audit passes on populated Snippets list.
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    XCTAssertTrue(scrollUntilExists(rowContaining("my email")))
    XCTAssertTrue(scrollUntilExists(rowContaining("my signature")))
    if shotPrefix == "ax5-" {
      capture("01-two-examples-scrolled")
    }
    if shotPrefix == "ax5-" {
      XCTAssertGreaterThanOrEqual(
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Example")).count, 1)
    } else {
      XCTAssertEqual(
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Example")).count, 2)
    }

    // 4. Add sheet with a multi-paragraph long snippet + duplicate error ("already have those words").
    app.buttons["Add snippet"].tap()
    let triggerField = app.textFields["snippet trigger"]
    XCTAssertTrue(triggerField.appears(within: 10))
    triggerField.tap()
    triggerField.typeText("weekly note")

    let editor = app.textViews["snippet expansion"]
    if app.toolbars.buttons["Done"].appears(within: 1) {
      app.toolbars.buttons["Done"].tap()
    }
    XCTAssertTrue(scrollUntilExists(editor))
    editor.tap()
    editor.typeText(
      "Hi team,\n\nHere is our weekly status update for tomorrow morning:\n1. Finished all core tests and verified device rules.\n2. Next step is final polish review across Dark mode, compact screens, and large text.\n3. Let me know if anything should change before shipping.\n\nThanks,\nAlex Rivera "
    )
    if app.toolbars.buttons["Done"].appears(within: 2) {
      app.toolbars.buttons["Done"].tap()
    }
    let dateButton = app.buttons["Today's date"]
    XCTAssertTrue(scrollUntilExists(dateButton))
    dateButton.tap()
    let timeButton = app.buttons["Time now"]
    XCTAssertTrue(scrollUntilExists(timeButton))
    timeButton.tap()
    capture("02-add-long-snippet")

    // Verify duplicate error inline ("You already have a snippet for those words: ...").
    _ = scrollDownUntilExists(triggerField)
    triggerField.tap()
    replaceText(in: triggerField, with: "My Email.", tapAtEnd: true)
    app.buttons["Save"].tap()
    XCTAssertTrue(
      app.staticTexts.matching(
        NSPredicate(format: "label BEGINSWITH %@", "You already have a snippet for those words:")
      ).firstMatch.appears(within: 5))
    XCTAssertFalse(app.staticTexts["Say \"backslash My Email.\" to paste this snippet."].exists)
    capture("03-duplicate-error")

    // Save with unique trigger and verify in list.
    _ = scrollDownUntilExists(triggerField)
    replaceText(in: triggerField, with: "weekly note", tapAtEnd: true)
    app.buttons["Save"].tap()
    XCTAssertTrue(scrollUntilExists(rowContaining("weekly note")))

    if isPictureOnlyRun {
      return
    }

    // 5. Editing starter clears Example badge and persists across app restart.
    rowContaining("my email").tap()
    let editExpansion = app.textViews["snippet expansion"]
    XCTAssertTrue(editExpansion.appears(within: 10))
    replaceText(in: editExpansion, with: "alex.rivera@example.com", tapAtEnd: true)
    app.buttons["Save"].tap()

    XCTAssertTrue(rowContaining("alex.rivera@example.com").appears(within: 10))
    XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Example")).count, 1)

    reopen(app)
    app.openTab("Dictionary")
    app.buttons["Snippets"].tap()
    XCTAssertTrue(rowContaining("alex.rivera@example.com").appears(within: 10))

    // 6. Keyword validation refuses multi-word and resets blank to backslash.
    rowContaining("Keyword").tap()
    let keywordField = app.textFields["snippet keyword"]
    XCTAssertTrue(keywordField.appears(within: 10))
    replaceText(in: keywordField, with: "hey wispr", tapAtEnd: false)
    app.buttons["Save"].tap()
    XCTAssertTrue(app.staticTexts["Choose a single word for the keyword."].appears(within: 5))

    replaceText(in: keywordField, with: "macro", tapAtEnd: false)
    app.buttons["Save"].tap()
    XCTAssertTrue(rowContaining("macro").appears(within: 10))

    rowContaining("Keyword").tap()
    XCTAssertTrue(keywordField.appears(within: 10))
    replaceText(in: keywordField, with: "", tapAtEnd: false)
    app.buttons["Save"].tap()
    XCTAssertTrue(rowContaining("backslash").appears(within: 10))

    // 7. Deleting all snippets shows empty state and survives restart.
    for trigger in ["weekly note", "my email", "my signature"] {
      XCTAssertTrue(scrollDownUntilExists(rowContaining(trigger)) || scrollUntilExists(rowContaining(trigger)))
      rowContaining(trigger).tap()
      XCTAssertTrue(scrollUntilExists(app.buttons["Delete"]))
      app.buttons["Delete"].tap()
    }
    XCTAssertTrue(app.staticTexts["No snippets yet"].appears(within: 10))
    capture("04-empty")

    reopen(app)
    app.openTab("Dictionary")
    app.buttons["Snippets"].tap()
    XCTAssertTrue(app.staticTexts["No snippets yet"].appears(within: 10))
  }

  private func rowContaining(_ substring: String) -> XCUIElement {
    app.buttons.containing(NSPredicate(format: "label CONTAINS %@", substring)).firstMatch
  }

  private func scrollUntilExists(_ element: XCUIElement, inside container: XCUIElement? = nil) -> Bool {
    if element.appears(within: 2) { return true }
    let target = container ?? app
    for _ in 0..<5 {
      target.swipeUp()
      if element.appears(within: 1) { return true }
    }
    return false
  }

  private func scrollDownUntilExists(_ element: XCUIElement) -> Bool {
    if element.exists && element.isHittable { return true }
    for _ in 0..<5 {
      app.swipeDown()
      if element.exists && element.isHittable { return true }
    }
    return false
  }

  private func replaceText(in element: XCUIElement, with replacement: String, tapAtEnd: Bool) {
    if tapAtEnd {
      element.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.9)).tap()
    } else {
      element.tap()
    }
    let current = element.value as? String ?? ""
    if !current.isEmpty {
      let deletes = String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2)
      element.typeText(deletes)
    }
    if !replacement.isEmpty {
      element.typeText(replacement)
    }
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
