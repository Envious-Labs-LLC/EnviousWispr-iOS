import XCTest

/// Verifies the Dictionary tab Words/Snippets switch, examples, editing, keyword checks, the ones
/// to begin with, and VoiceOver audit.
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
    XCTAssertTrue(changeKeyword("backslash").appears(within: 10))
    capture("01-two-examples")

    // Accessibility audit passes on populated Snippets list.
    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    XCTAssertTrue(scrollUntilExists(card("my email")))
    XCTAssertTrue(scrollUntilExists(card("my signature")))
    if shotPrefix == "ax5-" {
      capture("01-two-examples-scrolled")
    }
    if shotPrefix == "ax5-" {
      XCTAssertGreaterThanOrEqual(examples, 1)
    } else {
      XCTAssertEqual(examples, 2)
    }

    // 4. Add sheet with a multi-paragraph long snippet + duplicate error ("already have those words").
    app.buttons["Add snippet"].firstMatch.tap()
    let triggerField = app.textFields["snippet trigger"]
    XCTAssertTrue(triggerField.appears(within: 10))
    triggerField.tap()
    triggerField.typeText("weekly note")

    let editor = app.textViews["snippet expansion"]
    editor.tap()
    editor.typeText(
      "Hi team,\n\nHere is our weekly status update for tomorrow morning:\n1. Finished all core tests and verified device rules.\n2. Next step is final polish review across Dark mode, compact screens, and large text.\n3. Let me know if anything should change before shipping.\n\nThanks,\nAlex Rivera "
    )
    // Each stands in the text as it is now.
    let withoutDate = editor.value as? String ?? ""
    app.bringOnScreen(app.buttons["Date"], named: "Date")
    app.buttons["Date"].tap()
    let withDate = editor.value as? String ?? ""
    XCTAssertGreaterThan(withDate.count, withoutDate.count)
    app.buttons["Time"].tap()
    let withBoth = editor.value as? String ?? ""
    XCTAssertGreaterThan(withBoth.count, withDate.count)
    XCTAssertFalse(withBoth.contains("{{"), withBoth)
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
    capture("03-duplicate-error")

    // Save with unique trigger and verify in list.
    _ = scrollDownUntilExists(triggerField)
    replaceText(in: triggerField, with: "weekly note", tapAtEnd: true)
    app.buttons["Save"].tap()
    XCTAssertTrue(scrollUntilExists(card("weekly note")))

    if isPictureOnlyRun {
      return
    }

    // A time is saved as what fills it in: deleting one letter of it takes it away whole.
    app.buttons["Add snippet"].firstMatch.tap()
    XCTAssertTrue(triggerField.appears(within: 10))
    triggerField.tap()
    triggerField.typeText("stamp")
    editor.tap()
    editor.typeText("At ")
    app.buttons["Time"].tap()
    app.buttons["Save"].tap()
    XCTAssertTrue(scrollUntilExists(card("stamp")))
    card("stamp").tap()
    XCTAssertTrue(app.buttons["Delete"].appears(within: 10))
    XCTAssertGreaterThan((editor.value as? String ?? "").count, "At 1:00".count)
    editor.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.9)).tap()
    // The space after it, and then its last letter.
    for _ in 0..<2 { editor.typeText(XCUIKeyboardKey.delete.rawValue) }
    waitUntil("the time is gone whole") { editor.value as? String == "At " }
    XCTAssertTrue(scrollUntilExists(app.buttons["Delete"]))
    app.buttons["Delete"].tap()

    // 5. Editing starter clears Example badge and persists across app restart.
    card("my email").tap()
    let editExpansion = app.textViews["snippet expansion"]
    XCTAssertTrue(editExpansion.appears(within: 10))
    replaceText(in: editExpansion, with: "alex.rivera@example.com", tapAtEnd: true)
    app.buttons["Save"].tap()

    XCTAssertTrue(card("my email, get alex.rivera@example.com").appears(within: 10))
    XCTAssertEqual(examples, 1)

    reopen(app)
    app.openTab("Dictionary")
    app.buttons["Snippets"].tap()
    XCTAssertTrue(card("my email, get alex.rivera@example.com").appears(within: 10))

    // 6. Keyword validation refuses multi-word and resets blank to backslash.
    XCTAssertTrue(scrollUntilExists(changeKeyword("backslash")))
    changeKeyword("backslash").tap()
    let keywordField = app.textFields["snippet keyword"]
    XCTAssertTrue(keywordField.appears(within: 10))
    replaceText(in: keywordField, with: "hey wispr", tapAtEnd: false)
    app.buttons["Save"].tap()
    XCTAssertTrue(app.staticTexts["Choose a single word for the keyword."].appears(within: 5))

    replaceText(in: keywordField, with: "macro", tapAtEnd: false)
    app.buttons["Save"].tap()
    // Every card says it.
    XCTAssertTrue(card("my email", keyword: "macro").appears(within: 10))

    changeKeyword("macro").tap()
    XCTAssertTrue(keywordField.appears(within: 10))
    replaceText(in: keywordField, with: "", tapAtEnd: false)
    app.buttons["Save"].tap()
    XCTAssertTrue(changeKeyword("backslash").appears(within: 10))

    // 7. Deleting all snippets leaves the ones to begin with, and survives restart.
    for trigger in ["weekly note", "my email", "my signature"] {
      XCTAssertTrue(scrollDownUntilExists(card(trigger)) || scrollUntilExists(card(trigger)))
      card(trigger).tap()
      XCTAssertTrue(scrollUntilExists(app.buttons["Delete"]))
      app.buttons["Delete"].tap()
    }
    XCTAssertTrue(app.buttons["my email"].appears(within: 10))
    XCTAssertFalse(card("").exists)
    capture("04-empty")

    reopen(app)
    app.openTab("Dictionary")
    app.buttons["Snippets"].tap()
    XCTAssertTrue(app.buttons["my email"].appears(within: 10))
    XCTAssertFalse(card("").exists)

    // 8. One to begin with opens with what to say filled in.
    app.buttons["my email"].tap()
    let fresh = app.textViews["snippet expansion"]
    XCTAssertTrue(fresh.appears(within: 10))
    XCTAssertEqual(app.textFields["snippet trigger"].value as? String, "my email")
    fresh.tap()
    fresh.typeText("alex.rivera@example.com")
    app.buttons["Save"].tap()
    XCTAssertTrue(card("my email, get alex.rivera@example.com").appears(within: 10))
    XCTAssertFalse(app.buttons["my email"].exists)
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

    let areRight: [@MainActor (String) -> Bool] = [
      { $0 == "alex.rivera@example.com" },
      { $0 == "Thanks,\nAlex Rivera" },
      { $0.contains("alex.rivera@example.com") && $0.contains("5:00 PM") },
      { $0.hasPrefix("Logged ") && !$0.contains("{{") },
      { $0 == "明日の会議の資料は alex.rivera@example.com まで送ってください。" },
      { $0 == "Please check my email before lunch." },
    ]
    app.openTab("Home")
    for (phrase, isRight) in zip(appPhrases, areRight) {
      app.startDictating()
      app.buttons["Finish"].tap()
      XCTAssertTrue(app.dictate.appears(within: 30))
      // What is right for one phrase is wrong for the one before it, whose words are still there.
      waitUntil("\(phrase) at the top of the history") { isRight(self.app.newestDictation) }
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
    if scrollDownUntilExists(card(trigger)) || scrollUntilExists(card(trigger)) {
      card(trigger).tap()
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
    let editor = app.textViews["snippet expansion"]
    editor.tap()
    editor.typeText(expansion)
    app.buttons["Save"].tap()
    XCTAssertTrue(scrollUntilExists(card(trigger)))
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
      if app.buttons["Not in the list?"].appears(within: 2) {
        app.buttons["Not in the list?"].tap()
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

  /// The card of a snippet, by how it begins: what to say, and then what one gets.
  private func card(_ words: String, keyword: String = "backslash") -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Say \(keyword) \(words)"))
      .firstMatch
  }

  private var examples: Int {
    app.buttons.matching(NSPredicate(format: "value == 'Example'")).count
  }

  private func changeKeyword(_ keyword: String) -> XCUIElement {
    app.buttons["Change \u{201C}\(keyword)\u{201D}"]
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
