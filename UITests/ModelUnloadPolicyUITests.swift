import XCTest

@MainActor final class ModelUnloadPolicyUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEC5_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testKeepModelInMemoryPickerPersistsAcrossRelaunch() throws {
    app.launchArguments = [
      "-simulatorKeyboardReady", "YES", "-standInModel", "YES", "-standInReset", "YES",
    ]
    reopen(app)
    app.launchArguments = []

    app.openAIPolish()

    // Picker is hidden while EG-1 is not downloaded and active.
    let picker = app.buttons["Keep model in memory"].firstMatch
    XCTAssertFalse(picker.exists)

    let download = app.buttons["Download"]
    XCTAssertTrue(download.appears(within: 10))
    app.bringOnScreen(download, named: "Download")
    download.tap()

    // Stand-in model downloads and prepares into ready state. At large text sizes, tapping Download
    // can leave the top of EG1Block scrolled above the viewport so UICollectionView unmounts it.
    if !picker.appears(within: 5) {
      for _ in 0..<6 {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
          .press(
            forDuration: 0.05,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)),
            withVelocity: .default, thenHoldForDuration: 0.1)
        if picker.appears(within: 2) { break }
      }
    }
    XCTAssertTrue(picker.appears(within: 20), app.debugDescription)
    app.bringOnScreen(picker, named: "Keep model in memory")
    let caption = app.staticTexts["Keeps EG-1 ready between dictations in the app."]
    XCTAssertTrue(caption.appears(within: 5))

    // Ensure baseline selection is "1 minute" in case an earlier test left another value.
    if !selectionMatches("1 minute", on: picker) {
      selectOption("1 minute", on: picker)
    }
    capture("00-unload-policy-default")

    if shotPrefix.isEmpty {
      try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    // Open menu, confirm all 4 options exist, and pick "Keep loaded in app".
    picker.tap()
    for option in ["Unload right away", "1 minute", "5 minutes", "Keep loaded in app"] {
      XCTAssertTrue(app.buttons[option].appears(within: 5), "Missing option \(option)")
    }
    capture("01-unload-policy-menu")
    app.buttons["Keep loaded in app"].tap()
    eventually("Keep loaded in app is selected") {
      self.selectionMatches("Keep loaded in app", on: picker)
    }
    capture("02-unload-policy-selected")

    // Reopen without resetting stand-in model and verify persisted selection.
    app.launchArguments = ["-simulatorKeyboardReady", "YES", "-standInModel", "YES"]
    reopen(app)
    app.launchArguments = []
    app.openAIPolish()
    XCTAssertTrue(picker.appears(within: 20), app.debugDescription)
    app.bringOnScreen(picker, named: "Keep model in memory")
    XCTAssertTrue(
      selectionMatches("Keep loaded in app", on: picker),
      "Expected Keep loaded in app after reopen; label=\(picker.label), value=\(String(describing: picker.value))"
    )

    // Switch back to "1 minute" and verify live change works.
    selectOption("1 minute", on: picker)
  }

  private func selectOption(_ option: String, on picker: XCUIElement) {
    picker.tap()
    let item = app.buttons[option]
    XCTAssertTrue(item.appears(within: 5), "Missing menu item \(option)")
    item.tap()
    eventually("\(option) is selected") {
      self.selectionMatches(option, on: picker)
    }
  }

  private func selectionMatches(_ expected: String, on picker: XCUIElement) -> Bool {
    if picker.label.contains(expected) { return true }
    if let value = picker.value as? String, value.contains(expected) { return true }
    return false
  }

  private func eventually(_ what: String, _ condition: @escaping @MainActor () -> Bool) {
    if condition() { return }
    let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { condition() } }
    let holds = XCTNSPredicateExpectation(predicate: predicate, object: nil)
    // deadline-fallback: the signal is the condition itself, polled by XCTest
    let result = XCTWaiter.wait(for: [holds], timeout: 15)
    XCTAssertTrue(
      result == .completed || condition(), "Never happened: \(what)\n\(app.debugDescription)")
  }

  private func capture(_ name: String) {
    guard let shotsDirectory else { return }
    let folder = URL(fileURLWithPath: shotsDirectory, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(shotPrefix)\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
  }
}
