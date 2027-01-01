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
    reopen(app)
  }

  func testStrictnessPersistenceAndPasteImport() throws {
    app.openDictionary()

    // 1. Add a word and verify existing DictionarySteps edit flow remains intact.
    app.addToDictionary("Zephyrly")
    app.changeInDictionary("Zephyrly", heardAs: "zefirly")
    dismissSystemKeyboardIfPresent()
    capture("01-dictionary-list")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    // 2. Open word editor, set Match strictness to Strict, save, and verify across relaunch.
    let zephyrlyRow = app.buttons["Zephyrly, Instead of zefirly"]
    XCTAssertTrue(zephyrlyRow.appears(within: 10))
    scrollToElement(zephyrlyRow)
    zephyrlyRow.tap()

    let strictButton = app.buttons["Strict"]
    XCTAssertTrue(strictButton.appears(within: 10))
    scrollToElement(strictButton)
    strictButton.tap()
    capture("02-word-strictness-editor")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    app.buttons["Save"].tap()
    XCTAssertTrue(zephyrlyRow.appears(within: 10))

    reopen(app)
    app.openDictionary()
    XCTAssertTrue(zephyrlyRow.appears(within: 10))
    scrollToElement(zephyrlyRow)
    zephyrlyRow.tap()
    XCTAssertTrue(strictButton.appears(within: 10))
    scrollToElement(strictButton)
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
    app.type("Siobhan, Kubernetes, zephyrly", into: editor)
    if app.buttons["Done"].appears(within: 2) {
      app.buttons["Done"].tap()
    }
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))

    let previewLabel = app.staticTexts["2 to add, 1 already saved."]
    XCTAssertTrue(previewLabel.appears(within: 5))
    let importButton = app.buttons["Import"]
    scrollToElement(importButton)
    capture("03-paste-words-sheet")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    importButton.tap()
    let addedBanner = app.staticTexts["Added 2 words (1 already saved)."]
    XCTAssertTrue(addedBanner.appears(within: 5))
    capture("04-dictionary-after-import")

    let siobhanRow = app.buttons["Siobhan"]
    XCTAssertTrue(siobhanRow.appears(within: 10))
    scrollToElement(siobhanRow)
    let kubernetesRow = app.buttons["Kubernetes"]
    XCTAssertTrue(kubernetesRow.appears(within: 10))
    scrollToElement(kubernetesRow)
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
    let file = folder.appendingPathComponent("\(shotPrefix)\(name).png")
    let data = XCUIScreen.main.screenshot().pngRepresentation
    try? data.write(to: file)
  }
}
