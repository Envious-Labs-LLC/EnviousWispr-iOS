import XCTest

/// Verifies the Settings Appearance picker (System, Light, Dark), persistence across relaunch,
/// dark/light rendering in the app, and contrast-safe keyboard platter backdrop when pinned.
@MainActor final class AppearanceUITests: XCTestCase {
  private let app = XCUIApplication()

  private var shotsDirectory: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_M5_SHOTS_DIR"]
    return raw?.isEmpty == false ? raw : nil
  }

  private var shotPrefix: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_SHOT_PREFIX"] ?? ""
  }

  override func setUp() async throws {
    continueAfterFailure = false
    reopen(app)
  }

  func test1AppearancePickerPersistsAcrossRelaunchAndUpdatesAppAndKeyboard() throws {
    app.openTab("Settings")
    let picker = app.segmentedControls["Appearance"]
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")

    let systemButton = picker.buttons["System"]
    let lightButton = picker.buttons["Light"]
    let darkButton = picker.buttons["Dark"]
    XCTAssertTrue(systemButton.exists)
    XCTAssertTrue(lightButton.exists)
    XCTAssertTrue(darkButton.exists)
    capture("settings-system")

    try app.audit(
      for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])

    // Pin Dark and verify persistence across relaunch + dark app rendering.
    darkButton.tap()
    eventually("Dark segment is selected") { darkButton.isSelected }
    reopen(app)
    app.openTab("Settings")
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    XCTAssertTrue(darkButton.isSelected)
    capture("settings-dark")
    let darkCardSample = averageLuminance(around: picker.frame.insetBy(dx: 8, dy: 8))
    // Dark surface/card and wall must stay clearly dark (< 0.35 luminance).
    XCTAssertLessThan(darkCardSample, 0.35, "Expected dark appearance when pinned Dark")

    // Verify keyboard gets dark platter backdrop when pinned Dark.
    ensureKeyboardReadyAndOpenPractice()
    showOurKeyboardInPractice()
    capture("keyboard-pinned-dark")
    let darkKeyboardBackdrop = keyboardBackdropLuminance()
    XCTAssertLessThan(
      darkKeyboardBackdrop, 0.30,
      "Expected dark keyboard platter backdrop when pinned Dark (got \(darkKeyboardBackdrop))")

    // Pin Light and verify persistence across relaunch + light app & keyboard rendering.
    returnToSettingsFromPractice()
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    lightButton.tap()
    eventually("Light segment is selected") { lightButton.isSelected }
    reopen(app)
    app.openTab("Settings")
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    XCTAssertTrue(lightButton.isSelected)
    capture("settings-light")
    let lightCardSample = averageLuminance(around: picker.frame.insetBy(dx: 8, dy: 8))
    XCTAssertGreaterThan(lightCardSample, 0.55, "Expected light appearance when pinned Light")

    showOurKeyboardInPractice()
    capture("keyboard-pinned-light")
    let lightKeyboardBackdrop = keyboardBackdropLuminance()
    XCTAssertGreaterThan(
      lightKeyboardBackdrop, 0.55,
      "Expected light keyboard platter backdrop when pinned Light (got \(lightKeyboardBackdrop))")

    // Restore System default.
    returnToSettingsFromPractice()
    XCTAssertTrue(picker.appears(within: 10))
    app.bringOnScreen(picker, named: "Appearance")
    systemButton.tap()
    eventually("System segment is selected") { systemButton.isSelected }
  }

  private func capture(_ name: String) {
    guard let shotsDirectory else { return }
    let folder = URL(fileURLWithPath: shotsDirectory, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(shotPrefix)\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
  }

  private func returnToSettingsFromPractice() {
    let back = app.navigationBars["Typing"].buttons.element(boundBy: 0)
    if back.exists { back.tap() }
    app.openTab("Settings")
  }

  private func keyboardBackdropLuminance() -> CGFloat {
    let space = app.keys["Space"]
    XCTAssertTrue(space.appears(within: 10))
    let window = app.windows.firstMatch.frame
    // Sample just below the spacebar where the keyboard platter backdrop shows without keycaps.
    let sampleRect = CGRect(
      x: max(16, space.frame.minX),
      y: min(window.maxY - 12, space.frame.maxY + 6),
      width: max(20, min(80, space.frame.width)),
      height: 8)
    return averageLuminance(around: sampleRect)
  }

  private func averageLuminance(around pointsRect: CGRect) -> CGFloat {
    let shot = XCUIScreen.main.screenshot().image
    guard let cgImage = shot.cgImage else { return 0.5 }
    let scale = CGFloat(cgImage.width) / shot.size.width
    let pixelRect = pointsRect.applying(CGAffineTransform(scaleX: scale, y: scale))
      .intersection(CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
    guard !pixelRect.isEmpty, let cropped = cgImage.cropping(to: pixelRect) else { return 0.5 }
    let width = cropped.width
    let height = cropped.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    guard
      let context = CGContext(
        data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return 0.5 }
    context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
    var total: CGFloat = 0
    let count = max(1, width * height)
    for idx in stride(from: 0, to: bytes.count, by: 4) {
      let r = CGFloat(bytes[idx]) / 255
      let g = CGFloat(bytes[idx + 1]) / 255
      let b = CGFloat(bytes[idx + 2]) / 255
      total += 0.2126 * r + 0.7152 * g + 0.0722 * b
    }
    return total / CGFloat(count)
  }

  private func ensureKeyboardReadyAndOpenPractice() {
    app.openPage("Typing")
    let practice = app.descendants(matching: .any)["practice"]
    XCTAssertTrue(practice.appears(within: 10))
    let either = app.buttons.matching(
      NSPredicate(format: "label IN %@", ["Emoji", "Next keyboard", "Start dictation"])
    ).firstMatch
    KeyboardOpening(for: practice).open(until: either)
    if app.buttons["Start dictation"].appears(within: 2) { return }

    let next = app.buttons["Next keyboard"]
    let choice = app.tables.staticTexts["EnviousWispr"]
    if next.appears(within: 2) {
      next.press(forDuration: 1.5)
      if choice.appears(within: 3) {
        choice.tap()
        if app.buttons["Start dictation"].appears(within: 5) { return }
      }
    }

    let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    app.launchArguments = ["-simulatorFirstRun", "pending"]
    reopen(app, showingFirstRun: true)
    app.launchArguments = []
    if app.buttons["Continue"].appears(within: 5) {
      app.buttons["Continue"].tap()
      let allow = springboard.alerts.buttons["Allow"].firstMatch
      if allow.appears(within: 10) {
        // Springboard ignores taps on a system alert during its first animation frame.
        for _ in 0..<4 where allow.exists {
          allow.tap()
        }
        eventually("microphone alert dismissed") { !allow.exists }
      }
    }
    settings.terminate()
    let row = settings.buttons["Keyboards"]
    for _ in 0..<3 {
      app.activate()
      if app.buttons["Start dictation"].exists { app.buttons["Next keyboard"].firstMatch.tap() }
      if app.buttons["Not in the list?"].appears(within: 2) {
        app.buttons["Not in the list?"].tap()
      }
      let openSettings = app.buttons["Open Settings"].firstMatch
      if openSettings.appears(within: 10) {
        app.bringOnScreen(openSettings, named: "Open Settings")
        openSettings.tap()
      }
      if settings.cells.firstMatch.appears(within: 15) {
        for _ in 0..<6 where !(row.exists && row.isHittable) {
          settings.swipeUp()
        }
        if row.exists { break }
      }
    }
    XCTAssertTrue(row.exists)
    if !row.isHittable { settings.swipeUp() }
    row.tap()
    let keyboard = settings.switches["EnviousWispr"]
    XCTAssertTrue(keyboard.appears(within: 10))
    if !keyboard.isHittable { settings.swipeUp() }
    let access = settings.switches["Allow Full Access"]
    for _ in 0..<3 {
      if (keyboard.value as? String) == "0" {
        keyboard.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
      }
      if access.appears(within: 10) { break }
    }
    eventually("EnviousWispr keyboard enabled") { (keyboard.value as? String) != "0" }
    settings.terminate()
    reopen(app)
  }

  private func showOurKeyboardInPractice() {
    if !app.descendants(matching: .any)["practice"].exists {
      app.openPage("Typing")
    }
    let practice = app.descendants(matching: .any)["practice"]
    XCTAssertTrue(practice.appears(within: 10))
    let next = app.buttons["Next keyboard"]
    let dictation = app.buttons["Start dictation"]
    let either = app.buttons.matching(
      NSPredicate(format: "label IN %@", ["Next keyboard", "Start dictation"])
    ).firstMatch
    let opener = KeyboardOpening(for: practice)
    opener.open(until: either)
    let choice = app.tables.staticTexts["EnviousWispr"]
    let tip = app.buttons["Continue"]
    for _ in 0..<8 {
      if dictation.appears(within: 8) { break }
      opener.restore(until: either)
      if !next.appears(within: 8) { opener.restore(until: next) }
      XCTAssertTrue(next.exists, app.debugDescription)
      next.press(forDuration: 1.5)
      if choice.appears(within: 5) { choice.tap() } else if tip.exists { tip.tap() }
    }
    XCTAssertTrue(dictation.appears(within: 10), app.debugDescription)
    XCTAssertTrue(app.keys["Space"].appears(within: 10), app.debugDescription)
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
