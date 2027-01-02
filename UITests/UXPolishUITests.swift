import XCTest

@MainActor final class UXPolishUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_UX_POLISH_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testUXPolishFlowsLight() throws {
    try runScreenWalk(darkMode: false, contentSize: nil, modePrefix: "light-")
  }

  func testUXPolishFlowsDark() throws {
    try runScreenWalk(darkMode: true, contentSize: nil, modePrefix: "dark-")
  }

  func testUXPolishAccessibility5() throws {
    try runScreenWalk(
      darkMode: false,
      contentSize: "UICTContentSizeCategoryAccessibilityXXXL",
      modePrefix: "ax5-"
    )
  }

  private func runScreenWalk(
    darkMode: Bool,
    contentSize: String?,
    modePrefix: String
  ) throws {
    var auditFailures: [String] = []
    var args = [
      "-simulatorKeyboardReady", "YES",
      "-simulatorSpeech",
      "Hello from UX polish. It reads cleanly at a glance.|||Hello from UX polish.",
      "-simulatorAudioFixture", "sample",
    ]
    if let contentSize {
      args += ["-UIPreferredContentSizeCategoryName", contentSize]
    }
    app.launchArguments = args
    reopen(app)
    app.launchArguments = contentSize.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []

    addTeardownBlock { @MainActor in
      self.app.openTab("Settings")
      let picker = self.app.segmentedControls["Appearance"]
      if picker.appears(within: 5) {
        self.bringIntoView(picker)
        picker.buttons["System"].tap()
      }
    }
    setAppearance(darkMode ? "Dark" : "Light")
    app.openTab("Home")

    // 1. Home
    XCTAssertTrue(app.buttons["dictate"].appears(within: 10))
    capture("\(modePrefix)01-home")
    collectAudit(screen: "\(modePrefix)home", into: &auditFailures)

    // 2. Transcribe a file (Choose + Result)
    let more = app.buttons["More"]
    XCTAssertTrue(more.appears(within: 5))
    more.tap()
    let transcribeItem = app.buttons["Transcribe a file"]
    XCTAssertTrue(transcribeItem.appears(within: 5))
    transcribeItem.tap()
    XCTAssertTrue(app.navigationBars["Transcribe a file"].appears(within: 10))
    capture("\(modePrefix)02-transcribe-choose")
    collectAudit(screen: "\(modePrefix)transcribe-choose", into: &auditFailures)

    let useFixture = app.buttons["use test recording"]
    XCTAssertTrue(useFixture.appears(within: 5))
    bringIntoView(useFixture)
    useFixture.tap()
    let transcript = app.staticTexts["transcribed file text"]
    XCTAssertTrue(transcript.appears(within: 20))
    capture("\(modePrefix)03-transcribe-result")
    let anotherFile = app.buttons["transcribe another file"]
    bringIntoView(anotherFile)
    capture("\(modePrefix)04-transcribe-bottom")
    collectAudit(screen: "\(modePrefix)transcribe-result", into: &auditFailures)
    app.navigationBars["Transcribe a file"].buttons.element(boundBy: 0).tap()

    // 3. Dictate on Home -> PastDictationView
    var firstDictation = app.dictation(reading: nil)
    if !firstDictation.appears(within: 2) {
      app.startDictating()
      app.buttons["Finish"].tap()
      XCTAssertTrue(app.dictate.appears(within: 30))
      firstDictation = app.dictation(reading: "Hello from UX polish.")
      bringIntoView(firstDictation)
    }
    if firstDictation.appears(within: 5) {
      capture("\(modePrefix)05-home-with-history")
      firstDictation.tap()
      XCTAssertTrue(app.staticTexts["words"].appears(within: 10))
      capture("\(modePrefix)06-past-dictation")
      let deleteButton = app.buttons["Delete"]
      bringIntoView(deleteButton)
      collectAudit(screen: "\(modePrefix)past-dictation", into: &auditFailures)
      app.navigationBars["Dictation"].buttons.element(boundBy: 0).tap()
    }

    // 4. Settings Bento & bottom clearance
    app.openTab("Settings")
    XCTAssertTrue(app.buttons["Dictate from anywhere"].appears(within: 10))
    capture("\(modePrefix)07-settings-top")
    collectAudit(screen: "\(modePrefix)settings-top", into: &auditFailures)
    let ackButton = app.buttons["Acknowledgements"]
    bringIntoView(ackButton)
    XCTAssertTrue(ackButton.isHittable)
    capture("\(modePrefix)08-settings-bottom")
    collectAudit(screen: "\(modePrefix)settings-bottom", into: &auditFailures)

    ackButton.tap()
    XCTAssertTrue(app.navigationBars["Acknowledgements"].appears(within: 10))
    let eg1License = app.staticTexts.matching(
      NSPredicate(format: "label CONTAINS %@", "EG-1 Community Model License")
    ).firstMatch
    bringIntoView(eg1License)
    let eg1Terms = app.staticTexts.matching(
      NSPredicate(format: "label CONTAINS %@", "This license governs the EG-1 model weights")
    ).firstMatch
    bringIntoView(eg1Terms)
    for platform in ["Android", "macOS", "Windows"] {
      let match = app.staticTexts.matching(
        NSPredicate(format: "label CONTAINS[c] %@", platform)
      ).firstMatch
      XCTAssertFalse(
        match.exists, "Found forbidden platform reference '\(platform)' in AcknowledgementsView")
    }
    capture("\(modePrefix)08d-acknowledgements")
    collectAudit(screen: "\(modePrefix)acknowledgements", into: &auditFailures)
    app.navigationBars["Acknowledgements"].buttons.element(boundBy: 0).tap()

    // 4b. Dictate from anywhere & Speech language
    app.openPage("Dictate from anywhere")
    XCTAssertTrue(app.navigationBars["Dictate from anywhere"].appears(within: 10))
    capture("\(modePrefix)08b-anywhere")
    collectAudit(screen: "\(modePrefix)anywhere", into: &auditFailures)
    app.navigationBars["Dictate from anywhere"].buttons.element(boundBy: 0).tap()

    app.openPage("Speech language")
    XCTAssertTrue(app.navigationBars["Languages"].appears(within: 10))
    capture("\(modePrefix)08c-languages")
    collectAudit(screen: "\(modePrefix)languages", into: &auditFailures)
    app.navigationBars["Languages"].buttons.element(boundBy: 0).tap()

    // 5. Typing
    app.openPage("Typing")
    XCTAssertTrue(app.navigationBars["Typing"].appears(within: 10))
    capture("\(modePrefix)09-typing")
    let vibration = app.switches["Key vibration"].firstMatch
    bringIntoView(vibration)
    capture("\(modePrefix)10-typing-bottom")
    collectAudit(screen: "\(modePrefix)typing", into: &auditFailures)
    app.navigationBars["Typing"].buttons.element(boundBy: 0).tap()

    // 6. Words it learns
    app.openPage("Words it learns")
    XCTAssertTrue(app.navigationBars["Words it learns"].appears(within: 10))
    capture("\(modePrefix)11-self-learning")
    collectAudit(screen: "\(modePrefix)self-learning", into: &auditFailures)
    app.navigationBars["Words it learns"].buttons.element(boundBy: 0).tap()

    // 7. Help -> What's new & Bluetooth guide
    app.openPage("Help and privacy")
    XCTAssertTrue(app.navigationBars["Help and privacy"].appears(within: 10))
    let whatsNewRow = app.buttons["What's new"]
    bringIntoView(whatsNewRow)
    whatsNewRow.tap()
    XCTAssertTrue(app.navigationBars["What's new"].appears(within: 10))
    capture("\(modePrefix)12-whats-new")
    let releasesLink = app.links["All releases on GitHub"].firstMatch
    bringIntoView(releasesLink)
    capture("\(modePrefix)13-whats-new-bottom")
    collectAudit(screen: "\(modePrefix)whats-new", into: &auditFailures)
    app.navigationBars["What's new"].buttons.element(boundBy: 0).tap()

    let bluetoothRow = app.buttons["Using Bluetooth earbuds"]
    bringIntoView(bluetoothRow, defaultBelow: false)
    bluetoothRow.tap()
    XCTAssertTrue(app.navigationBars["Using Bluetooth earbuds"].appears(within: 10))
    capture("\(modePrefix)14-bluetooth-guide")
    collectAudit(screen: "\(modePrefix)bluetooth-guide", into: &auditFailures)
    app.navigationBars["Using Bluetooth earbuds"].buttons.element(boundBy: 0).tap()
    app.navigationBars["Help and privacy"].buttons.element(boundBy: 0).tap()

    // 8. AI polish
    app.openAIPolish()
    XCTAssertTrue(app.navigationBars["AI polish"].appears(within: 10))
    capture("\(modePrefix)15-ai-polish-top")
    let cleanup = app.switches["Clean up my words"].firstMatch
    bringIntoView(cleanup)
    capture("\(modePrefix)16-ai-polish-cleanup")
    collectAudit(screen: "\(modePrefix)ai-polish", into: &auditFailures)

    // 9. Dictionary -> Vocabulary packs
    app.openDictionary()
    let packsRow = app.buttons["Vocabulary packs"]
    bringIntoView(packsRow)
    XCTAssertTrue(packsRow.appears(within: 5))
    packsRow.tap()
    XCTAssertTrue(app.navigationBars["Vocabulary packs"].appears(within: 10))
    capture("\(modePrefix)17-vocabulary-packs")
    collectAudit(screen: "\(modePrefix)vocabulary-packs", into: &auditFailures)

    let browseTech = app.buttons["browse tech pack"]
    XCTAssertTrue(browseTech.appears(within: 5))
    browseTech.tap()
    XCTAssertTrue(app.navigationBars["Tech"].appears(within: 10))
    capture("\(modePrefix)18-vocabulary-pack-browse")
    collectAudit(screen: "\(modePrefix)vocabulary-pack-browse", into: &auditFailures)
    app.navigationBars["Tech"].buttons["Close"].tap()
    app.navigationBars["Vocabulary packs"].buttons.element(boundBy: 0).tap()

    setAppearance("System")
    XCTAssertTrue(auditFailures.isEmpty, "Audit issues:\n" + auditFailures.joined(separator: "\n"))
  }

  private func setAppearance(_ segment: String) {
    app.openTab("Settings")
    let picker = app.segmentedControls["Appearance"]
    XCTAssertTrue(picker.appears(within: 10))
    bringIntoView(picker)
    let button = picker.buttons[segment]
    XCTAssertTrue(button.appears(within: 5))
    button.tap()
    eventually("\(segment) appearance selected") { button.isSelected }
  }

  private func bringIntoView(
    _ element: XCUIElement, defaultBelow: Bool = true, maxSwipes: Int = 24
  ) {
    let navBottom = app.navigationBars.firstMatch.frame.maxY
    let tabBarTop =
      app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame.minY : app.frame.maxY
    for _ in 0..<maxSwipes {
      let isBelow: Bool
      if element.exists {
        let frame = element.frame
        if element.isHittable && frame.minY >= navBottom && frame.maxY <= tabBarTop - 4 {
          return
        }
        isBelow = frame.midY > app.frame.midY || frame.maxY > tabBarTop - 4
      } else {
        isBelow = defaultBelow
      }
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: isBelow ? 0.65 : 0.38))
        .press(
          forDuration: 0.05,
          thenDragTo: app.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: isBelow ? 0.28 : 0.72)),
          withVelocity: .default, thenHoldForDuration: 0.1)
    }
    XCTAssertTrue(element.exists && element.isHittable, "Could not reach \(element)")
  }

  private func collectAudit(screen: String, into failures: inout [String]) {
    var found: [String] = []
    do {
      try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]) {
        issue in
        // iOS 27 UINavigationBar system back button (_UIButtonBarButton) reports <44pt on SE.
        if issue.element == nil, issue.detailedDescription.contains("_UIButtonBarButton") {
          return true
        }
        // Apple's hardware name "Action button" inside a UISegmentedControl segment carries the
        // system .button trait, which triggers UIKit's generic "Label duplicates traits" audit.
        if issue.compactDescription == "Label duplicates traits",
          issue.detailedDescription.contains("UISegment"),
          issue.element?.label == "Action button"
        {
          return true
        }
        let entry =
          "[\(screen)] \(issue.compactDescription) | \(issue.detailedDescription) | element=\(String(describing: issue.element))"
        print("UX_POLISH_AUDIT \(entry)")
        found.append(entry)
        return true
      }
    } catch {
      found.append("[\(screen)] audit threw: \(error)")
    }
    failures.append(contentsOf: found)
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
