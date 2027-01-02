import XCTest

@MainActor final class QuickAddSheetUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_QUICK_ADD_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testQuickAddSheetCommaParsingChipMergePersistenceAndLightDark() throws {
    reopen(app)
    app.openDictionary()
    resetDictionaryIfNeeded()

    capture("\(shotPrefix)01-dictionary-light")

    // 1. Open Quick-Add sheet from the toolbar menu.
    openQuickAddSheet()

    let wordField = app.textFields["quick add word field"]
    let heardAsField = app.descendants(matching: .any)["quick add heard as field"].firstMatch
    let saveButton = app.buttons["quick add save"]
    XCTAssertTrue(wordField.appears(within: 5))
    XCTAssertTrue(heardAsField.appears(within: 5))
    XCTAssertTrue(saveButton.appears(within: 5))
    XCTAssertFalse(saveButton.isEnabled)

    // 2. Enter word + comma-separated aliases and tap an offline suggestion chip.
    app.type("PostHog", into: wordField)
    dismissKeyboardToolbar()

    let chip = app.buttons["alias suggestion post hog"]
    scrollToElement(chip)
    XCTAssertTrue(chip.appears(within: 5))
    capture("\(shotPrefix)02-quick-add-sheet-light")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    app.type("posthawg, post hogger", into: heardAsField)
    dismissKeyboardToolbar()

    scrollToElement(chip)
    XCTAssertTrue(chip.appears(within: 5))
    chip.tap()
    XCTAssertTrue(chip.waitForNonExistence(timeout: 5))
    XCTAssertEqual(heardAsField.value as? String, "posthawg, post hogger, post hog")

    scrollToElement(saveButton, allowNavBar: true)
    saveButton.tap()

    let addedNotice = app.staticTexts["Added PostHog."]
    XCTAssertTrue(addedNotice.appears(within: 10), app.debugDescription)
    let savedRow = app.buttons["PostHog, Instead of posthawg, post hogger, or post hog"]
    scrollToElement(savedRow)
    XCTAssertTrue(savedRow.appears(within: 10), app.debugDescription)

    // 3. Reopen Quick-Add sheet and merge an additional alias into the existing word.
    openQuickAddSheet()
    XCTAssertTrue(wordField.appears(within: 5))
    app.type("PostHog", into: wordField)
    app.type("poshawg", into: heardAsField)
    dismissKeyboardToolbar()
    XCTAssertFalse(app.buttons["alias suggestion post hog"].exists)
    saveButton.tap()

    let updatedNotice = app.staticTexts["Updated PostHog."]
    XCTAssertTrue(updatedNotice.appears(within: 10), app.debugDescription)
    let mergedRow = app.buttons["PostHog, Instead of posthawg, post hogger, post hog, or poshawg"]
    scrollToElement(mergedRow)
    XCTAssertTrue(mergedRow.appears(within: 10), app.debugDescription)

    // 4. Switch to Dark mode, relaunch app, verify persistence, and audit Dark sheet/list.
    app.openTab("Settings")
    let picker = app.segmentedControls["Appearance"]
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    picker.buttons["Dark"].tap()
    eventually("Dark segment selected") { picker.buttons["Dark"].isSelected }

    reopen(app)
    app.openDictionary()
    scrollToElement(mergedRow)
    XCTAssertTrue(mergedRow.appears(within: 10), app.debugDescription)
    capture("\(shotPrefix)03-dictionary-dark")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    openQuickAddSheet()
    XCTAssertTrue(wordField.appears(within: 5))
    app.type("EnviousWispr", into: wordField)
    dismissKeyboardToolbar()
    let darkChip = app.buttons["alias suggestion envious wispr"]
    scrollToElement(darkChip)
    XCTAssertTrue(darkChip.appears(within: 5))
    capture("\(shotPrefix)04-quick-add-sheet-dark")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    app.buttons["Close"].tap()
    XCTAssertTrue(app.dictionaryField.appears(within: 10))

    // Clean up appearance and test-added words so repeated runs stay isolated.
    app.openTab("Settings")
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    picker.buttons["System"].tap()
    eventually("System segment selected") { picker.buttons["System"].isSelected }

    app.openDictionary()
    resetDictionaryIfNeeded()
  }

  func testQuickAddSheetAccessibility5() throws {
    app.launchArguments += [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    reopen(app)
    app.openTab("Dictionary")
    XCTAssertTrue(app.navigationBars["Dictionary"].appears(within: 10))
    resetDictionaryIfNeeded()

    capture("\(shotPrefix)ax5-01-dictionary")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    openQuickAddSheet()
    let wordField = app.textFields["quick add word field"]
    XCTAssertTrue(wordField.appears(within: 5))
    app.type("EnviousWispr", into: wordField)
    dismissKeyboardToolbar()

    let chip = app.buttons["alias suggestion envious wispr"]
    scrollToElement(chip)
    XCTAssertTrue(chip.appears(within: 5))
    capture("\(shotPrefix)ax5-02-quick-add-sheet")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    chip.tap()
    XCTAssertTrue(chip.waitForNonExistence(timeout: 5))

    let saveButton = app.buttons["quick add save"]
    XCTAssertTrue(saveButton.appears(within: 5))
    saveButton.tap()

    let savedRow = app.buttons["EnviousWispr, Instead of envious wispr"]
    scrollToElement(savedRow)
    XCTAssertTrue(savedRow.appears(within: 10), app.debugDescription)

    resetDictionaryIfNeeded()
  }

  private func resetDictionaryIfNeeded() {
    guard app.buttons["Select"].appears(within: 2) else { return }
    app.buttons["Select"].tap()
    let selectAll = app.buttons["Select all"]
    XCTAssertTrue(selectAll.appears(within: 5))
    selectAll.tap()
    let deleteAll = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Delete ("))
      .firstMatch
    XCTAssertTrue(deleteAll.appears(within: 5))
    deleteAll.tap()
    let alert = app.alerts.firstMatch
    XCTAssertTrue(alert.appears(within: 5))
    alert.buttons["Delete"].tap()
    XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.buttons["Select"].waitForNonExistence(timeout: 5))
  }

  private func openQuickAddSheet() {
    let transferMenu = app.buttons["dictionary transfer menu"]
    XCTAssertTrue(transferMenu.appears(within: 10))
    transferMenu.tap()
    let menuButton = app.buttons["Add with heard as..."]
    XCTAssertTrue(menuButton.appears(within: 5))
    menuButton.tap()
    XCTAssertTrue(app.navigationBars["Add word"].appears(within: 10))
  }

  private func dismissKeyboardToolbar() {
    if app.keyboards.firstMatch.exists {
      let done = app.buttons["Done"]
      if done.appears(within: 2) && done.isHittable {
        done.tap()
      } else {
        app.typeText("\n")
        if app.keyboards.firstMatch.exists, done.appears(within: 2) && done.isHittable {
          done.tap()
        }
      }
    }
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
  }

  private func scrollToElement(
    _ element: XCUIElement,
    allowNavBar: Bool = false,
    maxSwipes: Int = 8
  ) {
    if allowNavBar && element.exists && element.isHittable { return }
    if element.exists && element.isHittable { return }
    for _ in 0..<maxSwipes {
      gentleSwipeUp()
      if element.exists && element.isHittable { return }
    }
    for _ in 0..<maxSwipes {
      gentleSwipeDown()
      if element.exists && element.isHittable { return }
    }
    XCTAssertTrue(
      element.exists && element.isHittable,
      "Element not reachable after scrolling: \(element)\n\(app.debugDescription)"
    )
  }

  private func gentleSwipeUp() {
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
    start.press(forDuration: 0.02, thenDragTo: end)
  }

  private func gentleSwipeDown() {
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
    start.press(forDuration: 0.02, thenDragTo: end)
  }

  private func capture(_ name: String) {
    guard let dir = shotsDirectory else { return }
    let folder = URL(fileURLWithPath: dir, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(name).png")
    let data = XCUIScreen.main.screenshot().pngRepresentation
    try? data.write(to: file)
  }

  private func eventually(
    _ what: String, _ condition: @escaping @MainActor () -> Bool
  ) {
    if condition() { return }
    let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { condition() } }
    let holds = XCTNSPredicateExpectation(predicate: predicate, object: nil)
    // deadline-fallback: the signal is the condition itself, polled by XCTest.
    let result = XCTWaiter.wait(for: [holds], timeout: 15)
    XCTAssertTrue(
      result == .completed || condition(), "Never happened: \(what)\n\(app.debugDescription)")
  }
}
