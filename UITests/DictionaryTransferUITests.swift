import XCTest

@MainActor final class DictionaryTransferUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_DICTIONARY_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testStrictnessPersistenceAndPasteImport() throws {
    reopen(app)
    try runStrictnessAndPasteFlow(
      word: "Zephyrly",
      heardAs: "zefirly",
      pasteBatch: "Siobhan, Kubernetes, zephyrly",
      firstImported: "Kubernetes",
      secondImported: "Siobhan",
      prefix: shotPrefix
    )
  }

  func testAccessibility5StrictnessAndPasteImport() throws {
    app.launchArguments += [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    reopen(app)
    try runStrictnessAndPasteFlow(
      word: "Aardvark",
      heardAs: "ardvark",
      pasteBatch: "Bumblebee, Catamaran, aardvark",
      firstImported: "Bumblebee",
      secondImported: "Catamaran",
      prefix: "ax5-"
    )
  }

  private func runStrictnessAndPasteFlow(
    word: String,
    heardAs: String,
    pasteBatch: String,
    firstImported: String,
    secondImported: String,
    prefix: String
  ) throws {
    app.openDictionary()

    // 1. Add a word and verify existing DictionarySteps edit flow remains intact.
    app.addToDictionary(word)
    app.changeInDictionary(word, heardAs: heardAs)
    dismissSystemKeyboardIfPresent()
    capture("\(prefix)01-dictionary-list")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    // 2. Open word editor, set Match strictness to Strict, save, and verify across relaunch.
    let wordRow = app.buttons["\(word), Instead of \(heardAs)"]
    scrollToElement(wordRow)
    XCTAssertTrue(wordRow.appears(within: 10))
    wordRow.tap()

    XCTAssertTrue(app.navigationBars[word].appears(within: 10))
    let strictButton = app.buttons["Strict"]
    scrollToElement(strictButton)
    XCTAssertTrue(strictButton.appears(within: 10))
    strictButton.tap()
    capture("\(prefix)02-word-strictness-editor")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    app.buttons["Save"].tap()
    XCTAssertTrue(app.dictionaryField.appears(within: 10))

    reopen(app)
    app.openDictionary()
    scrollToElement(wordRow)
    XCTAssertTrue(wordRow.appears(within: 10))
    wordRow.tap()
    XCTAssertTrue(app.navigationBars[word].appears(within: 10))
    scrollToElement(strictButton)
    XCTAssertTrue(strictButton.appears(within: 10))
    XCTAssertTrue(strictButton.isSelected)
    app.navigationBars.buttons.element(boundBy: 0).tap()

    // 3. Open Import or export menu and verify all four actions exist.
    let transferMenu = app.buttons["dictionary transfer menu"]
    XCTAssertTrue(transferMenu.appears(within: 10))
    transferMenu.tap()

    XCTAssertTrue(app.buttons["Import file"].appears(within: 5))
    XCTAssertTrue(app.buttons["Paste words"].appears(within: 5))
    XCTAssertTrue(app.buttons["Export dictionary"].appears(within: 5))
    XCTAssertTrue(app.buttons["Export plain text"].appears(within: 5))

    // 4. Open Paste words sheet, verify live preview deduplication, and import.
    app.buttons["Paste words"].tap()
    let editor = app.textViews["paste words editor"]
    XCTAssertTrue(editor.appears(within: 10))
    XCTAssertTrue(app.buttons["Paste"].appears(within: 5))
    app.type(pasteBatch, into: editor)
    if app.buttons["Done"].appears(within: 2) {
      app.buttons["Done"].tap()
    }
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))

    let previewLabel = app.staticTexts["2 to add, 1 already saved."]
    scrollToElement(previewLabel)
    XCTAssertTrue(previewLabel.appears(within: 5))
    let importButton = app.buttons["Import"]
    scrollToElement(importButton)
    XCTAssertTrue(importButton.appears(within: 5))
    capture("\(prefix)03-paste-words-sheet")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    importButton.tap()
    let addedBanner = app.staticTexts["Added 2 words (1 already saved)."]
    XCTAssertTrue(addedBanner.appears(within: 5))
    capture("\(prefix)04-dictionary-after-import")

    let firstRow = app.buttons[firstImported]
    scrollToElement(firstRow)
    XCTAssertTrue(firstRow.appears(within: 10))
    let secondRow = app.buttons[secondImported]
    scrollToElement(secondRow)
    XCTAssertTrue(secondRow.appears(within: 10))
  }

  private func scrollToElement(_ element: XCUIElement, maxSwipes: Int = 5) {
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
    guard let dir = shotsDirectory else { return }
    let folder = URL(fileURLWithPath: dir, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(name).png")
    let data = XCUIScreen.main.screenshot().pngRepresentation
    try? data.write(to: file)
  }
}
