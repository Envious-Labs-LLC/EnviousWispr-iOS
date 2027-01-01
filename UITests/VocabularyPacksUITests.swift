import XCTest

@MainActor final class VocabularyPacksUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_VOCAB_PACKS_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testToggleBrowseAndPersistenceAcrossRelaunch() throws {
    reopen(app)
    try runFlow(prefix: shotPrefix)
  }

  func testAccessibility5Layout() throws {
    app.launchArguments += [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    reopen(app)
    try runFlow(prefix: "\(shotPrefix)ax5-")
  }

  private func runFlow(prefix: String) throws {
    app.openDictionary()

    let packsRow = app.buttons["Vocabulary packs"]
    scrollToElement(packsRow)
    XCTAssertTrue(packsRow.appears(within: 10))
    packsRow.tap()

    XCTAssertTrue(app.navigationBars["Vocabulary packs"].appears(within: 10))
    let techToggle = app.switches["Tech"]
    XCTAssertTrue(techToggle.appears(within: 10))

    // Start from known OFF state if a prior run left it on.
    if (techToggle.value as? String) == "1" {
      toggleSwitch(techToggle, to: "0")
    }
    XCTAssertEqual(techToggle.value as? String, "0")
    capture("\(prefix)01-vocabulary-packs-off")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    ) { issue in
      print("AUDIT ISSUE: \(issue.compactDescription) element=\(String(describing: issue.element))")
      return false
    }

    // Enable Tech pack and verify browse sheet lists real words from the pack.
    toggleSwitch(techToggle, to: "1")
    XCTAssertEqual(techToggle.value as? String, "1")
    capture("\(prefix)02-vocabulary-packs-tech-on")

    let browseTech = app.buttons["browse tech pack"]
    scrollToElement(browseTech)
    XCTAssertTrue(browseTech.appears(within: 5))
    browseTech.tap()

    XCTAssertTrue(app.navigationBars["Tech"].appears(within: 10))
    let firstSample = app.staticTexts["AngularJS"]
    scrollToElement(firstSample)
    XCTAssertTrue(firstSample.appears(within: 5))
    capture("\(prefix)03-vocabulary-pack-browse")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    ) { issue in
      print("AUDIT ISSUE: \(issue.compactDescription) element=\(String(describing: issue.element))")
      return false
    }

    let searchField = app.searchFields["Search pack words"]
    XCTAssertTrue(searchField.appears(within: 5))
    searchField.tap()
    searchField.typeText("Dockerfile")
    XCTAssertTrue(app.staticTexts["Dockerfile"].appears(within: 5))
    app.navigationBars["Tech"].buttons["Close"].tap()
    XCTAssertTrue(app.navigationBars["Vocabulary packs"].appears(within: 10))

    // Confirm toggle stays on across app relaunch and Dictionary row reflects count.
    reopen(app)
    app.openDictionary()
    scrollToElement(packsRow)
    XCTAssertTrue(packsRow.appears(within: 10))
    XCTAssertTrue(packsRow.label.contains("1 pack on"), "Got label: \(packsRow.label)")
    packsRow.tap()

    XCTAssertTrue(app.navigationBars["Vocabulary packs"].appears(within: 10))
    XCTAssertTrue(techToggle.appears(within: 10))
    XCTAssertEqual(techToggle.value as? String, "1")

    // Restore default OFF state so subsequent tests start clean.
    toggleSwitch(techToggle, to: "0")
    XCTAssertEqual(techToggle.value as? String, "0")

    if prefix == shotPrefix {
      // Verify Dark mode rendering on VocabularyPacksView and restore System.
      app.openTab("Settings")
      let picker = app.segmentedControls["Appearance"]
      XCTAssertTrue(picker.appears(within: 10))
      scrollToElement(picker)
      picker.buttons["Dark"].tap()
      eventually("Dark segment selected") { picker.buttons["Dark"].isSelected }

      app.openDictionary()
      scrollToElement(packsRow)
      XCTAssertTrue(packsRow.appears(within: 10))
      packsRow.tap()
      XCTAssertTrue(app.navigationBars["Vocabulary packs"].appears(within: 10))
      capture("\(prefix)04-vocabulary-packs-dark")
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
      )

      app.openTab("Settings")
      XCTAssertTrue(picker.appears(within: 10))
      scrollToElement(picker)
      picker.buttons["System"].tap()
      eventually("System segment selected") { picker.buttons["System"].isSelected }
    }
  }

  private func toggleSwitch(_ toggle: XCUIElement, to expectedValue: String) {
    if (toggle.value as? String) == expectedValue { return }
    toggle.tap()
    if (toggle.value as? String) != expectedValue {
      toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
    }
    eventually("toggle value becomes \(expectedValue)") {
      (toggle.value as? String) == expectedValue
    }
  }

  private func scrollToElement(_ element: XCUIElement, maxSwipes: Int = 8) {
    if element.exists && element.isHittable { return }
    for _ in 0..<maxSwipes {
      if element.exists && element.isHittable { return }
      app.swipeUp()
    }
    XCTAssertTrue(
      element.exists && element.isHittable, "Element not reachable after scrolling: \(element)")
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
