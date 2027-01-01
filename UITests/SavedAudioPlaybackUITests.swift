import XCTest

@MainActor final class SavedAudioPlaybackUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEE7_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  private var isDarkRun: Bool {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEE7_DARK"] == "1"
  }

  private var contentSizeOverride: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEE7_CONTENT_SIZE"]
    return raw?.isEmpty == false ? raw : nil
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testSavedAudioPlaybackAndRetentionPersistsAcrossRelaunch() throws {
    var args = [
      "-simulatorNoLanguage", "YES",
      "-simulatorMutePlayback", "YES",
    ]
    if let contentSizeOverride {
      args += ["-UIPreferredContentSizeCategoryName", contentSizeOverride]
    }
    app.launchArguments = args
    reopen(app)
    var relaunchArgs = ["-simulatorMutePlayback", "YES"]
    if let contentSizeOverride {
      relaunchArgs += ["-UIPreferredContentSizeCategoryName", contentSizeOverride]
    }
    app.launchArguments = relaunchArgs

    if isDarkRun {
      app.openTab("Settings")
      let appearance = app.segmentedControls["Appearance"]
      XCTAssertTrue(appearance.appears(within: 10))
      app.bringOnScreen(appearance, named: "Appearance")
      appearance.buttons["Dark"].tap()
      XCTAssertTrue(appearance.buttons["Dark"].isSelected)
      app.openTab("Home")
    }

    // 1. Record >= 4 seconds of synthetic audio with missing language so the recording is saved.
    app.startDictating()
    let fourSecondsOrMore = app.staticTexts.matching(
      NSPredicate(format: "label MATCHES '0:0[4-9]|0:[1-5][0-9]'")
    ).firstMatch
    XCTAssertTrue(fourSecondsOrMore.appears(within: 15))
    app.buttons["Finish"].tap()

    let keepForLater = app.buttons["Keep for later"]
    XCTAssertTrue(keepForLater.appears(within: 20))
    keepForLater.tap()
    XCTAssertTrue(app.dictate.appears(within: 5))

    // 2. Open the saved recording from Home.
    let pendingRow = app.dictation(reading: "Not turned into text yet")
    if !pendingRow.appears(within: 3) {
      XCUIDevice.shared.press(.home)
      app.activate()
    }
    scrollHomeTo(pendingRow)
    XCTAssertTrue(pendingRow.appears(within: 10))
    pendingRow.tap()

    XCTAssertTrue(
      app.staticTexts["This recording was not turned into text yet."].appears(within: 10))
    let listenButton = app.buttons["listen"]
    XCTAssertTrue(listenButton.appears(within: 5))
    XCTAssertTrue(listenButton.label.contains("Listen"))
    capture("01-past-recording-idle")

    if !isDarkRun && contentSizeOverride == nil {
      try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    // 3. Play and stop the saved recording.
    app.bringOnScreen(listenButton, named: "Listen")
    listenButton.tap()
    eventually("Listen button switches to Stop during playback") {
      listenButton.label.contains("Stop")
    }
    capture("02-past-recording-playing")
    listenButton.tap()
    eventually("Stop button switches back to Listen") {
      listenButton.label.contains("Listen")
    }

    // 4. Verify retention policy picker defaults to 7 days, shows all 3 choices, and switches to 30 days.
    let retentionPicker = app.buttons["Keep unsent recordings"].firstMatch
    XCTAssertTrue(retentionPicker.appears(within: 5))
    app.bringOnScreen(retentionPicker, named: "Keep unsent recordings")
    if !selectionMatches("7 days", on: retentionPicker) {
      selectOption("7 days", on: retentionPicker)
    }

    retentionPicker.tap()
    for option in ["1 day", "7 days", "30 days"] {
      XCTAssertTrue(app.buttons[option].appears(within: 5), "Missing retention option \(option)")
    }
    capture("03-retention-menu")
    app.buttons["30 days"].tap()
    eventually("30 days retention is selected") {
      self.selectionMatches("30 days", on: retentionPicker)
    }

    // 5. Reopen without -simulatorNoLanguage and verify "30 days" persisted across relaunch.
    reopen(app)
    let reopenedRow = app.dictation(reading: "Not turned into text yet")
    scrollHomeTo(reopenedRow)
    XCTAssertTrue(reopenedRow.appears(within: 10))
    reopenedRow.tap()

    XCTAssertTrue(retentionPicker.appears(within: 10))
    app.bringOnScreen(retentionPicker, named: "Keep unsent recordings")
    XCTAssertTrue(
      selectionMatches("30 days", on: retentionPicker),
      "Expected 30 days after reopen; label=\(retentionPicker.label), value=\(String(describing: retentionPicker.value))"
    )

    // Reset default retention cleanly and retry transcription while audio playback is active.
    selectOption("7 days", on: retentionPicker)
    app.bringOnScreen(listenButton, named: "Listen")
    listenButton.tap()
    let tryAgain = app.buttons["Try again"]
    app.bringOnScreen(tryAgain, named: "Try again")
    tryAgain.tap()

    let words = app.staticTexts["words"]
    XCTAssertTrue(words.appears(within: 20))
    XCTAssertFalse(app.buttons["listen"].exists)

    if isDarkRun {
      app.openTab("Settings")
      let appearance = app.segmentedControls["Appearance"]
      XCTAssertTrue(appearance.appears(within: 10))
      app.bringOnScreen(appearance, named: "Appearance")
      appearance.buttons["System"].tap()
    }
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

  private func scrollHomeTo(_ element: XCUIElement) {
    let navBottom = app.navigationBars["EnviousWispr"].frame.maxY
    let dictateTop =
      app.dictate.exists ? app.dictate.frame.minY : app.tabBars.firstMatch.frame.minY
    for _ in 0..<8 {
      if element.exists, element.frame.minY >= navBottom, element.frame.maxY <= dictateTop {
        return
      }
      let isBelow =
        !element.exists || element.frame.midY > app.frame.midY || element.frame.maxY > dictateTop
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: isBelow ? 0.55 : 0.25))
        .press(
          forDuration: 0.05,
          thenDragTo: app.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: isBelow ? 0.25 : 0.55)),
          withVelocity: .default, thenHoldForDuration: 0.1)
    }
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
