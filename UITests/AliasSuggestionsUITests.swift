import XCTest

@MainActor final class AliasSuggestionsUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_ALIAS_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testTapSuggestionChipSavesCommaAlias() throws {
    reopen(app)
    app.openDictionary()

    app.addToDictionary("PostHog")
    dismissSystemKeyboardIfPresent()

    let postHogRow = app.buttons["PostHog"]
    scrollToElement(postHogRow)
    postHogRow.tap()

    XCTAssertTrue(app.navigationBars["PostHog"].appears(within: 10))
    let chip = app.buttons["alias suggestion post hog"]
    scrollToElement(chip)
    XCTAssertTrue(chip.appears(within: 5))
    capture("\(shotPrefix)01-word-suggestions")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    chip.tap()
    XCTAssertTrue(chip.waitForNonExistence(timeout: 5))

    let heardAsField = app.descendants(matching: .any)["heard as"].firstMatch
    XCTAssertTrue(heardAsField.appears(within: 5))
    XCTAssertEqual(heardAsField.value as? String, "post hog")

    app.buttons["Save"].tap()
    dismissSystemKeyboardIfPresent()
    let savedRow = app.buttons["PostHog, Instead of post hog"]
    scrollToElement(savedRow)
    XCTAssertTrue(savedRow.appears(within: 5))
    capture("\(shotPrefix)02-dictionary-saved")
  }

  func testNewlineAliasFormattingCrossWordExclusionAndAccessibility5() throws {
    app.launchArguments += [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
      "-simulatorCustomWords", "EnviousWispr=envy, envy us;OtherBrand=dev ops",
    ]
    reopen(app)
    app.openTab("Dictionary")
    XCTAssertTrue(app.navigationBars["Dictionary"].appears(within: 10))
    scrollToElement(app.dictionaryField)

    // 1. Cross-word alias collision: "dev ops" belongs to OtherBrand, so DevOps must not suggest it.
    app.type("DevOps\n\n", into: app.dictionaryField)
    dismissSystemKeyboardIfPresent()
    let devOpsRow = app.buttons["DevOps"]
    scrollToElement(devOpsRow)
    XCTAssertTrue(devOpsRow.appears(within: 10))
    devOpsRow.tap()
    XCTAssertTrue(app.navigationBars["DevOps"].appears(within: 10))
    XCTAssertFalse(app.buttons["alias suggestion dev ops"].exists)
    app.navigationBars.buttons.element(boundBy: 0).tap()

    // 2. Seeded comma-containing alias triggers newline-separated append at AX5.
    let wordRow = app.buttons["EnviousWispr, Instead of envy, envy us"]
    scrollToElement(wordRow)
    XCTAssertTrue(wordRow.appears(within: 10))
    wordRow.tap()

    XCTAssertTrue(app.navigationBars["EnviousWispr"].appears(within: 10))
    let chip = app.buttons["alias suggestion envious wispr"]
    scrollToElement(chip)
    XCTAssertTrue(chip.appears(within: 5))
    capture("\(shotPrefix)ax5-01-word-suggestions")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    chip.tap()
    XCTAssertTrue(chip.waitForNonExistence(timeout: 5))

    let updatedField = app.descendants(matching: .any)["heard as"].firstMatch
    XCTAssertTrue(updatedField.appears(within: 5))
    let fieldValue = updatedField.value as? String ?? ""
    XCTAssertEqual(fieldValue, "envy, envy us\nenvious wispr")

    app.buttons["Save"].tap()
    dismissSystemKeyboardIfPresent()
    let predicate = NSPredicate(
      format: "label CONTAINS 'EnviousWispr' AND label CONTAINS 'envious wispr'"
    )
    let updatedRow = app.buttons.matching(predicate).firstMatch
    scrollToElement(updatedRow)
    XCTAssertTrue(updatedRow.appears(within: 10))
    capture("\(shotPrefix)ax5-02-dictionary-saved")
  }

  private func dismissSystemKeyboardIfPresent() {
    if app.keyboards.firstMatch.exists {
      app.typeText("\n")
    }
    _ = app.keyboards.firstMatch.waitForNonExistence(timeout: 5)
  }

  private func scrollToElement(_ element: XCUIElement, maxSwipes: Int = 10) {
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
      element.exists && element.isHittable, "Element not reachable after scrolling: \(element)"
    )
  }

  private func gentleSwipeUp() {
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
    start.press(forDuration: 0.02, thenDragTo: end)
  }

  private func gentleSwipeDown() {
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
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
}
