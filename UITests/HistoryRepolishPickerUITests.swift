import XCTest

@MainActor final class HistoryRepolishPickerUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEC4_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  private var isDarkRun: Bool {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEC4_DARK"] == "1"
  }

  private var contentSizeOverride: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEC4_CONTENT_SIZE"]
    return raw?.isEmpty == false ? raw : nil
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testTryAnotherMenuRepolishesWithoutMutatingGlobalPolishSettings() throws {
    var args = [
      "-simulatorSpeech", "Um, we all met on Tuesday. ||| Second sample.",
      "-standInModel", "YES",
      "-standInReset", "YES",
    ]
    if let contentSizeOverride {
      args += ["-UIPreferredContentSizeCategoryName", contentSizeOverride]
    }
    app.launchArguments = args
    reopen(app)
    app.launchArguments =
      contentSizeOverride.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []

    if isDarkRun {
      app.openTab("Settings")
      let picker = app.segmentedControls["Appearance"]
      XCTAssertTrue(picker.appears(within: 10))
      app.bringOnScreen(picker, named: "Appearance")
      picker.buttons["Dark"].tap()
      XCTAssertTrue(picker.buttons["Dark"].isSelected)
      app.openTab("Home")
    }

    // 1. Dictate twice on Home so the first dictation moves to `.delivered` and can be rewritten.
    app.startDictating()
    finishDictation(reading: "We all met on Tuesday.")
    app.startDictating()
    finishDictation(reading: "Second sample.")
    let targetDictation = app.dictation(reading: "We all met on Tuesday.")
    scrollHomeTo(targetDictation)
    targetDictation.tap()

    let words = app.staticTexts["words"]
    XCTAssertTrue(words.appears(within: 10))
    XCTAssertEqual(words.label, "We all met on Tuesday.")
    XCTAssertTrue(app.buttons["Write again"].appears(within: 5))

    // Without EG-1 downloaded and without cloud keys, only "Clean up only" is offered.
    let tryAnother = app.buttons["try another"]
    XCTAssertTrue(tryAnother.appears(within: 5))
    tryAnother.tap()
    let cleanUpOnly = app.buttons["Clean up only"]
    XCTAssertTrue(cleanUpOnly.appears(within: 5))
    XCTAssertFalse(app.buttons["On this iPhone (EG-1)"].exists)
    XCTAssertFalse(app.buttons["OpenAI"].exists)
    XCTAssertFalse(app.buttons["Gemini"].exists)
    XCTAssertFalse(app.buttons["Claude"].exists)
    cleanUpOnly.tap()
    XCTAssertTrue(app.staticTexts["The words stay the same."].appears(within: 10))

    // 2. Download stand-in EG-1 so it is ready on disk, then switch global AI polish back to Off.
    app.openAIPolish()
    let eg1Row = app.buttons["EG-1"]
    XCTAssertTrue(eg1Row.appears(within: 10))
    eg1Row.tap()
    let usesText = app.staticTexts.matching(
      NSPredicate(format: "label BEGINSWITH 'Uses '")
    ).firstMatch
    XCTAssertTrue(usesText.appears(within: 30))
    let offButton = app.buttons["Off"]
    scrollInPolish(offButton)
    XCTAssertTrue(offButton.appears(within: 10))
    offButton.tap()
    app.waitForPolishStatus("AI polish is off")

    // 3. Reopen Home -> PastDictationView. Global polish is still Off, yet EG-1 is offered.
    app.openTab("Home")
    scrollHomeTo(targetDictation)
    targetDictation.tap()
    XCTAssertTrue(words.appears(within: 10))
    XCTAssertTrue(app.buttons["Write again"].appears(within: 5))
    capture("01-past-dictation-actions")
    if shotPrefix.isEmpty {
      try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    app.bringOnScreen(tryAnother, named: "try another")
    tryAnother.tap()
    let eg1Option = app.buttons["On this iPhone (EG-1)"]
    XCTAssertTrue(eg1Option.appears(within: 5))
    XCTAssertTrue(cleanUpOnly.exists)
    capture("02-try-another-menu")
    eg1Option.tap()

    // 4. Non-destructive comparison: Current vs New.
    let newWords = app.staticTexts["new words"]
    XCTAssertTrue(newWords.appears(within: 10))
    XCTAssertEqual(newWords.label, "EG-1 heard: We all met on Tuesday.")
    XCTAssertTrue(app.staticTexts["Current"].exists)
    XCTAssertTrue(app.staticTexts["New"].exists)
    XCTAssertTrue(app.buttons["Keep current"].exists)
    XCTAssertTrue(app.buttons["Keep new"].exists)
    capture("03-repolish-comparison")
    if shotPrefix.isEmpty {
      try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    // "Keep current" leaves the stored dictation unchanged.
    let keepCurrent = app.buttons["Keep current"]
    app.bringOnScreen(keepCurrent, named: "Keep current")
    keepCurrent.tap()
    XCTAssertTrue(newWords.waitForNonExistence(timeout: 5))
    XCTAssertEqual(words.label, "We all met on Tuesday.")

    // "Keep new" commits the override result; then "Clean up only" reverts without cloud/EG-1.
    app.bringOnScreen(tryAnother, named: "try another")
    tryAnother.tap()
    XCTAssertTrue(eg1Option.appears(within: 5))
    eg1Option.tap()
    XCTAssertTrue(newWords.appears(within: 10))
    let keepNew = app.buttons["Keep new"]
    app.bringOnScreen(keepNew, named: "Keep new")
    keepNew.tap()
    XCTAssertTrue(newWords.waitForNonExistence(timeout: 5))
    XCTAssertEqual(words.label, "EG-1 heard: We all met on Tuesday.")

    app.bringOnScreen(tryAnother, named: "try another")
    tryAnother.tap()
    XCTAssertTrue(cleanUpOnly.appears(within: 5))
    cleanUpOnly.tap()
    XCTAssertTrue(newWords.appears(within: 10))
    XCTAssertEqual(newWords.label, "We all met on Tuesday.")
    app.bringOnScreen(keepNew, named: "Keep new")
    keepNew.tap()
    XCTAssertTrue(newWords.waitForNonExistence(timeout: 5))
    XCTAssertEqual(words.label, "We all met on Tuesday.")

    // 5. Verify global PolishSettings stayed Off throughout.
    app.openAIPolish()
    app.waitForPolishStatus("AI polish is off")
    let removeEG1 = app.buttons["Remove EG-1"]
    if removeEG1.appears(within: 5) {
      scrollInPolish(removeEG1, defaultBelow: false)
      removeEG1.tap()
      let confirm = app.sheets["Remove EG-1 from this iPhone?"]
      XCTAssertTrue(confirm.appears(within: 5))
      confirm.buttons["Remove EG-1"].tap()
      XCTAssertTrue(app.buttons["Download"].appears(within: 10))
    }
    if isDarkRun {
      app.openTab("Settings")
      let picker = app.segmentedControls["Appearance"]
      XCTAssertTrue(picker.appears(within: 10))
      app.bringOnScreen(picker, named: "Appearance")
      picker.buttons["System"].tap()
    }
  }

  private func finishDictation(reading words: String) {
    app.buttons["Finish"].tap()
    XCTAssertTrue(app.dictate.appears(within: 30))
    let row = app.dictation(reading: words)
    if !row.appears(within: 2) { scrollHomeTo(row) }
    XCTAssertTrue(row.appears(within: 10))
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

  private func scrollInPolish(_ element: XCUIElement, defaultBelow: Bool = true) {
    let navBottom = app.navigationBars["AI polish"].frame.maxY
    let tabTop = app.tabBars.firstMatch.frame.minY
    for _ in 0..<14 {
      let isBelow: Bool
      if element.exists {
        let frame = element.frame
        if frame.minY >= navBottom, frame.maxY <= tabTop { return }
        isBelow = frame.midY > app.frame.midY || frame.maxY > tabTop
      } else {
        isBelow = defaultBelow
      }
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: isBelow ? 0.5 : 0.25))
        .press(
          forDuration: 0.05,
          thenDragTo: app.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: isBelow ? 0.25 : 0.5)),
          withVelocity: .default, thenHoldForDuration: 0.1)
    }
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
