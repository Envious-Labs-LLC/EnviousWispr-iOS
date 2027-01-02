import XCTest

@MainActor final class HistoryFilterAndExportUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEG1_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testHistoryFilterAndExportLight() throws {
    try runFullFlow(darkMode: false, contentSize: nil, modePrefix: "light-")
  }

  func testHistoryFilterAndExportDark() throws {
    try runCompactVisualFlow(darkMode: true, contentSize: nil, modePrefix: "dark-")
  }

  func testHistoryFilterAndExportAccessibility5() throws {
    try runCompactVisualFlow(
      darkMode: false,
      contentSize: "UICTContentSizeCategoryAccessibilityXXXL",
      modePrefix: "ax5-"
    )
  }

  private func runFullFlow(
    darkMode: Bool,
    contentSize: String?,
    modePrefix: String
  ) throws {
    addTeardownBlock { @MainActor in
      self.cleanupHistoryAndAppearance(contentSize: contentSize)
    }

    var args = [
      "-simulatorKeyboardReady", "YES",
      "-simulatorSeedFilterHistory", "YES",
      "-simulatorSpeech", "From app: grocery list.",
    ]
    if let contentSize {
      args += ["-UIPreferredContentSizeCategoryName", contentSize]
    }
    app.launchArguments = args
    reopen(app)
    app.launchArguments = contentSize.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []

    if darkMode {
      setAppearance("Dark")
    }
    app.openTab("Home")
    deleteExistingHistoryIfPresent()

    app.launchArguments = args
    reopen(app)
    app.launchArguments = contentSize.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []
    app.openTab("Home")

    app.startDictating()
    app.finishDictating(reading: "From app: grocery list.")

    let appRow = app.dictation(reading: "From app: grocery list.")
    let keyboardRow = app.dictation(reading: "From keyboard: meeting notes.")
    XCTAssertTrue(appRow.appears(within: 10))
    XCTAssertTrue(keyboardRow.appears(within: 10))

    capture("\(modePrefix)01-home-all")
    try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    // 1. Before any unwritten item exists, Needs attention shows the empty-filter state and disables export.
    selectFilter("needsAttention")
    XCTAssertTrue(app.staticTexts["No matching dictations"].appears(within: 5))
    let showAllButton = app.buttons["show all dictations"]
    XCTAssertTrue(showAllButton.appears(within: 5))
    capture("\(modePrefix)02-empty-filter")
    try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    let more = app.buttons["More"]
    XCTAssertTrue(more.appears(within: 5))
    more.tap()
    let exportHistory = app.buttons["Export history"]
    XCTAssertTrue(exportHistory.appears(within: 5))
    XCTAssertFalse(exportHistory.isEnabled)
    dismissMenuIfOpen()

    scrollHomeTo(showAllButton)
    showAllButton.tap()
    XCTAssertTrue(appRow.appears(within: 5))
    XCTAssertTrue(keyboardRow.appears(within: 5))

    // 2. Create a real unwritten recording so Needs attention has an actionable item.
    app.launchArguments = [
      "-simulatorKeyboardReady", "YES",
      "-simulatorNoLanguage", "YES",
      "-simulatorMutePlayback", "YES",
    ]
    reopen(app)
    app.launchArguments = []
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

    app.launchArguments = ["-simulatorKeyboardReady", "YES"]
    reopen(app)
    app.launchArguments = []
    app.openTab("Home")

    let unwrittenRow = app.dictation(reading: "Not turned into text yet")
    XCTAssertTrue(unwrittenRow.appears(within: 10))

    // 3. Filter by App, Keyboard, and Needs attention.
    selectFilter("app")
    XCTAssertTrue(appRow.appears(within: 5))
    XCTAssertTrue(keyboardRow.waitForNonExistence(timeout: 5))

    selectFilter("keyboard")
    XCTAssertTrue(keyboardRow.appears(within: 5))
    XCTAssertTrue(appRow.waitForNonExistence(timeout: 5))
    XCTAssertTrue(unwrittenRow.waitForNonExistence(timeout: 5))
    capture("\(modePrefix)03-filtered-keyboard")

    // 4. Copy all exports only the currently visible filtered items.
    more.tap()
    XCTAssertTrue(exportHistory.appears(within: 5))
    XCTAssertTrue(exportHistory.isEnabled)
    exportHistory.tap()
    XCTAssertTrue(app.buttons["Markdown (.md)"].appears(within: 5))
    XCTAssertTrue(app.buttons["Plain text (.txt)"].exists)
    let copyAll = app.buttons["Copy all"]
    XCTAssertTrue(copyAll.exists)
    capture("\(modePrefix)04-export-menu")
    copyAll.tap()
    XCTAssertTrue(copyAll.waitForNonExistence(timeout: 5))

    selectFilter("needsAttention")
    XCTAssertTrue(unwrittenRow.appears(within: 5))
    XCTAssertTrue(appRow.waitForNonExistence(timeout: 5))
    XCTAssertTrue(keyboardRow.waitForNonExistence(timeout: 5))

    // 5. Search matches distinct rawText ("cafe") on All, Show all resets both filter and search,
    //    and Export opens .fileExporter for .md & .txt.
    selectFilter("all")
    XCTAssertTrue(appRow.appears(within: 5))
    let searchField = app.searchFields["Search your history"]
    XCTAssertTrue(searchField.appears(within: 5))
    searchField.tap()
    searchField.typeText("cafe")
    dismissSearchKeyboardIfPresent()
    XCTAssertTrue(keyboardRow.appears(within: 5))
    XCTAssertTrue(appRow.waitForNonExistence(timeout: 5))
    clearSearch(searchField)
    XCTAssertTrue(appRow.appears(within: 5))

    selectFilter("app")
    searchField.tap()
    searchField.typeText("zzznonexistent")
    dismissSearchKeyboardIfPresent()
    XCTAssertTrue(app.staticTexts["No matching dictations"].appears(within: 5))
    XCTAssertTrue(showAllButton.appears(within: 5))
    scrollHomeTo(showAllButton)
    showAllButton.tap()
    XCTAssertTrue(appRow.appears(within: 5))
    XCTAssertTrue(keyboardRow.appears(within: 5))
    XCTAssertTrue(unwrittenRow.appears(within: 5))

    more.tap()
    XCTAssertTrue(exportHistory.appears(within: 5))
    exportHistory.tap()
    let mdOption = app.buttons["Markdown (.md)"]
    XCTAssertTrue(mdOption.appears(within: 5))
    mdOption.tap()
    dismissExporterIfShown()

    more.tap()
    XCTAssertTrue(exportHistory.appears(within: 5))
    exportHistory.tap()
    let txtOption = app.buttons["Plain text (.txt)"]
    XCTAssertTrue(txtOption.appears(within: 5))
    txtOption.tap()
    dismissExporterIfShown()
  }

  private func runCompactVisualFlow(
    darkMode: Bool,
    contentSize: String?,
    modePrefix: String
  ) throws {
    addTeardownBlock { @MainActor in
      self.cleanupHistoryAndAppearance(contentSize: contentSize)
    }

    var args = [
      "-simulatorKeyboardReady", "YES",
      "-simulatorSeedFilterHistory", "YES",
      "-simulatorSpeech", "From app: grocery list.",
    ]
    if let contentSize {
      args += ["-UIPreferredContentSizeCategoryName", contentSize]
    }
    app.launchArguments = args
    reopen(app)
    app.launchArguments = contentSize.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []

    if darkMode {
      setAppearance("Dark")
    }
    app.openTab("Home")
    deleteExistingHistoryIfPresent()

    app.launchArguments = args
    reopen(app)
    app.launchArguments = contentSize.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []
    app.openTab("Home")

    app.startDictating()
    app.buttons["Finish"].tap()
    XCTAssertTrue(app.dictate.appears(within: 30))

    let appRow = app.dictation(reading: "From app: grocery list.")
    if !appRow.appears(within: 2) { scrollHomeTo(appRow) }
    XCTAssertTrue(appRow.appears(within: 10))
    let keyboardRow = app.dictation(reading: "From keyboard: meeting notes.")
    if !keyboardRow.appears(within: 2) { scrollHomeTo(keyboardRow) }
    XCTAssertTrue(keyboardRow.appears(within: 10))
    capture("\(modePrefix)01-home-all")
    try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    selectFilter("keyboard")
    XCTAssertTrue(keyboardRow.appears(within: 5))
    capture("\(modePrefix)02-filtered-keyboard")
    try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    selectFilter("needsAttention")
    XCTAssertTrue(app.staticTexts["No matching dictations"].appears(within: 5))
    capture("\(modePrefix)03-empty-filter")
    try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    let showAllButton = app.buttons["show all dictations"]
    XCTAssertTrue(showAllButton.appears(within: 5))
    XCTAssertTrue(showAllButton.isHittable)
    XCTAssertLessThanOrEqual(showAllButton.frame.maxY, app.dictate.frame.minY)
    showAllButton.tap()
    XCTAssertTrue(showAllButton.waitForNonExistence(timeout: 5))
    scrollHomeTo(appRow)
    XCTAssertTrue(appRow.appears(within: 5))

    let more = app.buttons["More"]
    XCTAssertTrue(more.appears(within: 5))
    more.tap()
    let exportHistory = app.buttons["Export history"]
    XCTAssertTrue(exportHistory.appears(within: 5))
    exportHistory.tap()
    XCTAssertTrue(app.buttons["Markdown (.md)"].appears(within: 5))
    capture("\(modePrefix)04-export-menu")
    app.buttons["Copy all"].tap()
  }

  private func selectFilter(_ rawValue: String) {
    let pill = app.buttons["historyFilter.\(rawValue)"]
    XCTAssertTrue(pill.appears(within: 5), "Missing filter pill \(rawValue)")
    let bar = app.scrollViews.containing(.button, identifier: "historyFilter.all").firstMatch
    if bar.exists {
      for _ in 0..<6 {
        let frame = pill.frame
        if !frame.isEmpty, frame.midX >= 20, frame.midX <= app.frame.maxX - 20 {
          break
        }
        if frame.midX < 20 {
          bar.swipeRight()
        } else {
          bar.swipeLeft()
        }
      }
    }
    XCTAssertTrue(pill.isHittable, "Filter pill \(rawValue) is not hittable")
    pill.tap()
  }

  private func scrollHomeTo(_ element: XCUIElement) {
    let filterScroll = app.scrollViews.containing(
      .button, identifier: "historyFilter.all"
    ).firstMatch
    let needsAttentionPill = app.buttons["historyFilter.needsAttention"]
    let topBound: CGFloat
    if filterScroll.exists {
      topBound = filterScroll.frame.maxY + 4
    } else if needsAttentionPill.exists {
      topBound = needsAttentionPill.frame.maxY + 4
    } else {
      topBound = app.navigationBars["EnviousWispr"].frame.maxY + 4
    }
    let bottomBound =
      (app.dictate.exists ? app.dictate.frame.minY : app.tabBars.firstMatch.frame.minY) - 24
    for _ in 0..<8 {
      let isBelow: Bool
      if element.exists {
        let frame = element.frame
        if !frame.isEmpty, frame.minY >= topBound, frame.maxY <= bottomBound {
          return
        }
        isBelow = frame.midY > app.frame.midY || frame.maxY > bottomBound
      } else {
        isBelow = true
      }
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: isBelow ? 0.58 : 0.35))
        .press(
          forDuration: 0.05,
          thenDragTo: app.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: isBelow ? 0.32 : 0.62)),
          withVelocity: .default,
          thenHoldForDuration: 0.05
        )
    }
  }

  private func dismissMenuIfOpen() {
    let popoverDismiss = app.otherElements["PopoverDismissRegion"]
    if popoverDismiss.exists {
      popoverDismiss.tap()
      return
    }
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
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

  private func dismissExporterIfShown() {
    let dismiss = app.buttons.matching(
      NSPredicate(format: "label IN %@", ["Cancel", "Close"])
    ).firstMatch
    XCTAssertTrue(dismiss.appears(within: 6), "History export sheet did not appear")
    dismiss.tap()
    XCTAssertTrue(dismiss.waitForNonExistence(timeout: 5))
  }

  private func setAppearance(_ segment: String) {
    app.openTab("Settings")
    let picker = app.segmentedControls["Appearance"]
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    let button = picker.buttons[segment]
    XCTAssertTrue(button.appears(within: 5))
    if !button.isSelected {
      button.tap()
      eventually("\(segment) appearance selected") { button.isSelected }
    }
  }

  private func deleteExistingHistoryIfPresent() {
    let more = app.buttons["More"]
    guard more.appears(within: 5) else { return }
    more.tap()
    let deleteAll = app.buttons["Delete all"]
    if deleteAll.appears(within: 2) {
      deleteAll.tap()
      let confirm = app.sheets["Delete everything you dictated from this iPhone?"].buttons[
        "Delete all"]
      if confirm.appears(within: 3) {
        confirm.tap()
        _ = app.staticTexts["Nothing dictated yet"].appears(within: 5)
      }
    } else {
      dismissMenuIfOpen()
    }
  }

  private func cleanupHistoryAndAppearance(contentSize: String?) {
    app.launchArguments = contentSize.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []
    app.openTab("Home")
    deleteExistingHistoryIfPresent()
    setAppearance("System")
  }

  private func capture(_ name: String) {
    guard let shotsDirectory else { return }
    let folder = URL(fileURLWithPath: shotsDirectory, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(shotPrefix)\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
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
}
