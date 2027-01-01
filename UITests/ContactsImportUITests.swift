import XCTest

@MainActor final class ContactsImportUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_CONTACTS_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testContactsImportPreviewPersistenceAndDarkMode() throws {
    app.launchArguments = [
      "-simulatorFirstRun", "finished",
      "-simulatorContactNames",
      "Siobhan O\u{2019}Connor;Jean-Luc Vaish;Mark Page;Dr. Priyanka Jr.",
    ]
    reopen(app)
    app.openDictionary()

    // Seed one existing word so deduplication and count disclosures are verified in UI.
    app.addToDictionary("Siobhan")
    dismissSystemKeyboardIfPresent()

    let transferMenu = app.buttons["dictionary transfer menu"]
    XCTAssertTrue(transferMenu.appears(within: 10))
    transferMenu.tap()

    let importContactsButton = app.buttons["Import from contacts"]
    XCTAssertTrue(importContactsButton.appears(within: 5))
    importContactsButton.tap()

    let countLabel = app.staticTexts["contacts import count"]
    XCTAssertTrue(countLabel.appears(within: 10))
    XCTAssertEqual(countLabel.label, "4 new names")
    XCTAssertTrue(app.staticTexts["1 already saved."].appears(within: 5))
    XCTAssertTrue(app.staticTexts["Adds names to your dictionary."].appears(within: 5))

    for expectedWord in ["O\u{2019}Connor", "Jean-Luc", "Vaish", "Priyanka"] {
      XCTAssertTrue(app.staticTexts[expectedWord].appears(within: 5))
    }
    XCTAssertFalse(app.staticTexts["Mark"].exists)
    XCTAssertFalse(app.staticTexts["Page"].exists)
    XCTAssertFalse(app.staticTexts["Jr."].exists)

    let confirmButton = app.buttons["contacts import confirm"]
    scrollToElement(confirmButton)
    XCTAssertTrue(confirmButton.appears(within: 5))
    XCTAssertEqual(confirmButton.label, "Add 4 names")
    capture("\(shotPrefix)01-contacts-preview-light")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    confirmButton.tap()

    let banner = app.staticTexts["Added 4 words (1 already saved)."]
    XCTAssertTrue(banner.appears(within: 10))
    capture("\(shotPrefix)02-dictionary-after-contacts-import")

    for importedWord in ["Jean-Luc", "O\u{2019}Connor", "Priyanka", "Vaish"] {
      let row = app.buttons[importedWord]
      scrollToElement(row)
      XCTAssertTrue(row.appears(within: 10))
    }

    // Confirm imported names persist across app relaunch.
    reopen(app)
    app.openDictionary()
    for importedWord in ["Jean-Luc", "O\u{2019}Connor", "Priyanka", "Vaish"] {
      let row = app.buttons[importedWord]
      scrollToElement(row)
      XCTAssertTrue(row.appears(within: 10))
    }

    // Verify Dark appearance rendering on the preview sheet, then restore System.
    app.openTab("Settings")
    let picker = app.segmentedControls["Appearance"]
    XCTAssertTrue(picker.appears(within: 10))
    scrollToElement(picker)
    picker.buttons["Dark"].tap()
    eventually("Dark segment selected") { picker.buttons["Dark"].isSelected }

    app.launchArguments = [
      "-simulatorFirstRun", "finished",
      "-simulatorContactNames",
      "Ananya Kulkarni;Siobhan O\u{2019}Connor",
    ]
    reopen(app)
    app.openDictionary()
    XCTAssertTrue(transferMenu.appears(within: 10))
    transferMenu.tap()
    XCTAssertTrue(importContactsButton.appears(within: 5))
    importContactsButton.tap()

    XCTAssertTrue(countLabel.appears(within: 10))
    XCTAssertEqual(countLabel.label, "2 new names")
    XCTAssertTrue(app.staticTexts["2 already saved."].appears(within: 5))
    capture("\(shotPrefix)03-contacts-preview-dark")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    let cancelButton = app.buttons["Cancel"]
    scrollToElement(cancelButton)
    cancelButton.tap()
    XCTAssertTrue(app.dictionaryField.appears(within: 10))

    app.openTab("Settings")
    XCTAssertTrue(picker.appears(within: 10))
    scrollToElement(picker)
    picker.buttons["System"].tap()
    eventually("System segment selected") { picker.buttons["System"].isSelected }
  }

  func testAccessibility5ContactsImportLayout() throws {
    app.launchArguments = [
      "-simulatorFirstRun", "finished",
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
      "-simulatorContactNames", "Aarav Chaturvedi;Mireille Dubois;Mark Page",
    ]
    reopen(app)
    app.openDictionary()

    let transferMenu = app.buttons["dictionary transfer menu"]
    XCTAssertTrue(transferMenu.appears(within: 10))
    transferMenu.tap()

    let importContactsButton = app.buttons["Import from contacts"]
    XCTAssertTrue(importContactsButton.appears(within: 5))
    importContactsButton.tap()

    let countLabel = app.staticTexts["contacts import count"]
    XCTAssertTrue(countLabel.appears(within: 10))
    XCTAssertEqual(countLabel.label, "4 new names")
    capture("\(shotPrefix)ax5-01-contacts-preview")

    let confirmButton = app.buttons["contacts import confirm"]
    scrollToElement(confirmButton)
    XCTAssertTrue(confirmButton.appears(within: 5))

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    confirmButton.tap()
    XCTAssertTrue(confirmButton.waitForNonExistence(timeout: 10))
    let banner = app.staticTexts["Added 4 words."]
    if !banner.appears(within: 5) {
      scrollToElement(banner)
    }
    XCTAssertTrue(banner.appears(within: 5))

    for importedWord in ["Aarav", "Chaturvedi", "Dubois", "Mireille"] {
      let row = app.buttons[importedWord]
      scrollToElement(row)
      XCTAssertTrue(row.appears(within: 10))
    }
  }

  private func scrollToElement(_ element: XCUIElement, maxSwipes: Int = 8) {
    for _ in 0..<maxSwipes {
      if element.exists && element.isHittable { return }
      app.swipeUp()
    }
    XCTAssertTrue(
      element.exists && element.isHittable, "Element not reachable after scrolling: \(element)")
  }

  private func dismissSystemKeyboardIfPresent() {
    if app.keyboards.firstMatch.exists {
      app.typeText("\n")
    }
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
  }

  private func capture(_ name: String) {
    guard let shotsDirectory else { return }
    let folder = URL(fileURLWithPath: shotsDirectory, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
  }

  private func eventually(
    _ what: String, _ condition: @escaping @MainActor () -> Bool
  ) {
    if condition() { return }
    let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { condition() } }
    let holds = XCTNSPredicateExpectation(predicate: predicate, object: nil)
    // deadline-fallback: the signal is the condition itself, polled by XCTest
    let result = XCTWaiter.wait(for: [holds], timeout: 15)
    XCTAssertTrue(
      result == .completed || condition(), "Never happened: \(what)\n\(app.debugDescription)")
  }
}
