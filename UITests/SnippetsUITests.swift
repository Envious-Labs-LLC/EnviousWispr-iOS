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

  func test1SnippetsFlowPersistenceAndAudit() throws {
    // 1. Dictionary opens on Words by default.
    app.openDictionary()
    capture("00-dictionary-words-default")

    // 2. Switching to Snippets shows both Example starters and default keyword.
    let snippetsSegment = app.buttons["Snippets"]
    XCTAssertTrue(snippetsSegment.appears(within: 10))
    snippetsSegment.tap()
    XCTAssertTrue(app.buttons["Add snippet"].firstMatch.appears(within: 10))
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
    app.buttons["Add snippet"].firstMatch.tap()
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
    XCTAssertEqual(
      app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Example")).count, 1)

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
      XCTAssertTrue(
        scrollDownUntilExists(rowContaining(trigger)) || scrollUntilExists(rowContaining(trigger)))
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

  func test2SnippetsDictationInAppAndKeyboard() throws {
    if isPictureOnlyRun {
      return
    }
    addTeardownBlock { @MainActor in
      self.app.launchArguments = ["-simulatorSpeech", ""]
    }

    // 1. Ensure fixtures exist with made-up names ("alex.rivera@example.com", "Alex Rivera", "status stamp").
    app.openDictionary()
    let snippetsSegment = app.buttons["Snippets"]
    XCTAssertTrue(snippetsSegment.appears(within: 10))
    snippetsSegment.tap()
    XCTAssertTrue(app.buttons["Add snippet"].firstMatch.appears(within: 10))
    ensureSnippet(trigger: "my email", expansion: "alex.rivera@example.com")
    ensureSnippet(trigger: "my signature", expansion: "Thanks,\nAlex Rivera")
    ensureSnippet(trigger: "status stamp", expansion: "Logged {{date}} at {{time}}")
    ensureSnippet(trigger: "blue folder", expansion: "The blue folder.")

    // 2. App dictation path with scripted utterances across core snippet scenarios.
    let appPhrases = [
      "Backslash my email.",
      "Backslash my signature.",
      "Um, send it to backslash my email before five pm.",
      "Backslash status stamp.",
      "明日の会議の資料は backslash my email まで送ってください。",
      "Please check my email before lunch.",
    ]
    app.launchArguments = [
      "-firstRun", "finished",
      "-simulatorSpeech", appPhrases.joined(separator: "|||"),
    ]
    reopen(app)
    app.launchArguments = []

    for verify in [
      { (text: String) in XCTAssertEqual(text, "alex.rivera@example.com") },
      { (text: String) in XCTAssertEqual(text, "Thanks,\nAlex Rivera") },
      { (text: String) in
        XCTAssertTrue(text.contains("alex.rivera@example.com"), text)
        XCTAssertTrue(text.contains("5:00 PM"), text)
      },
      { (text: String) in
        XCTAssertTrue(text.hasPrefix("Logged "), text)
        XCTAssertFalse(text.contains("{{date}}"), text)
        XCTAssertFalse(text.contains("{{time}}"), text)
      },
      { (text: String) in
        XCTAssertEqual(text, "明日の会議の資料は alex.rivera@example.com まで送ってください。")
      },
      { (text: String) in XCTAssertEqual(text, "Please check my email before lunch.") },
    ] {
      app.openTab("Home")
      app.startDictating()
      let finish = app.buttons["Finish"]
      XCTAssertTrue(finish.appears(within: 10))
      finish.tap()
      let words = app.staticTexts["dictated words"]
      XCTAssertTrue(words.appears(within: 20))
      verify(words.label)
      app.buttons["Done"].tap()
      XCTAssertTrue(app.buttons["dictate"].appears(within: 10))
    }

    // 3. Keyboard dictation path + verification that KeyboardLearning does not learn from snippet text.
    ensureKeyboardReadyAndOpenPractice()
    app.launchArguments = [
      "-firstRun", "finished",
      "-simulatorSpeech",
      ["Backslash my email.", "Send it to backslash my email.", "Backslash blue folder."].joined(
        separator: "|||"),
    ]
    reopen(app)
    app.launchArguments = []
    showOurKeyboardInPractice()

    if app.buttons["Dismiss"].appears(within: 1) {
      app.buttons["Dismiss"].tap()
    }

    let practice = app.descendants(matching: .any)["practice"]
    let startMic = app.buttons["Start dictation"]
    XCTAssertTrue(startMic.appears(within: 10))
    startMic.tap()
    XCTAssertTrue(app.staticTexts["Listening"].waitForExistence(timeout: 15))
    app.buttons["Finish dictation"].tap()
    waitUntil("single snippet typed into keyboard field") {
      (practice.value as? String ?? "").contains("alex.rivera@example.com")
    }

    XCTAssertTrue(startMic.appears(within: 10))
    startMic.tap()
    XCTAssertTrue(app.staticTexts["Listening"].waitForExistence(timeout: 15))
    app.buttons["Finish dictation"].tap()
    waitUntil("mixed snippet sentence typed into keyboard field") {
      (practice.value as? String ?? "").contains(
        "alex.rivera@example.com send it to alex.rivera@example.com.")
    }

    // Edit directly inside the inserted snippet output; KeyboardLearning must not learn or show pill.
    for _ in 0..<4 { app.keys["Delete"].tap() }
    for letter in ["J", "o", "r", "d", "a", "n", "Space"] {
      if app.keys[letter].exists {
        app.keys[letter].tap()
      } else {
        app.keys[letter.lowercased()].tap()
      }
    }
    let learnedPill = app.staticTexts.matching(
      NSPredicate(format: "label CONTAINS[c] %@", "added to dictionary")
    ).firstMatch
    XCTAssertFalse(learnedPill.waitForExistence(timeout: 3))

    // Typing "send it to the " before a snippet starting with "The" keeps both its capital and "The".
    for key in [
      "s", "e", "n", "d", "Space", "i", "t", "Space", "t", "o", "Space", "t", "h", "e", "Space",
    ] {
      if app.keys[key].exists {
        app.keys[key].tap()
      } else if app.keys[key.uppercased()].exists {
        app.keys[key.uppercased()].tap()
      } else {
        app.keys[key.lowercased()].tap()
      }
    }
    XCTAssertTrue(startMic.appears(within: 10))
    startMic.tap()
    XCTAssertTrue(app.staticTexts["Listening"].waitForExistence(timeout: 15))
    app.buttons["Finish dictation"].tap()
    waitUntil("snippet starting with The after the keeps capital and The") {
      (practice.value as? String ?? "").contains("it to the The blue folder.")
    }
  }

  private func ensureSnippet(trigger: String, expansion: String) {
    if scrollDownUntilExists(rowContaining(trigger)) || scrollUntilExists(rowContaining(trigger)) {
      rowContaining(trigger).tap()
      let editExpansion = app.textViews["snippet expansion"]
      XCTAssertTrue(editExpansion.appears(within: 10))
      if (editExpansion.value as? String) != expansion {
        replaceText(in: editExpansion, with: expansion, tapAtEnd: true)
        app.buttons["Save"].tap()
      } else {
        app.navigationBars.buttons.element(boundBy: 0).tap()
      }
      return
    }
    app.buttons["Add snippet"].firstMatch.tap()
    let triggerField = app.textFields["snippet trigger"]
    XCTAssertTrue(triggerField.appears(within: 10))
    triggerField.tap()
    triggerField.typeText(trigger)
    if app.toolbars.buttons["Done"].appears(within: 1) {
      app.toolbars.buttons["Done"].tap()
    }
    let editor = app.textViews["snippet expansion"]
    XCTAssertTrue(scrollUntilExists(editor))
    editor.tap()
    editor.typeText(expansion)
    if app.toolbars.buttons["Done"].appears(within: 1) {
      app.toolbars.buttons["Done"].tap()
    }
    app.buttons["Save"].tap()
    XCTAssertTrue(scrollUntilExists(rowContaining(trigger)))
  }

  private func ensureKeyboardReadyAndOpenPractice() {
    app.openPage("Typing")
    let practice = app.descendants(matching: .any)["practice"]
    XCTAssertTrue(practice.appears(within: 10))
    let either = app.buttons.matching(
      NSPredicate(format: "label IN %@", ["Emoji", "Next keyboard", "Start dictation"])
    ).firstMatch
    KeyboardOpening(for: practice).open(until: either)
    if app.buttons["Start dictation"].appears(within: 2) { return }

    let next = app.buttons["Next keyboard"]
    let choice = app.tables.staticTexts["EnviousWispr"]
    if next.appears(within: 2) {
      next.press(forDuration: 1.5)
      if choice.appears(within: 3) {
        choice.tap()
        if app.buttons["Start dictation"].appears(within: 5) { return }
      }
    }

    // Fresh simulator without keyboard enabled yet: run first-run setup cleanly.
    let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    app.launchArguments = ["-simulatorFirstRun", "pending"]
    reopen(app, showingFirstRun: true)
    app.launchArguments = []
    if app.buttons["Continue"].appears(within: 5) {
      app.buttons["Continue"].tap()
      let allow = springboard.alerts.buttons["Allow"].firstMatch
      if allow.waitForExistence(timeout: 10) { allow.tap() }
    }
    settings.terminate()
    let row = settings.buttons["Keyboards"]
    for _ in 0..<3 {
      app.activate()
      if app.buttons["Start dictation"].exists { app.buttons["Next keyboard"].firstMatch.tap() }
      if app.buttons["EnviousWispr is not in the list"].appears(within: 2) {
        app.buttons["EnviousWispr is not in the list"].tap()
      }
      if app.buttons["Open Settings"].firstMatch.appears(within: 10) {
        app.buttons["Open Settings"].firstMatch.tap()
      }
      if row.appears(within: 20) { break }
    }
    XCTAssertTrue(row.exists)
    row.tap()
    let keyboard = settings.switches["EnviousWispr"]
    XCTAssertTrue(keyboard.appears(within: 10))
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
      if allow.waitForExistence(timeout: 10) { allow.tap() }
    }
    waitUntil("Full Access enabled") { (access.value as? String) != "0" }
    settings.terminate()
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
    waitUntil("microphone key ready") { (dictation.value as? String) != "Unavailable" }
  }

  private func waitUntil(_ description: String, _ condition: @escaping @MainActor () -> Bool) {
    if condition() { return }
    let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { condition() } }
    let exp = XCTNSPredicateExpectation(predicate: predicate, object: nil)
    // deadline-fallback: the signal is the condition itself, polled by XCTest
    let result = XCTWaiter.wait(for: [exp], timeout: 15)
    XCTAssertTrue(result == .completed || condition(), "Timed out: \(description)")
  }

  private func rowContaining(_ substring: String) -> XCUIElement {
    app.buttons.containing(NSPredicate(format: "label CONTAINS %@", substring)).firstMatch
  }

  private func scrollUntilExists(_ element: XCUIElement, inside container: XCUIElement? = nil)
    -> Bool
  {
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
