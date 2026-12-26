import XCTest

/// Generates the eight Direction B App Store screenshots (`store/README.md`) inside an external
/// artifact directory supplied via `ENVIOUSWISPR_PICTURES_DIR`. Kept in its own scheme so
/// GitHub CI app tests neither compile nor run it.
@MainActor final class AppStorePictures: XCTestCase {
  private let app = XCUIApplication()
  private let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
  private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
  private let messages = XCUIApplication(bundleIdentifier: "com.apple.MobileSMS")

  private var outputDirectory: String {
    ProcessInfo.processInfo.environment["ENVIOUSWISPR_PICTURES_DIR"] ?? ""
  }
  private var modelServer: String? {
    let raw = ProcessInfo.processInfo.environment["ENVIOUSWISPR_MODEL_SERVER"]
    return raw?.isEmpty == true ? nil : raw
  }

  private static let dictionaryEntries: [(word: String, heardAs: String?)] = [
    ("Priya Nair", "Pria"),
    ("Mateo Alvarez", "Matteo"),
    ("Siobhan Kelly", "Shavon"),
    ("Kenji Sato", nil),
    ("EnviousWispr", "envious whisper"),
  ]

  /// Real EG-1 utterance with "um" and "thursday, no, friday" so Picture 2 shows authentic polish.
  private static let eg1Utterance =
    "um can you tell priya the demo moves to thursday, no friday at three please uh bring the printed notes"

  private static let historySeedUtterances = [
    "Tell Mateo Alvarez we moved the walk to 4:30 pm by the park.",
    "Check with Priya before sending the lunch order.",
    "Siobhan Kelly confirmed the table for six at 7:30 pm.",
    "Send Priya Nair the updated floor plan before tomorrow morning.",
  ]

  private static let listeningPageUtterance =
    "Remind Kenji Sato about the keys."

  private static let lockScreenUtterance =
    "Pick up the parcel on the way back."

  private static let messagesSeedUtterance =
    "Traffic is bad on the bridge."

  private static let messagesComposeUtterance =
    "Um, running ten minutes late. Go ahead and order. I will have the green curry."

  private static let waitingInsertUtterance =
    "We moved dinner to seven at the corner cafe."

  private static let darkBubbleUtterance =
    "Seven. Kenji is coming too."

  override func setUpWithError() throws {
    continueAfterFailure = false
    let dir = outputDirectory
    try XCTSkipUnless(
      !dir.isEmpty,
      "Runs only through scripts/app-store-pictures.sh with ENVIOUSWISPR_PICTURES_DIR set.")
  }

  /// Phase 1 (light): onboarding, #07 Dictionary, #02 real EG-1, and seeding History before timestamp spread.
  func testLight01SetupAndSeed() {
    completeOnboarding()
    setupDictionaryAndCapture07()
    setupEG1AndCapture02()
    seedHistory()
  }

  /// Phase 2 (light): #08 History search, #04 voice, #05 lit Lock Screen, #01 and #06 Messages.
  func testLight02HistoryAndRemaining() {
    capture08HistorySearch()
    capture04VoiceStaysAnd05LockScreen()
    runMessagesAndCapture01And06()
  }

  /// Captures #3 (dark mode Messages typing with three live word suggestions).
  func testDarkPictures() {
    launchEnviousWispr(extraArgs: [
      "-firstRun", "finished",
      "-simulatorSpeech", Self.darkBubbleUtterance,
    ])
    openMessagesThread(matching: ["564-8583"])
    if messages.buttons["Dismiss"].exists { messages.buttons["Dismiss"].tap() }

    dictateAndTrySendInMessages(holdSeconds: 1.0)
    tapKeys(
      [
        "A", "t", "Space", "t", "h", "e", "Space", "c", "o", "r", "n", "e", "r", "Space", "b", "y",
        "Space", "t", "h", "e", "Space", "l", "i", "b", "r",
      ], in: messages)
    Thread.sleep(forTimeInterval: 0.6)
    if !messages.buttons["library"].firstMatch.exists {
      let delCandidates = [
        messages.keys["Delete"].firstMatch,
        messages.keys["delete"].firstMatch,
        messages.buttons["Delete"].firstMatch,
        messages.buttons["delete"].firstMatch,
      ]
      let del = delCandidates.first(where: { $0.exists })
      XCTAssertNotNil(del, "Delete key not found\n\(messages.debugDescription)")
      if let del {
        for _ in 0..<25 { del.tap() }
      }
      tapKeys(
        [
          "S", "e", "e", "Space", "y", "o", "u", "Space", "b", "o", "t", "h", "Space", "t", "o",
          "m",
        ], in: messages)
      Thread.sleep(forTimeInterval: 0.6)
      if !messages.buttons["tomorrow"].firstMatch.exists {
        XCTFail(
          "Neither 'library' nor 'tomorrow' offered for #03\n\(messages.debugDescription)")
      }
    }
    saveScreenshot(named: "03-full-keyboard")
  }

  // MARK: - Flows

  private func completeOnboarding() {
    app.resetAuthorizationStatus(for: .microphone)
    app.launchArguments = ["-simulatorFirstRun", "pending"]
    reopen(app, showingFirstRun: true)
    app.launchArguments = []
    allowMicrophone()
    turnOnKeyboardInSettings()
    let after = app.staticTexts.matching(
      NSPredicate(
        format: "label IN %@", ["Now open it here.", "Tap the microphone and say something."])
    ).firstMatch
    XCTAssertTrue(after.appears(within: 20))
    let practice = app.descendants(matching: .any)["practice"].firstMatch
    openEnviousWisprKeyboard(on: practice, in: app)
    let skip = app.buttons["Not now"]
    if skip.appears(within: 5) { skip.tap() }
    XCTAssertTrue(app.scrollViews.buttons["Dictate"].appears(within: 15))
  }

  private func setupDictionaryAndCapture07() {
    launchEnviousWispr(extraArgs: ["-firstRun", "finished"])
    app.openDictionary()
    for entry in Self.dictionaryEntries {
      app.addToDictionary(entry.word)
      if let heardAs = entry.heardAs {
        app.changeInDictionary(entry.word, heardAs: heardAs)
      }
    }
    app.backToStart()
    app.openDictionary()
    Thread.sleep(forTimeInterval: 0.5)
    saveScreenshot(named: "07-dictionary")
    app.backToStart()
  }

  /// Downloads real cached EG-1, dictates once in the app, and captures the EG-1 detail view (#2).
  private func setupEG1AndCapture02() {
    var args = ["-firstRun", "finished", "-simulatorSpeech", Self.eg1Utterance]
    if let modelServer { args += ["-modelServer", modelServer] }
    launchEnviousWispr(extraArgs: args)
    app.openAIPolish()
    let download = app.buttons["Download"].firstMatch
    if download.appears(within: 5) {
      app.bringOnScreen(download, named: "Download")
      download.tap()
    }
    XCTAssertTrue(app.staticTexts["EG-1 is on and sends nothing."].appears(within: 60))
    app.backToStart()

    app.startDictating()
    Thread.sleep(forTimeInterval: 1.4)
    app.buttons["Finish"].tap()
    let done = app.buttons["Done"]
    XCTAssertTrue(done.appears(within: 30))
    done.tap()

    app.openPage("History")
    XCTAssertTrue(app.navigationBars["History"].appears(within: 10))
    let firstRow = app.cells.buttons.firstMatch
    XCTAssertTrue(firstRow.appears(within: 10))
    firstRow.tap()
    XCTAssertTrue(app.staticTexts["What was heard"].appears(within: 10))
    Thread.sleep(forTimeInterval: 0.4)
    saveScreenshot(named: "02-polished-eg1")
    app.backToStart()
  }

  private func seedHistory() {
    var args = [
      "-firstRun", "finished",
      "-simulatorSpeech", Self.historySeedUtterances.joined(separator: "|||"),
    ]
    if let modelServer { args += ["-modelServer", modelServer] }
    launchEnviousWispr(extraArgs: args)

    app.openPage("Typing")
    let practice = app.descendants(matching: .any)["practice"].firstMatch
    openEnviousWisprKeyboard(on: practice, in: app)
    if app.buttons["Dismiss"].exists { app.buttons["Dismiss"].tap() }
    for _ in Self.historySeedUtterances {
      dictateWithKeyboard(in: app, holdSeconds: 1.0)
    }
    Thread.sleep(forTimeInterval: 0.8)
    leaveToHomeScreen()
    app.terminate()
  }

  private func capture08HistorySearch() {
    var args = ["-firstRun", "finished"]
    if let modelServer { args += ["-modelServer", modelServer] }
    launchEnviousWispr(extraArgs: args)

    app.openPage("History")
    XCTAssertTrue(app.navigationBars["History"].appears(within: 10))
    let seededRow = app.staticTexts.matching(
      NSPredicate(format: "label CONTAINS %@", "Mateo Alvarez")
    ).firstMatch
    XCTAssertTrue(seededRow.appears(within: 10), "Expected seeded keyboard rows in History")

    let search = app.searchFields.firstMatch
    XCTAssertTrue(search.appears(within: 5))
    search.tap()
    var activeSearch = search
    if openEnviousWisprKeyboard(on: activeSearch, in: app) {
      // Reopen our app with EnviousWispr already chosen so iOS drops its 17 pt globe-switch band.
      launchEnviousWispr(extraArgs: args)
      app.openPage("History")
      XCTAssertTrue(app.navigationBars["History"].appears(within: 10))
      activeSearch = app.searchFields.firstMatch
      XCTAssertTrue(activeSearch.appears(within: 5))
      activeSearch.tap()
      _ = openEnviousWisprKeyboard(on: activeSearch, in: app)
    }
    activeSearch.typeText("Priya")
    let matchedPriya = app.staticTexts.matching(
      NSPredicate(format: "label CONTAINS %@", "Check with Priya")
    ).firstMatch
    XCTAssertTrue(matchedPriya.appears(within: 5))
    Thread.sleep(forTimeInterval: 0.5)
    saveScreenshot(named: "08-history")
  }

  private func capture04VoiceStaysAnd05LockScreen() {
    let script = [Self.listeningPageUtterance, Self.lockScreenUtterance].joined(separator: "|||")
    var args = [
      "-firstRun", "finished",
      "-simulatorVoice", "YES",
      "-simulatorSpeech", script,
    ]
    if let modelServer { args += ["-modelServer", modelServer] }
    launchEnviousWispr(extraArgs: args)

    // #04: App Listening view with open rainbow lips driven by synthetic voice PCM.
    app.startDictating()
    Thread.sleep(forTimeInterval: 1.3)
    saveScreenshot(named: "04-voice-stays")
    app.buttons["Cancel"].tap()
    XCTAssertTrue(app.scrollViews.buttons["Dictate"].appears(within: 10))

    // #05: Answer Live Activities permission first, wake wallpaper cleanly, and capture Listening + Stop.
    app.startDictating()
    Thread.sleep(forTimeInterval: 0.8)
    lockSimulatorScreen()
    let allowLabels = NSPredicate(format: "label IN %@", ["Allow", "Always Allow"])
    let allow = springboard.buttons.matching(allowLabels).firstMatch
    if allow.waitForExistence(timeout: 2.5) {
      allow.tap()
      // Re-lock cleanly so permission dismissal animations settle before the screenshot.
      unlockSimulatorScreen()
      app.activate()
      Thread.sleep(forTimeInterval: 0.4)
      lockSimulatorScreen()
    }
    // Wake AOD Lock Screen so the lit wallpaper shows behind the clock and Live Activity.
    springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
    XCTAssertTrue(springboard.buttons["Stop"].firstMatch.appears(within: 10))
    Thread.sleep(forTimeInterval: 1.0)
    saveScreenshot(named: "05-lock-screen")
    unlockSimulatorScreen()
    app.activate()
    if app.buttons["Cancel"].appears(within: 5) {
      app.buttons["Cancel"].tap()
    }
    XCTAssertTrue(app.scrollViews.buttons["Dictate"].appears(within: 10))
  }

  private func runMessagesAndCapture01And06() {
    let script = [
      Self.messagesSeedUtterance,
      Self.messagesComposeUtterance,
    ].joined(separator: "|||")
    var args = ["-firstRun", "finished", "-simulatorSpeech", script]
    if let modelServer { args += ["-modelServer", modelServer] }
    launchEnviousWispr(extraArgs: args)

    openMessagesThread(matching: ["564-8583"])
    if messages.buttons["Dismiss"].exists { messages.buttons["Dismiss"].tap() }

    // Put a dictated sent bubble above, then dictate finished text and start Listening (#01).
    dictateAndTrySendInMessages(holdSeconds: 1.0)
    dictateWithKeyboard(in: messages, holdSeconds: 1.0)
    let mic = messages.buttons["Start dictation"]
    XCTAssertTrue(mic.appears(within: 10))
    mic.tap()
    XCTAssertTrue(messages.staticTexts["Listening"].appears(within: 15))
    Thread.sleep(forTimeInterval: 0.8)
    saveScreenshot(named: "01-speak-where-you-type")
    if messages.buttons["Cancel dictation"].exists { messages.buttons["Cancel dictation"].tap() }
    tapSendInMessages()

    // Picture #06 last & isolated so #124 changes stay inside capture06WaitingInsert().
    capture06WaitingInsert()
  }

  /// Isolated flow for Picture #06 ("Switch apps. Your words wait"). Ready to adapt for #124.
  private func capture06WaitingInsert() {
    var args = ["-firstRun", "finished", "-simulatorSpeech", Self.waitingInsertUtterance]
    if let modelServer { args += ["-modelServer", modelServer] }
    launchEnviousWispr(extraArgs: args)

    app.startDictating()
    Thread.sleep(forTimeInterval: 1.0)
    app.buttons["Finish"].tap()
    let done = app.buttons["Done"]
    XCTAssertTrue(done.appears(within: 20))
    done.tap()

    openMessagesThread(matching: ["564-8583"])
    XCTAssertTrue(messages.buttons["Insert"].appears(within: 15))
    let paste = messages.descendants(matching: .any).matching(
      NSPredicate(format: "label == 'Paste'")
    ).firstMatch
    if paste.exists {
      messages.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.45)).tap()
      Thread.sleep(forTimeInterval: 0.3)
    }
    Thread.sleep(forTimeInterval: 2.5)
    saveScreenshot(named: "06-words-wait")
    if messages.buttons["Dismiss"].exists { messages.buttons["Dismiss"].tap() }
  }

  // MARK: - Helpers

  private func launchEnviousWispr(extraArgs: [String]) {
    leaveToHomeScreen()
    app.terminate()
    app.launchArguments = extraArgs
    app.launch()
    app.launchArguments = []
  }

  private func leaveToHomeScreen() {
    XCUIDevice.shared.press(.home)
    Thread.sleep(forTimeInterval: 0.6)
  }

  private func lockSimulatorScreen() {
    XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
    Thread.sleep(forTimeInterval: 1.0)
    XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
    Thread.sleep(forTimeInterval: 1.0)
  }

  private func unlockSimulatorScreen() {
    XCUIDevice.shared.press(.home)
    Thread.sleep(forTimeInterval: 0.6)
    XCUIDevice.shared.press(.home)
    Thread.sleep(forTimeInterval: 0.8)
  }

  private func saveScreenshot(named name: String) {
    let url = URL(fileURLWithPath: outputDirectory).appendingPathComponent("\(name).png")
    let data = XCUIScreen.main.screenshot().pngRepresentation
    do {
      try data.write(to: url, options: .atomic)
    } catch {
      XCTFail("Failed to write screenshot \(name): \(error)")
    }
  }

  private func allowMicrophone() {
    let next = app.buttons["Continue"]
    guard next.appears(within: 10) else { return }
    next.tap()
    let grant = springboard.alerts.buttons["Allow"].firstMatch
    XCTAssertTrue(grant.waitForExistence(timeout: 10))
    grant.tap()
  }

  private func turnOnKeyboardInSettings() {
    XCTAssertTrue(app.staticTexts["Turn on the keyboard."].appears(within: 20))
    let row = settings.buttons["Keyboards"]
    for _ in 0..<3 {
      app.activate()
      let back = app.buttons["EnviousWispr is not in the list"]
      if back.appears(within: 2) { back.tap() }
      app.buttons["Open Settings"].firstMatch.tap()
      if row.appears(within: 20) { break }
    }
    XCTAssertTrue(row.exists, "Settings Keyboards row not found")
    row.tap()
    let keyboard = settings.switches["EnviousWispr"]
    XCTAssertTrue(keyboard.appears(within: 10))
    let access = settings.switches["Allow Full Access"]
    for _ in 0..<3 {
      if keyboard.isOff { keyboard.flip() }
      if access.appears(within: 15) { break }
    }
    XCTAssertTrue(access.exists, "Allow Full Access toggle not found")
    if access.isOff {
      access.flip()
      let allow = settings.alerts.buttons["Allow"].firstMatch
      XCTAssertTrue(allow.waitForExistence(timeout: 10))
      allow.tap()
    }
    let deadline = Date.now + 15
    while access.isOff && Date.now < deadline {
      Thread.sleep(forTimeInterval: 0.2)
    }
    XCTAssertFalse(access.isOff, "Full Access stayed off")
    settings.terminate()
    reopen(app, showingFirstRun: true)
  }

  @discardableResult
  private func openEnviousWisprKeyboard(
    on field: XCUIElement, in targetApp: XCUIApplication
  ) -> Bool {
    let next = targetApp.buttons["Next keyboard"]
    let dictation = targetApp.buttons["Start dictation"]
    let either = targetApp.buttons.matching(
      NSPredicate(format: "label IN %@", ["Next keyboard", "Start dictation"])
    ).firstMatch
    if !either.appears(within: 2) {
      field.tap()
      _ = either.appears(within: 10)
    }
    let choice = targetApp.tables.staticTexts["EnviousWispr"]
    let tip = targetApp.buttons["Continue"]
    var switched = false
    for _ in 0..<6 {
      if dictation.appears(within: 5) { break }
      if !next.appears(within: 8) { field.tap() }
      XCTAssertTrue(next.exists, "No Next keyboard key in \(targetApp.debugDescription)")
      switched = true
      next.press(forDuration: 1.5)
      if choice.appears(within: 5) {
        choice.tap()
      } else if tip.exists {
        tip.tap()
      }
    }
    XCTAssertTrue(dictation.appears(within: 15), targetApp.debugDescription)
    let readyDeadline = Date.now + 15
    while (dictation.value as? String) == "Unavailable" && Date.now < readyDeadline {
      Thread.sleep(forTimeInterval: 0.2)
    }
    return switched
  }

  private func dictateWithKeyboard(in targetApp: XCUIApplication, holdSeconds: Double) {
    let start = targetApp.buttons["Start dictation"]
    XCTAssertTrue(start.appears(within: 10))
    start.tap()
    XCTAssertTrue(targetApp.staticTexts["Listening"].appears(within: 15))
    Thread.sleep(forTimeInterval: holdSeconds)
    targetApp.buttons["Finish dictation"].tap()
    XCTAssertTrue(targetApp.buttons["Start dictation"].appears(within: 20))
  }

  private func dictateAndTrySendInMessages(holdSeconds: Double) {
    dictateWithKeyboard(in: messages, holdSeconds: holdSeconds)
    tapSendInMessages()
  }

  private func tapSendInMessages() {
    let send = messages.buttons.matching(
      NSPredicate(format: "identifier == 'sendButton' OR label == 'Send'")
    ).firstMatch
    if send.waitForExistence(timeout: 3) && send.isEnabled {
      send.tap()
      Thread.sleep(forTimeInterval: 0.8)
    }
  }

  private func openMessagesThread(matching fragments: [String]) {
    if openMessagesThreadOnce(matching: fragments) {
      // Reopen Messages with EnviousWispr already chosen so iOS drops its 17 pt globe-switch band.
      _ = openMessagesThreadOnce(matching: fragments)
    }
  }

  private func openMessagesThreadOnce(matching fragments: [String]) -> Bool {
    leaveToHomeScreen()
    messages.terminate()
    messages.launch()
    for _ in 0..<2 {
      let cont = messages.buttons["Continue"].firstMatch
      if cont.waitForExistence(timeout: 2) { cont.tap() }
      let ok = messages.buttons["OK"].firstMatch
      if ok.waitForExistence(timeout: 1) { ok.tap() }
    }
    let cancel = messages.buttons["Cancel"].firstMatch
    if cancel.exists {
      cancel.tap()
      let deleteDraft = messages.buttons["Delete Draft"].firstMatch
      if deleteDraft.waitForExistence(timeout: 2) { deleteDraft.tap() }
    }
    let predicates = fragments.map { NSPredicate(format: "label CONTAINS[c] %@", $0) }
    let thread = messages.cells.matching(
      NSCompoundPredicate(orPredicateWithSubpredicates: predicates)
    ).firstMatch
    if thread.waitForExistence(timeout: 8) {
      thread.tap()
    }
    let composeBox = messageField(in: messages)
    XCTAssertTrue(composeBox.waitForExistence(timeout: 15), messages.debugDescription)
    return openEnviousWisprKeyboard(on: composeBox, in: messages)
  }

  private func messageField(in targetApp: XCUIApplication) -> XCUIElement {
    targetApp.descendants(matching: .any).matching(
      NSPredicate(
        format: "identifier == 'messageBodyField' OR label IN %@",
        ["Text Message · SMS", "Text Message • SMS", "iMessage", "Message", "Text Message"])
    ).firstMatch
  }

  private func tapKeys(_ labels: [String], in targetApp: XCUIApplication) {
    for key in labels {
      let candidates = [key, key.lowercased(), key.uppercased()]
      var tapped = false
      for candidate in candidates {
        let element = targetApp.keys[candidate].firstMatch
        if element.exists {
          element.tap()
          tapped = true
          break
        }
      }
      XCTAssertTrue(tapped, "Keyboard key '\(key)' not found")
    }
  }
}

extension XCUIElement {
  fileprivate var isOff: Bool { value as? String == "0" }

  fileprivate func flip() {
    coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
  }
}
