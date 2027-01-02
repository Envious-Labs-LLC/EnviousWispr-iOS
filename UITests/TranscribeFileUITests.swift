import XCTest

@MainActor final class TranscribeFileUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_WAVEE1_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var devicePrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testTranscribeFileLightMode() throws {
    try runTranscribeFileFlow(darkMode: false, contentSize: nil, modePrefix: "light-")
  }

  func testTranscribeFileDarkMode() throws {
    try runTranscribeFileFlow(darkMode: true, contentSize: nil, modePrefix: "dark-")
  }

  func testTranscribeFileAccessibility5() throws {
    try runTranscribeFileFlow(
      darkMode: false,
      contentSize: "UICTContentSizeCategoryAccessibilityXXXL",
      modePrefix: "ax5-"
    )
  }

  func testPunctuationOnlySpeechShowsNothingHeard() throws {
    app.launchArguments = [
      "-simulatorSpeech", ", , , ,",
      "-simulatorAudioFixture", "sample",
    ]
    reopen(app)
    app.launchArguments = []

    let more = app.buttons["More"]
    XCTAssertTrue(more.appears(within: 10))
    more.tap()

    let transcribeButton = app.buttons["Transcribe a file"]
    XCTAssertTrue(transcribeButton.appears(within: 5))
    transcribeButton.tap()

    let useFixture = app.buttons["use test recording"]
    XCTAssertTrue(useFixture.appears(within: 5))
    app.bringOnScreen(useFixture, named: "use test recording")
    useFixture.tap()

    let errorText = app.staticTexts["transcribe file error"]
    XCTAssertTrue(errorText.appears(within: 20))
    XCTAssertEqual(errorText.label, "Nothing was heard in this file.")
  }

  func testEnglishUKConvertsFileTranscript() throws {
    app.launchArguments = [
      "-AppleLanguages", "(en-GB)",
      "-simulatorSpeech", "The organization analyzed favorite color at the center.",
      "-simulatorAudioFixture", "sample",
    ]
    reopen(app)
    app.launchArguments = []

    let more = app.buttons["More"]
    XCTAssertTrue(more.appears(within: 10))
    more.tap()

    let transcribeButton = app.buttons["Transcribe a file"]
    XCTAssertTrue(transcribeButton.appears(within: 5))
    transcribeButton.tap()

    let useFixture = app.buttons["use test recording"]
    XCTAssertTrue(useFixture.appears(within: 5))
    app.bringOnScreen(useFixture, named: "use test recording")
    useFixture.tap()

    let transcript = app.staticTexts["transcribed file text"]
    XCTAssertTrue(transcript.appears(within: 20))
    XCTAssertEqual(
      transcript.label,
      "The organisation analysed favourite colour at the centre."
    )
  }

  private func runTranscribeFileFlow(
    darkMode: Bool,
    contentSize: String?,
    modePrefix: String
  ) throws {
    var args = [
      "-simulatorSpeech", "Hello from a file. It exports clean subtitles.",
      "-simulatorAudioFixture", "sample",
    ]
    if let contentSize {
      args += ["-UIPreferredContentSizeCategoryName", contentSize]
    }
    app.launchArguments = args
    reopen(app)
    app.launchArguments = contentSize.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []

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
      app.openTab("Settings")
      let picker = app.segmentedControls["Appearance"]
      XCTAssertTrue(picker.appears(within: 10))
      app.bringOnScreen(picker, named: "Appearance")
      picker.buttons["Dark"].tap()
      XCTAssertTrue(picker.buttons["Dark"].isSelected)
      app.openTab("Home")
    }

    let more = app.buttons["More"]
    XCTAssertTrue(more.appears(within: 10))
    more.tap()

    let transcribeButton = app.buttons["Transcribe a file"]
    XCTAssertTrue(transcribeButton.appears(within: 5))
    transcribeButton.tap()

    XCTAssertTrue(app.navigationBars["Transcribe a file"].appears(within: 10))
    XCTAssertTrue(app.buttons["choose audio or video"].appears(within: 5))
    capture("\(devicePrefix)\(modePrefix)01-transcribe-file-choose")
    if contentSize == nil {
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    let useFixture = app.buttons["use test recording"]
    XCTAssertTrue(useFixture.appears(within: 5))
    app.bringOnScreen(useFixture, named: "use test recording")
    useFixture.tap()

    let transcript = app.staticTexts["transcribed file text"]
    XCTAssertTrue(transcript.appears(within: 20))
    XCTAssertEqual(transcript.label, "Hello from a file. It exports clean subtitles.")
    capture("\(devicePrefix)\(modePrefix)02-transcribe-file-result")
    if contentSize == nil {
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }

    let copyButton = app.buttons["copy file transcript"]
    app.bringOnScreen(copyButton, named: "copy file transcript")
    copyButton.tap()
    XCTAssertTrue(app.buttons["Copied"].appears(within: 5))

    let exportSRT = app.buttons["export srt"]
    app.bringOnScreen(exportSRT, named: "export srt")
    exportSRT.tap()
    dismissExporterIfShown()

    let exportVTT = app.buttons["export webvtt"]
    app.bringOnScreen(exportVTT, named: "export webvtt")
    exportVTT.tap()
    dismissExporterIfShown()
  }

  private func dismissExporterIfShown() {
    let dismiss = app.buttons.matching(
      NSPredicate(format: "label IN %@", ["Cancel", "Close"])
    ).firstMatch
    XCTAssertTrue(dismiss.appears(within: 6), "Subtitle export sheet did not appear")
    dismiss.tap()
    XCTAssertTrue(dismiss.waitForNonExistence(timeout: 5))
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
