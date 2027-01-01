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
    if app.keyboards.firstMatch.exists {
      app.typeText("\n")
    }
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
    app.openDictionary()

    // 1. Cross-word alias collision: "dev ops" belongs to OtherBrand, so DevOps must not suggest it.
    app.type("DevOps\n\n", into: app.dictionaryField)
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
    let predicate = NSPredicate(
      format: "label CONTAINS 'EnviousWispr' AND label CONTAINS 'envious wispr'"
    )
    let updatedRow = app.buttons.matching(predicate).firstMatch
    scrollToElement(updatedRow)
    XCTAssertTrue(updatedRow.appears(within: 10))
    capture("\(shotPrefix)ax5-02-dictionary-saved")
  }

  private func scrollToElement(_ element: XCUIElement, maxSwipes: Int = 6) {
    for _ in 0..<maxSwipes {
      if element.exists && element.isHittable { return }
      app.swipeUp()
    }
    XCTAssertTrue(
      element.exists && element.isHittable, "Element not reachable after scrolling: \(element)"
    )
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
