import XCTest

@MainActor final class OpenAudioFileUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEH3_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testOpenValidAudioFileLight() throws {
    try runOpenValidAudioFlow(darkMode: false, contentSize: nil, modePrefix: "light-")
  }

  func testOpenValidAudioFileDark() throws {
    try runOpenValidAudioFlow(darkMode: true, contentSize: nil, modePrefix: "dark-")
  }

  func testOpenValidAudioFileAccessibility5() throws {
    try runOpenValidAudioFlow(
      darkMode: false,
      contentSize: "UICTContentSizeCategoryAccessibilityXXXL",
      modePrefix: "ax5-"
    )
  }

  func testOpenInvalidURLShowsErrorAlert() throws {
    app.launchArguments = [
      "-simulatorOpenAudioFile", "invalid-url",
      "-simulatorMutePlayback", "YES",
    ]
    reopen(app)
    app.launchArguments = []

    let alert = app.alerts["Could not open file"]
    XCTAssertTrue(alert.appears(within: 10))
    XCTAssertTrue(alert.staticTexts["Could not open that file."].exists)
    alert.buttons["OK"].tap()
    XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
  }

  func testOpenCorruptFileShowsTranscribeError() throws {
    app.launchArguments = [
      "-simulatorOpenAudioFile", "corrupt",
      "-simulatorMutePlayback", "YES",
    ]
    reopen(app)
    app.launchArguments = []

    XCTAssertTrue(app.navigationBars["Transcribe a file"].appears(within: 10))
    let errorText = app.staticTexts["transcribe file error"]
    XCTAssertTrue(errorText.appears(within: 15))
    XCTAssertEqual(
      errorText.label,
      "Could not read this file. Try another audio or video file."
    )
  }

  func testOpenAudioDefersDuringActiveDictation() throws {
    // Ensure microphone permission is settled on a fresh simulator before the deferred-open run.
    app.launchArguments = ["-simulatorMutePlayback", "YES"]
    reopen(app)
    if app.dictate.appears(within: 10) {
      app.dictate.tap()
      let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
      let allow = springboard.alerts.buttons["Allow"].firstMatch
      if allow.waitForExistence(timeout: 5) { allow.tap() }
      let cancel = app.buttons["Cancel"]
      if cancel.appears(within: 5) { cancel.tap() }
    }

    app.launchArguments = [
      "-simulatorSpeech", "Live dictation words.|||Opened audio transcript.",
      "-simulatorOpenAudioFile", "sample",
      "-simulatorDeferOpenAudioUntilRecording", "YES",
      "-simulatorMutePlayback", "YES",
    ]
    reopen(app)
    app.launchArguments = []

    app.startDictating()
    XCTAssertFalse(app.navigationBars["Transcribe a file"].exists)

    app.buttons["Finish"].tap()
    XCTAssertTrue(app.navigationBars["Transcribe a file"].appears(within: 30))

    let transcript = app.staticTexts["transcribed file text"]
    XCTAssertTrue(transcript.appears(within: 20))
    XCTAssertEqual(transcript.label, "Opened audio transcript.")
  }

  private func runOpenValidAudioFlow(
    darkMode: Bool,
    contentSize: String?,
    modePrefix: String
  ) throws {
    let spoken = "Hello from an opened audio file."
    if darkMode {
      addTeardownBlock { @MainActor in
        let back = self.app.navigationBars["Transcribe a file"].buttons.element(boundBy: 0)
        if back.exists && back.isHittable { back.tap() }
        self.app.openTab("Settings")
        let picker = self.app.segmentedControls["Appearance"]
        if picker.appears(within: 5) {
          self.app.bringOnScreen(picker, named: "Appearance")
          picker.buttons["System"].tap()
        }
      }
      app.launchArguments = ["-simulatorMutePlayback", "YES"]
      reopen(app)
      app.openTab("Settings")
      let picker = app.segmentedControls["Appearance"]
      XCTAssertTrue(picker.appears(within: 10))
      app.bringOnScreen(picker, named: "Appearance")
      picker.buttons["Dark"].tap()
      XCTAssertTrue(picker.buttons["Dark"].isSelected)
    }

    var args = [
      "-simulatorSpeech", spoken,
      "-simulatorOpenAudioFile", "sample",
      "-simulatorMutePlayback", "YES",
    ]
    if let contentSize {
      args += ["-UIPreferredContentSizeCategoryName", contentSize]
    }
    app.launchArguments = args
    reopen(app)
    app.launchArguments = contentSize.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []

    XCTAssertTrue(app.navigationBars["Transcribe a file"].appears(within: 10))
    let transcript = app.staticTexts["transcribed file text"]
    XCTAssertTrue(transcript.appears(within: 20))
    XCTAssertEqual(transcript.label, spoken)

    let shareButton = app.buttons["share file transcript"]
    let copyButton = app.buttons["copy file transcript"]
    app.bringOnScreen(copyButton, named: "copy file transcript")
    XCTAssertTrue(shareButton.appears(within: 5))
    XCTAssertTrue(shareButton.isHittable)
    XCTAssertTrue(copyButton.isHittable)
    XCTAssertEqual(shareButton.label, "Share")

    capture("\(modePrefix)open-audio-result")
    if contentSize == nil {
      try app.audit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]) {
        issue in
        issue.element == nil && issue.detailedDescription.contains("_UIButtonBarButton")
      }
    }

    shareButton.tap()
    let activityList = app.otherElements["ActivityListView"]
    XCTAssertTrue(activityList.appears(within: 10), "System share sheet did not appear")

    let closeShare = app.buttons.matching(
      NSPredicate(format: "identifier == 'header.closeButton' OR label IN %@", ["Close", "Cancel"])
    ).firstMatch
    let dismissPopover = app.otherElements["PopoverDismissRegion"]
    if closeShare.appears(within: 2) {
      closeShare.tap()
    } else if dismissPopover.exists {
      dismissPopover.tap()
    } else {
      XCTFail("Could not find a dismiss control for the system share sheet")
    }
    XCTAssertTrue(activityList.waitForNonExistence(timeout: 5))
  }

  private func capture(_ name: String) {
    guard let dir = shotsDirectory else { return }
    let folder = URL(fileURLWithPath: dir, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(shotPrefix)\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
  }
}
