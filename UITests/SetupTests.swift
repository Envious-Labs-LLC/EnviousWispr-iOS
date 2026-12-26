import XCTest

@MainActor final class SetupTests: XCTestCase {
  func testTheFirstPageOffersToDictateAndTypingAPlaceToPractise() {
    let app = XCUIApplication()
    reopen(app)
    XCTAssertTrue(app.scrollViews.buttons["Dictate"].appears(within: 20))
    app.openPage("Typing")
    XCTAssertTrue(app.descendants(matching: .any)["practice"].appears(within: 5))
  }

  /// Nobody is held on a page of the first run: here the microphone is refused, then the language
  /// is missing with no network. The first page keeps the way back.
  func testNotNowLeavesTheFirstRunAndTheFirstPageLeadsBack() throws {
    let app = XCUIApplication()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    // The other tests expect to be asked again, not refused.
    addTeardownBlock { @MainActor in app.resetAuthorizationStatus(for: .microphone) }
    app.resetAuthorizationStatus(for: .microphone)
    app.launchArguments = [
      "-simulatorFirstRun", "pending", "-simulatorNoLanguage", "YES",
      "-simulatorDownload", "offline",
    ]
    func answer(_ beginning: String) {
      app.buttons["Continue"].tap()
      let button = springboard.alerts.buttons.matching(
        NSPredicate(format: "label BEGINSWITH %@", beginning)
      ).firstMatch
      // Not `appears`: a tap on a permission alert in its first moment does nothing.
      XCTAssertTrue(button.waitForExistence(timeout: 10))
      button.tap()
    }
    func check() throws {
      Thread.sleep(forTimeInterval: 1)  // settle: no one element says that a page stopped moving
      try app.performAccessibilityAudit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    reopen(app, showingFirstRun: true)
    XCTAssertTrue(app.buttons["Continue"].appears(within: 20))
    answer("Don")
    XCTAssertTrue(app.buttons["Open Settings"].appears(within: 10))
    try check()
    app.buttons["Not now"].tap()
    XCTAssertTrue(app.buttons["Turn on the keyboard"].appears(within: 10))

    app.resetAuthorizationStatus(for: .microphone)
    reopen(app, showingFirstRun: true)
    XCTAssertTrue(app.buttons["Continue"].appears(within: 20))
    answer("Allow")
    XCTAssertTrue(app.buttons["Download"].appears(within: 20))
    app.buttons["Download"].tap()
    XCTAssertTrue(app.buttons["Try again"].appears(within: 20))
    try check()
    app.buttons["Not now"].tap()
    XCTAssertTrue(app.buttons["Turn on the keyboard"].appears(within: 10))

    // With the language there, the keyboard page is next.
    app.launchArguments = ["-simulatorFirstRun", "pending"]
    reopen(app, showingFirstRun: true)
    XCTAssertTrue(app.staticTexts["Turn on the keyboard."].appears(within: 20))
    try check()
    app.buttons["Not now"].tap()
    let back = app.buttons["Turn on the keyboard"]
    XCTAssertTrue(back.appears(within: 10))
    back.tap()
    XCTAssertTrue(app.staticTexts["Turn on the keyboard."].appears(within: 10))
  }

  func testTheHelpPageHasItsLinksAndCopiesTheVersion() throws {
    let app = XCUIApplication()
    reopen(app)
    app.openPage("Help and privacy")
    let trouble = app.buttons["The keyboard does not show up"]
    XCTAssertTrue(trouble.appears(within: 10))
    // What VoiceOver needs, as in `AccessibilityTests`, at the top of the page and at its end.
    func check() throws {
      Thread.sleep(forTimeInterval: 1)  // settle: no one element says that a page stopped moving
      try app.performAccessibilityAudit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
      ) { issue in
        // VoiceOver reads the address as it is written; the audit calls any address unreadable.
        issue.auditType == .sufficientElementDescription
          && issue.element?.label == "hello@enviouswispr.com"
      }
    }
    func scroll(to name: String) -> XCUIElement {
      let element = app.descendants(matching: .any).matching(
        NSPredicate(format: "label BEGINSWITH %@", name)
      ).firstMatch
      for _ in 0..<10 where !element.isHittable { app.swipeUp() }
      XCTAssertTrue(element.isHittable, name)
      return element
    }
    try check()
    trouble.tap()
    XCTAssertTrue(app.buttons["Open Settings"].appears(within: 10))
    try check()
    app.buttons["BackButton"].tap()
    for name in ["Privacy policy", "Email us", "hello@enviouswispr.com", "Source code"] {
      _ = scroll(to: name)
    }
    scroll(to: "Version ").tap()
    let copied = app.descendants(matching: .any).matching(
      NSPredicate(format: "label CONTAINS 'Copied' OR value CONTAINS 'Copied'"))
    XCTAssertTrue(copied.firstMatch.appears(within: 5))
    try check()
    app.buttons["Acknowledgements"].tap()
    XCTAssertTrue(app.navigationBars["Acknowledgements"].appears(within: 10))
  }

  /// A Spanish iPhone was heard as English: the app's own words are English, and that is the
  /// language `Locale.current` follows.
  func testASpanishIPhoneIsHeardInSpanish() {
    let app = XCUIApplication()
    addTeardownBlock { @MainActor in
      // The app notes the iPhone's language for the keyboard, so note the usual one again.
      app.launchArguments = []
      self.reopen(app)
    }
    app.launchArguments = ["-AppleLanguages", "(es-ES)", "-AppleLocale", "es_ES"]
    reopen(app)
    // The row is there before the app has noted the iPhone's language, so wait for what it says.
    let spanish = app.buttons.matching(identifier: "Speech language").matching(
      NSPredicate(format: "label CONTAINS 'Spanish (Spain)'"))
    XCTAssertTrue(spanish.firstMatch.appears(within: 20))
    app.startDictating()
    app.buttons["Finish"].tap()
    let words = app.staticTexts.matching(
      NSPredicate(format: "label BEGINSWITH 'Simulator recording in Spanish'"))
    XCTAssertTrue(words.firstMatch.appears(within: 20))
  }

  /// The limit is five minutes. Here the Simulator's clock for it is shortened, so the warning and
  /// the stop come within seconds. The sentences are the real ones.
  func testTheEndIsAnnouncedAndTheLimitIsSaidWithTheWords() {
    let app = XCUIApplication()
    app.launchArguments = ["-simulatorLongest", "25", "-simulatorWarning", "22"]
    reopen(app)
    app.startDictating(until: "Less than a minute left")
    let reached = app.staticTexts["5-minute limit reached."]
    XCTAssertTrue(reached.appears(within: 60))
    XCTAssertEqual(app.staticTexts["dictation status"].label, "Copied to the clipboard.")
    XCTAssertTrue(app.staticTexts["dictated words"].label.hasPrefix("Simulator recording, "))
  }

  func testCancellingInTheAppGoesBackWithoutWords() {
    let app = XCUIApplication()
    reopen(app)
    app.startDictating()
    app.buttons["Cancel"].tap()
    XCTAssertTrue(app.buttons["Finish"].waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.scrollViews.buttons["Dictate"].appears(within: 5))
    XCTAssertFalse(app.staticTexts["dictated words"].exists)
  }

  /// The Action button can start one while the app asks something. iOS shows its questions above
  /// everything else, so this one has to go, and nothing may be deleted.
  func testADictationFromOutsideClosesAnOpenQuestion() {
    let app = XCUIApplication()
    reopen(app)
    app.startDictating()
    app.buttons["Finish"].tap()
    XCTAssertTrue(app.buttons["Done"].appears(within: 20))
    app.launchArguments = ["-simulatorDictateAfter", "20"]
    reopen(app)
    app.openPage("History")
    app.buttons["Delete all"].tap()
    let question = app.sheets["Delete everything you dictated from this iPhone?"]
    XCTAssertTrue(question.appears(within: 5))
    XCTAssertTrue(app.buttons["Finish"].appears(within: 40))
    XCTAssertTrue(question.waitForNonExistence(timeout: 5))
    app.buttons["Cancel"].tap()
    XCTAssertTrue(app.buttons["Delete all"].appears(within: 5), "the dictations are still there")
  }

  func testADownloadThatFailsSaysWhyAndWorksWhenTriedAgain() {
    let app = XCUIApplication()
    addTeardownBlock { @MainActor in
      // Whatever happens here, the other tests speak English.
      app.launchArguments = []
      self.reopen(app)
      app.openLanguages()
      app.removeLanguage("German (Germany)")
    }
    app.launchArguments = ["-simulatorDownload", "offline"]
    reopen(app)
    app.openLanguages()
    app.pickLanguage("German (Germany)")
    let why = app.buttons.matching(
      NSPredicate(format: "label CONTAINS 'No internet connection'"))
    XCTAssertTrue(why.firstMatch.appears(within: 20))

    app.launchArguments = []
    reopen(app)
    app.openLanguages()
    app.pickLanguage("German (Germany)")
    XCTAssertTrue(app.navigationBars["Speech language"].appears(within: 20))
    // The row can be found a moment before it shows that it was picked.
    let german = app.languageRow("German (Germany)")
    // deadline-fallback: the signal is the row becoming selected
    XCTAssertTrue(german.wait(for: \.isSelected, toEqual: true, timeout: 20))
  }

  func testAWordIsInTheDictionaryOnceUntilItIsDeleted() {
    let app = XCUIApplication()
    reopen(app)
    app.openDictionary()
    // The done key on an empty box closes the keyboard and says nothing.
    app.type("\n", into: app.dictionaryField)
    XCTAssertTrue(app.keys.firstMatch.waitForNonExistence(timeout: 5))
    XCTAssertFalse(app.staticTexts["That could not be saved. Try again."].exists)
    app.addToDictionary("Zephyrly")
    app.dictionaryField.typeText("zephyrly\n")
    XCTAssertTrue(
      app.staticTexts["Zephyrly is already in your dictionary."].appears(within: 5))

    reopen(app)
    app.openDictionary()
    app.deleteFromDictionary("Zephyrly")
  }

  func testAIPolishIsOnOnceAKeyAndAModelAreThereAndStaysOn() {
    let app = XCUIApplication()
    reopen(app)
    app.openAIPolish()
    app.waitForPolishStatus("AI polish is off")
    app.turnOnAIPolish(key: "not-a-real-key", refusingFirst: true)

    reopen(app)
    app.openAIPolish()
    app.waitForPolishStatus("AI polish is on")
    // Below the fold on the smallest iPhone.
    let model = app.buttons["polish model"]
    if !model.exists { app.swipeUp() }
    XCTAssertTrue(model.label.contains("Claude Haiku 5.5"), model.label)
    app.swipeDown()

    app.turnOffAIPolish()
    XCTAssertFalse(app.buttons["Remove key"].exists)

    // Removing the key took the yes with it: the same company asks again.
    app.turnOnAIPolish(key: "not-a-real-key")
    app.turnOffAIPolish()
  }
}
