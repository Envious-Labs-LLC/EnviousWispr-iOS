import XCTest

@MainActor final class DictionaryBulkEditUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_BULK_EDIT_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testSearchAndBulkDeleteFlow() throws {
    reopen(app)
    try runBulkEditFlow(
      words: ("Kestrel", "kestrell", "Marmot", "Osprey"),
      searchQuery: "kestrell",
      scopedQuery: "Marmot",
      prefix: shotPrefix
    )
  }

  func testAccessibility5SearchAndBulkDelete() throws {
    app.launchArguments += [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    reopen(app)
    try runBulkEditFlow(
      words: ("Quokka", "kwokka", "Tamarin", "Wombat"),
      searchQuery: "kwokka",
      scopedQuery: "Tamarin",
      prefix: "\(shotPrefix)ax5-"
    )
  }

  private func runBulkEditFlow(
    words: (first: String, firstAlias: String, second: String, third: String),
    searchQuery: String,
    scopedQuery: String,
    prefix: String
  ) throws {
    app.openDictionary()

    // Ensure clean empty state first if prior tests left words behind.
    if app.buttons["Select"].appears(within: 2) {
      app.buttons["Select"].tap()
      let selectAll = app.buttons["Select all"]
      XCTAssertTrue(selectAll.appears(within: 5))
      selectAll.tap()
      let deleteAll = deleteButton()
      XCTAssertTrue(deleteAll.appears(within: 5))
      deleteAll.tap()
      let alert = app.alerts.firstMatch
      XCTAssertTrue(alert.appears(within: 5))
      alert.buttons["Delete"].tap()
      XCTAssertTrue(app.staticTexts["No words yet"].appears(within: 5))
    }

    // Search and Select stay hidden while dictionary is empty.
    XCTAssertFalse(app.buttons["Select"].exists)
    XCTAssertFalse(app.searchFields["Search words"].exists)

    // Add three words and give the first an alias to verify alias search.
    addWord(words.first)
    addWord(words.second)
    addWord(words.third)
    changeWord(words.first, heardAs: words.firstAlias)
    dismissSystemKeyboardIfPresent()

    let searchField = app.searchFields["Search words"]
    XCTAssertTrue(searchField.appears(within: 5))
    XCTAssertTrue(app.buttons["Select"].appears(within: 5))

    let firstButton = app.buttons["\(words.first), Instead of \(words.firstAlias)"]
    let secondButton = app.buttons[words.second]
    let thirdButton = app.buttons[words.third]

    // 1. Search by alias (case-insensitive) and verify non-matching rows are filtered out.
    searchField.tap()
    searchField.typeText(searchQuery.uppercased())
    XCTAssertTrue(firstButton.appears(within: 5))
    XCTAssertFalse(secondButton.exists)
    XCTAssertFalse(thirdButton.exists)
    dismissSearchKeyboardIfPresent()
    capture("\(prefix)01-dictionary-search")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    clearSearch(searchField)
    scrollToElement(secondButton)
    XCTAssertTrue(secondButton.appears(within: 5))
    scrollToElement(thirdButton)
    XCTAssertTrue(thirdButton.appears(within: 5))

    // 2. Scoped Select all while filtered selects only visible rows.
    app.buttons["Select"].tap()
    XCTAssertTrue(app.buttons["Done"].appears(within: 5))
    XCTAssertTrue(app.buttons["Select all"].appears(within: 5))
    XCTAssertFalse(deleteButton().isEnabled)

    searchField.tap()
    searchField.typeText(scopedQuery)
    dismissSearchKeyboardIfPresent()
    XCTAssertTrue(secondButton.appears(within: 5))
    XCTAssertFalse(firstButton.exists)

    app.buttons["Select all"].tap()
    XCTAssertTrue(app.buttons["Deselect all"].appears(within: 5))
    XCTAssertTrue(app.buttons["Delete (1)"].appears(within: 5))
    XCTAssertTrue(app.buttons["Delete (1)"].isEnabled)

    app.buttons["Deselect all"].tap()
    XCTAssertTrue(app.buttons["Select all"].appears(within: 5))
    XCTAssertFalse(app.buttons["Delete (0)"].isEnabled)

    clearSearch(searchField)
    XCTAssertTrue(app.buttons["Done"].appears(within: 5))
    app.buttons["Done"].tap()
    XCTAssertTrue(app.buttons["Select"].appears(within: 5))
    scrollToElement(firstButton)
    XCTAssertTrue(firstButton.appears(within: 5))
    scrollToElement(thirdButton)
    XCTAssertTrue(thirdButton.appears(within: 5))

    // 3. Enter selection mode, select two words, cancel alert, then confirm bulk delete.
    app.buttons["Select"].tap()
    XCTAssertTrue(app.buttons["Done"].appears(within: 5))

    scrollToElement(firstButton)
    firstButton.tap()
    scrollToElement(thirdButton)
    thirdButton.tap()

    let deleteTwo = app.buttons["Delete (2)"]
    XCTAssertTrue(deleteTwo.appears(within: 5))
    XCTAssertTrue(deleteTwo.isEnabled)
    capture("\(prefix)02-dictionary-selection-mode")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    deleteTwo.tap()
    let alert = app.alerts["Delete 2 words?"]
    XCTAssertTrue(alert.appears(within: 5))
    capture("\(prefix)03-dictionary-delete-alert")

    alert.buttons["Cancel"].tap()
    XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.buttons["Delete (2)"].exists)

    app.buttons["Delete (2)"].tap()
    XCTAssertTrue(alert.appears(within: 5))
    alert.buttons["Delete"].tap()
    XCTAssertTrue(alert.waitForNonExistence(timeout: 5))

    // Verify bulk delete exited selection mode, deleted two words, and persisted across reopen.
    XCTAssertTrue(app.buttons["Select"].appears(within: 5))
    XCTAssertFalse(app.buttons["Done"].exists)
    XCTAssertFalse(firstButton.exists)
    XCTAssertFalse(thirdButton.exists)
    XCTAssertTrue(secondButton.appears(within: 5))

    reopen(app)
    app.openTab("Dictionary")
    XCTAssertTrue(app.buttons["Select"].appears(within: 10))
    scrollToElement(secondButton)
    XCTAssertTrue(secondButton.appears(within: 5))
    XCTAssertFalse(firstButton.exists)
    XCTAssertFalse(thirdButton.exists)
  }

  private func addWord(_ word: String) {
    let field = app.dictionaryField
    scrollToElement(field)
    app.type(word + "\n", into: field)
    dismissSystemKeyboardIfPresent()
    let row = app.buttons[word]
    scrollToElement(row)
    XCTAssertTrue(row.appears(within: 5))
  }

  private func changeWord(_ word: String, heardAs: String) {
    let row = app.buttons[word]
    scrollToElement(row)
    row.tap()
    let field = app.descendants(matching: .any)["heard as"].firstMatch
    XCTAssertTrue(field.appears(within: 5))
    app.type(heardAs, into: field)
    app.buttons["Save"].tap()
    let updated = app.buttons["\(word), Instead of \(heardAs)"]
    scrollToElement(updated)
    XCTAssertTrue(updated.appears(within: 5))
  }

  private func deleteButton() -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Delete (")).firstMatch
  }

  private func clearSearch(_ searchField: XCUIElement) {
    let close = app.buttons["Close"]
    let cancel = app.buttons["Cancel"]
    if close.exists && close.isHittable {
      close.tap()
    } else if cancel.exists && cancel.isHittable {
      cancel.tap()
    } else {
      let clearButton = searchField.buttons["Clear text"]
      if clearButton.appears(within: 2) {
        clearButton.tap()
      }
      if close.appears(within: 2) && close.isHittable {
        close.tap()
      } else if cancel.appears(within: 2) && cancel.isHittable {
        cancel.tap()
      }
    }
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
  }

  private func dismissSearchKeyboardIfPresent() {
    if app.keyboards.firstMatch.exists {
      if app.buttons["Search"].exists {
        app.buttons["Search"].tap()
      } else {
        app.typeText("\n")
      }
    }
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
  }

  private func dismissSystemKeyboardIfPresent() {
    if app.keyboards.firstMatch.exists {
      app.typeText("\n")
    }
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
  }

  private func scrollToElement(_ element: XCUIElement, maxSwipes: Int = 6) {
    if element.exists && element.isHittable { return }
    for _ in 0..<maxSwipes {
      if element.exists && element.isHittable { return }
      dragList(fromY: 0.75, toY: 0.25)
    }
    for _ in 0..<(maxSwipes * 2) {
      if element.exists && element.isHittable { return }
      dragList(fromY: 0.25, toY: 0.75)
    }
    XCTAssertTrue(
      element.exists && element.isHittable, "Element not reachable after scrolling: \(element)")
  }

  private func dragList(fromY: CGFloat, toY: CGFloat) {
    let container: XCUIElement =
      app.collectionViews.firstMatch.exists
      ? app.collectionViews.firstMatch
      : (app.tables.firstMatch.exists ? app.tables.firstMatch : app)
    let start = container.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: fromY))
    let end = container.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: toY))
    start.press(forDuration: 0.01, thenDragTo: end)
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
