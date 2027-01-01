import XCTest
import notify

@MainActor final class QuickAddCustomWordUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEF6_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func test1LiveDictionaryRefreshFromQuickAddIntentLightAndDark() throws {
    app.launchArguments = [
      "-simulatorQuickAddSpec",
      "Qualtrics=qual trix|||qualtrics=QUAL TRIX|kwaltrix",
    ]
    reopen(app)
    app.openDictionary()

    capture("\(shotPrefix)dictionary-empty-light")

    // Trigger AddCustomWordIntent while DictionaryView stays open on screen.
    notify_post("ew.simulator.quickAdd")
    XCTAssertTrue(app.buttons["Select"].appears(within: 10), app.debugDescription)
    let initialRow = app.buttons["Qualtrics, Instead of qual trix"]
    scrollToElement(initialRow)
    XCTAssertTrue(initialRow.appears(within: 10), app.debugDescription)
    capture("\(shotPrefix)dictionary-live-added-light")

    // Trigger a second AddCustomWordIntent for the same word: dedupes "QUAL TRIX" and merges "kwaltrix".
    notify_post("ew.simulator.quickAdd")
    let mergedRow = app.buttons["Qualtrics, Instead of qual trix or kwaltrix"]
    XCTAssertTrue(mergedRow.appears(within: 10), app.debugDescription)
    capture("\(shotPrefix)dictionary-live-merged-light")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    // Tap the live-refreshed row to verify aliases in WordView.
    mergedRow.tap()
    XCTAssertTrue(app.navigationBars["Qualtrics"].appears(within: 10))
    let heardAsField = app.descendants(matching: .any)["heard as"].firstMatch
    XCTAssertTrue(heardAsField.appears(within: 5))
    XCTAssertEqual(heardAsField.value as? String, "qual trix, kwaltrix")
    capture("\(shotPrefix)word-detail-light")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    app.navigationBars.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(app.dictionaryField.appears(within: 10))

    // Verify persistence after foreground/relaunch and Dark mode rendering.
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
    capture("\(shotPrefix)dictionary-live-merged-dark")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    // Restore System appearance and clean up added word.
    mergedRow.tap()
    XCTAssertTrue(app.navigationBars["Qualtrics"].appears(within: 10))
    let deleteButton = app.buttons["Delete"]
    scrollToElement(deleteButton)
    deleteButton.tap()
    XCTAssertTrue(app.dictionaryField.appears(within: 10))

    app.openTab("Settings")
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    picker.buttons["System"].tap()
    eventually("System segment selected") { picker.buttons["System"].isSelected }
  }

  func test2Accessibility5DictionaryQuickAddLayout() throws {
    app.launchArguments = [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
      "-simulatorQuickAddSpec",
      "EnviousWispr=envious whisper|envious wisper",
    ]
    reopen(app)
    app.openDictionary()

    notify_post("ew.simulator.quickAdd")
    XCTAssertTrue(app.buttons["Select"].appears(within: 10), app.debugDescription)
    let row = app.buttons["EnviousWispr, Instead of envious whisper or envious wisper"]
    scrollToElement(row)
    XCTAssertTrue(row.appears(within: 10), app.debugDescription)
    capture("\(shotPrefix)ax5-dictionary-live-added")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    )

    scrollToElement(row)
    row.tap()
    XCTAssertTrue(app.navigationBars["EnviousWispr"].appears(within: 10))
    capture("\(shotPrefix)ax5-word-detail")
    let deleteButton = app.buttons["Delete"]
    scrollToElement(deleteButton, maxSwipes: 12)
    deleteButton.tap()
    XCTAssertTrue(app.dictionaryField.appears(within: 10))
  }

  private func scrollToElement(_ element: XCUIElement, maxSwipes: Int = 12) {
    for _ in 0..<maxSwipes {
      if element.exists && element.isHittable { return }
      let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.72))
      let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.25))
      start.press(forDuration: 0.02, thenDragTo: end)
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
    // deadline-fallback: the signal is the condition itself, polled by XCTest.
    let result = XCTWaiter.wait(for: [holds], timeout: 15)
    XCTAssertTrue(
      result == .completed || condition(), "Never happened: \(what)\n\(app.debugDescription)")
  }
}
