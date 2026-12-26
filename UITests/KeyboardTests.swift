import XCTest

/// Sets the keyboard up through Settings, the way a person does, then types and dictates with it.
/// The Simulator has a fake microphone and no speech engine, so this proves that a
/// recording made inside the keyboard becomes text in the field, not that the words are right.
@MainActor final class KeyboardTests: XCTestCase {
  private static var isSetUp = false
  private let app = XCUIApplication()
  private let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
  private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

  private var practice: XCUIElement { app.descendants(matching: .any)["practice"] }
  private var typed: String { practice.value as? String ?? "" }
  private var isInFirstRun = false
  /// A box in another app, so that ours can record behind it.
  private var search: XCUIElement { settings.searchFields.firstMatch }
  private var searched: String { search.value as? String ?? "" }

  /// The tests that type call `showKeyboard()`. The others begin on another page of the app.
  override func setUp() async throws {
    continueAfterFailure = false
    isInFirstRun = name.contains("TheFirstTime")
    // The first run's own test starts a first run of its own, whatever ran before it, with the
    // keyboard already on in Settings or not.
    if isInFirstRun || !Self.isSetUp {
      // As on a new iPhone, up to the page after Settings.
      app.launchArguments = ["-simulatorFirstRun", "pending"]
      reopen(app, showingFirstRun: true)
      app.launchArguments = []
      allowMicrophone()
      turnOnKeyboard()
      Self.isSetUp = true
    }
    // The first run's own test goes on from there. The others start past it.
    if !isInFirstRun { reopen(app) }
  }

  /// With `setUp` it is the whole first run: microphone, Settings, our keyboard, the first words.
  func testAPersonTurnsTheKeyboardOnInSettingsAndOpensItTheFirstTime() {
    // The page after Settings. Where iOS already brings up our keyboard there, it has gone on.
    let after = app.staticTexts.matching(
      NSPredicate(
        format: "label IN %@", ["Now open it here.", "Tap the microphone and say something."])
    ).firstMatch
    XCTAssertTrue(after.appears(within: 20))
    showKeyboard()
    XCTAssertTrue(app.staticTexts["Tap the microphone and say something."].appears(within: 10))
    // With another keyboard up, the page no longer points at a microphone that is not there.
    app.buttons["Next keyboard"].firstMatch.tap()
    XCTAssertTrue(app.staticTexts["Now open it here."].appears(within: 10))
    showKeyboard()
    XCTAssertTrue(app.staticTexts["Tap the microphone and say something."].appears(within: 10))
    startListening()
    app.buttons["Finish dictation"].tap()
    XCTAssertTrue(app.staticTexts["That is all it takes."].appears(within: 20))
    XCTAssertTrue(typed.hasPrefix("Simulator recording"), typed)
    app.buttons["Done"].tap()
    XCTAssertTrue(app.scrollViews.buttons["Dictate"].appears(within: 10))

    // Someone in a meeting cannot talk, so the page with the keyboard open can be left too.
    app.launchArguments = ["-simulatorFirstRun", "practising"]
    reopen(app, showingFirstRun: true)
    app.launchArguments = []
    showKeyboard()
    XCTAssertTrue(app.staticTexts["Tap the microphone and say something."].appears(within: 10))
    app.buttons["Not now"].tap()
    XCTAssertTrue(app.scrollViews.buttons["Dictate"].appears(within: 10))
  }

  func testTypingIsCorrectedAndDictationFollowsIt() {
    XCTAssertTrue(app.scrollViews.buttons["Dictate"].appears(within: 20))
    XCTAssertFalse(app.buttons["Turn on the keyboard"].exists, "that step is done")
    showKeyboard()
    for key in ["T", "e", "h", "Space"] { app.keys[key].tap() }
    eventually("the misspelling was put right") { self.typed == "The " }
    startListening()
    let lips = lipsPlace
    eventually("the lips are beside Listening") { self.areLipsDrawn(in: lips) }
    app.buttons["Finish dictation"].tap()
    eventually("the recording's text follows the typed word") {
      self.typed.hasPrefix("The Simulator recording")
    }
    eventually("the lips leave with the message") { !self.areLipsDrawn(in: lips) }
    // The keys show the capital that the space after a sentence brings.
    app.keys["A"].tap()
    eventually("the next letter starts a new word") { self.typed.hasSuffix("seconds. A") }
  }

  /// One tap takes the last dictation back, and nothing that stood there before. The next key
  /// takes the offer away.
  func testUndoTakesTheLastDictationBack() {
    showKeyboard()
    for key in ["T", "h", "e", "Space"] { app.keys[key].tap() }
    eventually("the typed word is in") { self.typed == "The " }
    let undo = app.buttons["Undo dictation"]
    XCTAssertFalse(undo.exists)
    startListening()
    app.buttons["Finish dictation"].tap()
    eventually("the recording's text follows") { self.typed.hasPrefix("The Simulator recording") }
    XCTAssertTrue(undo.appears(within: 5))
    undo.tap()
    eventually("the field is as before") { self.typed == "The " }
    XCTAssertTrue(undo.waitForNonExistence(timeout: 5))

    startListening()
    app.buttons["Finish dictation"].tap()
    eventually("the recording's text follows") { self.typed.hasPrefix("The Simulator recording") }
    XCTAssertTrue(undo.appears(within: 5))
    app.keys["A"].tap()
    XCTAssertTrue(undo.waitForNonExistence(timeout: 5))
  }

  /// In the middle of text the dictation gets a space of its own, which goes with it.
  func testUndoInFrontOfTextLeavesTheTextAsItWas() {
    showKeyboard()
    for key in ["T", "a", "i", "l"] { app.keys[key].tap() }
    eventually("the typed word is in") { self.typed == "Tail" }
    // Held and slid left, the space bar moves the cursor, here to the start.
    let space = app.keys["Space"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    space.press(forDuration: 1, thenDragTo: space.withOffset(CGVector(dx: -180, dy: 0)))
    startListening()
    app.buttons["Finish dictation"].tap()
    eventually("the recording's text is in front") {
      self.typed.hasPrefix("Simulator recording") && self.typed.hasSuffix(" Tail")
    }
    let undo = app.buttons["Undo dictation"]
    XCTAssertTrue(undo.appears(within: 5))
    undo.tap()
    eventually("the field holds what it held") { self.typed == "Tail" }
  }

  /// The choice is made in the app and read by the keyboard's own process.
  func testWithAutocorrectOffTheWordStaysAsTyped() {
    // The other tests expect the switch on, whatever happens here.
    addTeardownBlock { @MainActor in
      self.reopen(self.app)
      self.turn("Autocorrect", on: "Typing", to: true)
    }
    turn("Autocorrect", on: "Typing", to: false)
    app.backToStart()
    showKeyboard()
    for key in ["T", "e", "h", "Space"] { app.keys[key].tap() }
    eventually("the word is as typed") { self.typed == "Teh " }
  }

  /// Switched off in the app and read by the keyboard's own process.
  func testWithCleanupOffTheWordsAreAsHeard() {
    // The other tests expect the switch on, whatever happens here.
    addTeardownBlock { @MainActor in
      self.reopen(self.app)
      self.turn("Clean up my words", on: "Cleanup and AI polish", to: true)
    }
    turn("Clean up my words", on: "Cleanup and AI polish", to: false)
    app.backToStart()
    showKeyboard()
    startListening()
    app.buttons["Finish dictation"].tap()
    eventually("the filler stays") { self.typed.hasPrefix("Um, simulator recording") }
  }

  private func turn(_ name: String, on page: String, to on: Bool) {
    app.openPage(page)
    let toggle = app.switches[name]
    // At the foot of a long page, where the list may not have made the row yet.
    for _ in 0..<4 where !toggle.appears(within: 3) { app.swipeUp() }
    XCTAssertTrue(toggle.appears(within: 10))
    let wanted = on ? "1" : "0"
    // A tap on the row's middle leaves a SwiftUI switch as it is.
    if toggle.value as? String != wanted { toggle.switches.firstMatch.tap() }
    eventually("the switch is \(on ? "on" : "off")") { toggle.value as? String == wanted }
  }

  /// The card under Dictate on the first page.
  func testTheFirstPageOffersEG1UntilItIsRefusedOrUsed() {
    let offered = ["-standInModel", "YES"]
    let new = offered + ["-standInReset", "YES"]
    addTeardownBlock { @MainActor in
      // Nothing chosen and nothing downloaded for the next test.
      self.app.launchArguments = new
      self.reopen(self.app)
      self.app.launchArguments = []
    }
    // With the keyboard done, the card is the first one on the page.
    showKeyboard()
    app.launchArguments = new
    reopen(app)
    let refuse = app.scrollViews.buttons["Not now"]
    XCTAssertTrue(refuse.appears(within: 20))
    refuse.tap()
    XCTAssertTrue(refuse.waitForNonExistence(timeout: 5))
    app.launchArguments = offered
    reopen(app)
    XCTAssertTrue(app.scrollViews.buttons["Dictate"].appears(within: 20))
    // Not `appears`: a card that came back late would still be seen.
    XCTAssertFalse(refuse.waitForExistence(timeout: 3))

    app.launchArguments = new
    reopen(app)
    let download = app.scrollViews.buttons["Download"]
    XCTAssertTrue(download.appears(within: 20))
    while !download.isHittable { app.swipeUp() }
    download.tap()
    let ready = app.staticTexts["EG-1 is ready. Tap Dictate above."]
    XCTAssertTrue(ready.appears(within: 30))
    app.swipeDown()
    app.scrollViews.buttons["Dictate"].tap()
    app.buttons["Finish"].tap()
    let words = app.staticTexts["dictated words"]
    eventually("EG-1 polished them") { words.exists && words.label.hasPrefix("EG-1 heard: ") }
    app.buttons["Done"].tap()
    XCTAssertTrue(ready.waitForNonExistence(timeout: 5))
  }

  /// Typed, and said: the word is also heard as what the Simulator always hears.
  func testWordsFromTheDictionaryAreSpelledTheirWay() {
    // Whatever happens here, the other tests expect to hear their words as they are.
    addTeardownBlock { @MainActor in
      self.reopen(self.app)
      self.app.openDictionary()
      self.app.deleteFromDictionary("SimCorder")
    }
    app.openDictionary()
    app.addToDictionary("SimCorder")
    app.changeInDictionary("SimCorder", heardAs: "simulator recording")
    app.backToStart()
    showKeyboard()
    for key in "Simcorder".map(String.init) + ["Space"] { app.keys[key].tap() }
    eventually("the typed word has its capitals") { self.typed == "SimCorder " }
    startListening()
    app.buttons["Finish dictation"].tap()
    eventually("so has the spoken one") { self.typed.hasPrefix("SimCorder SimCorder, ") }
  }

  func testWhatWasTypedIsInTheHistoryUntilItIsDeleted() {
    showKeyboard()
    // One to delete from its page, one by swiping, and one for "Delete all".
    var words = ""
    for _ in 0..<3 {
      let before = typed
      startListening()
      app.buttons["Finish dictation"].tap()
      eventually("the recording's text is in the field") {
        self.typed.count > before.count && self.typed.hasSuffix("seconds.")
      }
      words = String(typed.dropFirst(before.count)).trimmingCharacters(in: .whitespaces)
    }
    XCTAssertTrue(words.hasPrefix("Simulator recording"))
    reopen(app)
    app.openPage("History")
    // The day above it is a cell too.
    let newest = app.cells.buttons.firstMatch
    XCTAssertTrue(newest.appears(within: 10))
    var row = newest.label
    var count = rows(reading: row)
    newest.tap()
    XCTAssertTrue(app.buttons["Copy"].appears(within: 5))
    XCTAssertEqual(app.staticTexts["words"].label, words)

    // Deleting asks first, and putting the question away keeps the dictation.
    let question = app.sheets["Delete this dictation from this iPhone?"]
    app.buttons["Delete"].tap()
    XCTAssertTrue(question.appears(within: 5))
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()
    XCTAssertTrue(question.waitForNonExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["words"].label, words)
    app.buttons["Delete"].tap()
    XCTAssertTrue(question.appears(within: 5))
    question.buttons["Delete"].tap()
    eventually("it is gone from the list") {
      self.app.navigationBars["History"].exists && self.rows(reading: row) == count - 1
    }

    // So does a swipe in the list.
    row = newest.label
    count = rows(reading: row)
    newest.swipeLeft()
    app.buttons["Delete"].tap()
    XCTAssertTrue(question.appears(within: 5))
    XCTAssertEqual(rows(reading: row), count)
    question.buttons["Delete"].tap()
    eventually("the swiped one is gone") { self.rows(reading: row) == count - 1 }

    app.buttons["Delete all"].tap()
    let everything = app.sheets["Delete everything you dictated from this iPhone?"]
    XCTAssertTrue(everything.appears(within: 5))
    everything.buttons["Delete all"].tap()
    XCTAssertTrue(app.staticTexts["Nothing dictated yet"].appears(within: 10))
  }

  func testHoldingTheMicrophoneTypesWhenTheFingerLifts() {
    showKeyboard()
    app.buttons["Start dictation"].press(forDuration: 6)
    eventually("the recording's text is in the field") {
      self.typed.hasPrefix("Simulator recording")
    }
  }

  /// With a key no company knows, and with no network either, the words arrive as they were.
  func testTheWordsAreTypedWhenAIPolishFails() {
    app.openAIPolish()
    app.turnOnAIPolish(key: "not-a-real-key")
    app.backToStart()
    showKeyboard()
    // Words an earlier dictation left to insert would be said in place of what this one says.
    turnDownWaitingWords(in: app)
    let before = typed
    startListening()
    app.buttons["Finish dictation"].tap()
    eventually("the recording's text is in the field") {
      self.typed.contains("Simulator recording")
    }
    XCTAssertTrue(app.polishStatus("Typed without AI polish.").appears(within: 5))
    // The message covers Undo. Putting it away is not typing, so Undo is there after it.
    app.buttons["Dismiss"].tap()
    XCTAssertTrue(app.buttons["Undo dictation"].appears(within: 5))
    app.buttons["Undo dictation"].tap()
    eventually("the field is as before") { self.typed == before }
    reopen(app)
    app.openAIPolish()
    app.turnOffAIPolish()
  }

  /// As with the Action button: the app listens while the keyboard is on screen.
  func testWordsDictatedInTheAppAreOfferedInTheKeyboard() {
    showKeyboard()
    let insert = app.buttons["Insert"]
    turnDownWaitingWords(in: app)
    let status = app.staticTexts["dictation status"]
    // The button is on the first page. iOS has a hidden key of the same name.
    app.backToStart()
    app.scrollViews.buttons["Dictate"].tap()
    eventually("the app is listening") { status.exists && status.label == "Listening" }
    app.buttons["Finish"].tap()
    eventually("the words are copied") {
      status.exists && status.label == "Copied to the clipboard."
    }
    XCTAssertTrue(app.staticTexts["dictated words"].label.hasPrefix("Simulator recording"))
    app.buttons["Done"].tap()
    showKeyboard()
    XCTAssertTrue(insert.appears(within: 5))
    insert.tap()
    eventually("the words are in the field") { self.typed.hasPrefix("Simulator recording") }
  }

  /// The app's words are on the clipboard and in the history. Once a newer dictation is typed,
  /// they no longer stand in front of it, also after the next key.
  func testANewDictationTakesTheAppsOlderWordsOffTheStrip() {
    showKeyboard()
    turnDownWaitingWords(in: app)
    let status = app.staticTexts["dictation status"]
    // As in the test above: the button is on the first page.
    app.backToStart()
    app.scrollViews.buttons["Dictate"].tap()
    eventually("the app is listening") { status.exists && status.label == "Listening" }
    app.buttons["Finish"].tap()
    eventually("the words are copied") {
      status.exists && status.label == "Copied to the clipboard."
    }
    app.buttons["Done"].tap()
    showKeyboard()
    let insert = app.buttons["Insert"]
    XCTAssertTrue(insert.appears(within: 5))
    startListening()
    app.buttons["Finish dictation"].tap()
    let undo = app.buttons["Undo dictation"]
    XCTAssertTrue(undo.appears(within: 15))
    XCTAssertFalse(insert.exists)
    app.keys["A"].tap()
    XCTAssertTrue(undo.waitForNonExistence(timeout: 5))
    XCTAssertFalse(insert.exists)
  }

  /// Added in the app, switched above the keys while speaking, and used by the app as well.
  func testSwitchingLanguagesAboveTheKeys() {
    addTeardownBlock { @MainActor in
      // The tests share one iPhone, and the others speak English.
      let app = XCUIApplication()
      self.reopen(app)
      app.openLanguages()
      app.removeLanguage("Spanish (Spain)")
    }
    app.openLanguages()
    app.pickLanguage("Spanish (Spain)")
    XCTAssertTrue(app.navigationBars["Speech language"].appears(within: 20))
    app.backToStart()
    showKeyboard()

    startListening()
    app.buttons["Language: Spanish"].tap()
    XCTAssertTrue(app.buttons["Language: English"].appears(within: 5))
    app.buttons["Finish dictation"].tap()
    eventually("it was heard in English") { self.typed.hasPrefix("Simulator recording, ") }
    app.backToStart()
    eventually("the app follows what was chosen on the keyboard") {
      self.app.buttons["Speech language"].label.contains("English")
    }
    showKeyboard()
    startListening()
    app.buttons["Language: English"].tap()
    XCTAssertTrue(app.buttons["Language: Spanish"].appears(within: 5))
    app.buttons["Finish dictation"].tap()
    eventually("and then in Spanish") { self.typed.contains("Simulator recording in Spanish") }

    reopen(app)
    app.scrollViews.buttons["Dictate"].tap()
    XCTAssertTrue(app.buttons["Language: Spanish"].appears(within: 15))
    app.buttons["Finish"].tap()
    let words = app.staticTexts["dictated words"]
    eventually("the app hears Spanish too") {
      words.exists && words.label.hasPrefix("Simulator recording in Spanish")
    }
    app.buttons["Done"].tap()
    // So that they are not waiting for the next test.
    showKeyboard()
    app.buttons["Insert"].tap()
    eventually("the words are in the field") { self.typed.contains("in Spanish") }
  }

  func testTurningTheIPhoneKeepsTheDictation() {
    addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
    // In the keyboard it goes on listening, and the words are typed sideways.
    showKeyboard()
    turnDownWaitingWords(in: app)
    let insert = app.buttons["Insert"]
    startListening()
    turn(.landscapeLeft)
    XCTAssertTrue(app.staticTexts["Listening"].appears(within: 10))
    app.buttons["Finish dictation"].tap()
    eventually("the recording's text is in the field") {
      self.typed.hasPrefix("Simulator recording")
    }

    // In the app the words and what to tap stay on screen.
    turn(.portrait)
    reopen(app)
    app.scrollViews.buttons["Dictate"].tap()
    let status = app.staticTexts["dictation status"]
    eventually("the app is listening") { status.exists && status.label == "Listening" }
    let finish = app.buttons["Finish"]
    turn(.landscapeLeft)
    eventually("it still listens") { self.isOnScreen(status) && self.isOnScreen(finish) }
    finish.tap()
    let words = app.staticTexts["dictated words"]
    let done = app.buttons["Done"]
    eventually("the words are on screen") { self.isOnScreen(words) && self.isOnScreen(done) }
    turn(.portrait)
    eventually("the words stay on screen") { self.isOnScreen(words) }
    done.tap()

    // Or they wait in the keyboard for the next test.
    showKeyboard()
    insert.tap()
    eventually("the words are in the field") { self.typed.hasPrefix("Simulator recording") }
  }

  func testCancellingTypesNothing() {
    showKeyboard()
    startListening()
    app.buttons["Cancel dictation"].tap()
    // Not `appears`: the second also gives wrong words time to show, before the checks for none.
    XCTAssertTrue(app.buttons["Start dictation"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.staticTexts["Listening"].exists)
    XCTAssertFalse(typed.contains("Simulator recording"))
  }

  func testLeavingMidSentenceKeepsTheWordsBehindInsert() {
    showKeyboard()
    let insert = app.buttons["Insert"]
    // Words that an earlier test left would pass for the ones below.
    turnDownWaitingWords(in: app)
    startListening()
    leaveAndComeBack()
    // Not `appears`: the second also gives wrong words time to show, before the check for none.
    XCTAssertTrue(insert.waitForExistence(timeout: 5))
    XCTAssertFalse(typed.contains("Simulator recording"))
    // The strip says which words Insert types. Words as long as these leave the lips no room.
    let strip = app.staticTexts["status"]
    eventually("the strip says the words that wait") {
      strip.exists && strip.label.contains("Simulator recording")
    }
    let before = typed
    insert.tap()
    eventually("the kept words are in the field") { self.typed.contains("Simulator recording") }
    // Words that Insert typed can be taken back too.
    app.buttons["Undo dictation"].tap()
    eventually("the field is as before") { self.typed == before }
  }

  func testClosingTheAppEndsTheRecordingAndKeepsTheWords() {
    showKeyboard()
    startListening()
    reopen(app)
    showKeyboard()
    // Watched for a while, so that a recording that came back late would still be seen.
    XCTAssertFalse(app.staticTexts["Listening"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["Finish dictation"].exists)
    // A keyboard that iOS closed with its app leaves its recording to the next one, which waits
    // ten seconds to be sure.
    let insert = app.buttons["Insert"]
    XCTAssertTrue(insert.appears(within: 30))
    insert.tap()
    eventually("the kept words are in the field") { self.typed.contains("Simulator recording") }
  }

  /// The Action button can start a dictation while the keyboard is up. Its microphone key then
  /// finishes that one, and its cross throws it away.
  func testTheKeyboardEndsADictationTheAppRecords() {
    showKeyboard()
    openAnotherApp(recordingAfter: 25)
    let finish = settings.buttons["Finish dictation"]
    XCTAssertTrue(finish.appears(within: 40))
    // The key follows the app's record at once. The strip waits for iOS to say which box is open.
    XCTAssertTrue(settings.buttons["Cancel dictation"].appears(within: 10))
    finish.tap()
    eventually("the app's words are in the box") { self.searched.contains("Simulator recording") }

    openAnotherApp(recordingAfter: 25)
    let cancel = settings.buttons["Cancel dictation"]
    XCTAssertTrue(cancel.appears(within: 40))
    cancel.tap()
    XCTAssertTrue(settings.buttons["Start dictation"].appears(within: 10))
    // Not `appears`: the seconds also give wrong words time to show, before the check for none.
    XCTAssertFalse(settings.buttons["Insert"].waitForExistence(timeout: 3))
    XCTAssertFalse(searched.contains("Simulator recording"))
  }

  /// The Action button while the keyboard records finishes that recording, and starts none.
  func testADictationStartedOutsideFinishesTheKeyboardsOwn() {
    showKeyboard()
    openAnotherApp(recordingAfter: 25)
    settings.buttons["Start dictation"].tap()
    XCTAssertTrue(settings.staticTexts["Listening"].waitForExistence(timeout: 15))
    XCTAssertTrue(settings.buttons["Start dictation"].appears(within: 40))
    eventually("the keyboard's words are in the box") {
      self.searched.contains("Simulator recording")
    }
    // A recording of the app would show above the keys. The wait gives one time to begin.
    XCTAssertFalse(settings.buttons["Finish dictation"].waitForExistence(timeout: 5))
  }

  /// Starts our app so that it records `delay` seconds later, as the Action button makes it, and
  /// leaves it at once for a box in another app, with our keyboard up.
  private func openAnotherApp(recordingAfter delay: Int) {
    settings.terminate()
    app.launchArguments = ["-simulatorDictateAfter", "\(delay)"]
    reopen(app)
    app.launchArguments = []
    settings.launch()
    XCTAssertTrue(search.appears(within: 30))
    search.tap()
    XCTAssertTrue(settings.buttons["Start dictation"].appears(within: 15), "the keyboard came late")
    // Words that an earlier test left would cover what is checked.
    if settings.buttons["Insert"].appears(within: 2) { turnDownWaitingWords(in: settings) }
  }

  /// Words that an earlier test left would pass for the ones a test makes. At most two wait: the
  /// app's, and older ones of the keyboard behind them.
  private func turnDownWaitingWords(in host: XCUIApplication) {
    let insert = host.buttons["Insert"]
    for _ in 0..<2 where insert.exists { host.buttons["Dismiss"].tap() }
    XCTAssertTrue(insert.waitForNonExistence(timeout: 5))
  }

  /// How many dictations in the history read like this. Two can be as long as each other.
  private func rows(reading label: String) -> Int {
    app.cells.buttons.matching(NSPredicate(format: "label == %@", label)).count
  }

  private func startListening() {
    app.buttons["Start dictation"].tap()
    // Not `appears`: the second it takes to look gives the recording some words to keep, finish
    // or throw away, as a person who speaks does.
    XCTAssertTrue(app.staticTexts["Listening"].waitForExistence(timeout: 15))
  }

  private func turn(_ orientation: UIDeviceOrientation) {
    XCUIDevice.shared.orientation = orientation
    let window = app.windows.firstMatch
    eventually("the screen has turned") {
      (window.frame.width > window.frame.height) == orientation.isLandscape
    }
  }

  /// Whole on screen.
  private func isOnScreen(_ element: XCUIElement) -> Bool {
    element.exists && element.isHittable && app.windows.firstMatch.frame.contains(element.frame)
  }

  private func leaveAndComeBack() {
    let microphoneKey = app.buttons["Start dictation"]
    // iOS sometimes tells a test nothing about what is in a keyboard on screen, not even its
    // letters. Only then does it leave once more.
    for _ in 0..<3 {
      // Not the Home button: the simulated iPhone Duo ignores it.
      settings.activate()
      XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 15))
      app.activate()
      if microphoneKey.appears(within: 15) { return }
    }
    XCTFail("The keyboard never came back")
  }

  private func allowMicrophone() {
    let next = app.buttons["Continue"]
    guard next.appears(within: 5) else { return }
    next.tap()
    let grant = springboard.alerts.buttons["Allow"].firstMatch
    // Not `appears`: a tap on a permission alert in its first moment does nothing.
    XCTAssertTrue(grant.waitForExistence(timeout: 10))
    grant.tap()
  }

  private func turnOnKeyboard() {
    XCTAssertTrue(app.staticTexts["Turn on the keyboard."].appears(within: 20))
    // As an earlier test left it, Settings may not go to our page.
    settings.terminate()
    let row = settings.buttons["Keyboards"]
    // A person whose keyboard is not there goes back like this.
    let back = app.buttons["EnviousWispr is not in the list"]
    let ours = app.buttons["Start dictation"]
    let onAPage = app.buttons.matching(
      NSPredicate(
        format: "label IN %@",
        ["Open Settings", "EnviousWispr is not in the list", "Start dictation"])
    ).firstMatch
    // While Settings starts for the first time on a busy Mac, iOS can land on its main page
    // instead of the app's.
    for _ in 0..<3 {
      app.activate()
      // Open Settings saved that it was asked for, so a later round finds the page after it. With
      // the keyboard already on, ours can be up there, and has to go before the way back shows.
      XCTAssertTrue(onAPage.appears(within: 20), app.debugDescription)
      if ours.exists { app.buttons["Next keyboard"].firstMatch.tap() }
      if back.appears(within: 2) { back.tap() }
      app.buttons["Open Settings"].firstMatch.tap()
      if row.appears(within: 30) { break }
    }
    XCTAssertTrue(row.exists)
    row.tap()
    let keyboard = settings.switches["EnviousWispr"]
    XCTAssertTrue(keyboard.appears(within: 10))
    let access = settings.switches["Allow Full Access"]
    // On a busy Mac, Settings can miss the tap or take long to show what it did.
    for _ in 0..<3 {
      if keyboard.isOff { keyboard.flip() }
      if access.appears(within: 20) { break }
    }
    XCTAssertTrue(access.exists)
    if access.isOff {
      access.flip()
      let allow = settings.alerts.buttons["Allow"].firstMatch
      // Not `appears`, as with the microphone's alert.
      XCTAssertTrue(allow.waitForExistence(timeout: 10))
      allow.tap()
    }
    eventually("Full Access is on") { !access.isOff }
    settings.terminate()
    // Closed and opened again, it is still on the page after Settings.
    reopen(app, showingFirstRun: true)
  }

  /// The field to practise in: on the first run's last pages, or at the top of Typing.
  private func openPractice() {
    if !practice.exists { app.openPage("Typing") }
    XCTAssertTrue(practice.appears(within: 10))
  }

  private func showKeyboard() {
    openPractice()
    let next = app.buttons["Next keyboard"]
    // As the app's setup screen says: hold the globe key and choose EnviousWispr.
    let dictation = app.buttons["Start dictation"]
    let either = app.buttons.matching(
      NSPredicate(format: "label IN %@", ["Next keyboard", "Start dictation"])
    ).firstMatch
    let keyboard = KeyboardOpening(for: practice)
    keyboard.open(until: either)
    let choice = app.tables.staticTexts["EnviousWispr"]
    // iOS's own tip about changing keyboards, shown once in place of the list.
    let tip = app.buttons["Continue"]
    // iOS goes back to its own keyboard after some six seconds when ours is slow to open, as it is
    // the first time on a new, busy Mac. So unless ours is there at once, it has to stay longer than
    // that before the test goes on.
    var mustStay = !dictation.appears(within: 2)
    for _ in 0..<8 {
      if dictation.appears(within: 10) {
        if mustStay, dictation.waitForNonExistence(timeout: 7) { continue }
        break
      }
      mustStay = true
      keyboard.restore(until: either)
      // On GitHub's Mac XCTest can lose sight of a keyboard that iOS shows, until the app starts
      // again. A person sees it, so that is no failure.
      if next.exists, isMicrophoneDrawn {
        print("== XCTest does not see the keyboard on screen\n\(app.debugDescription)")
        reopen(app, showingFirstRun: isInFirstRun)
        openPractice()
        keyboard.open(until: either)
        continue
      }
      if !next.appears(within: 10) { keyboard.restore(until: next) }
      // The message says whether iOS shows a keyboard that XCTest does not see, or none at all.
      XCTAssertTrue(
        next.exists,
        "No keyboard to change. Focus: \(keyboard.hasFocus), microphone drawn: \(isMicrophoneDrawn)\n\(app.debugDescription)"
      )
      next.press(forDuration: 1.5)
      if choice.appears(within: 5) { choice.tap() } else if tip.exists { tip.tap() }
    }
    XCTAssertTrue(dictation.appears(within: 10), app.debugDescription)
    eventually("the microphone key is ready") { dictation.value as? String != "Unavailable" }
    // Not at once: the page may still have to move under a keyboard that just came up.
    eventually("the keyboard does not cover the field", atOnce: false) {
      self.practice.frame.maxY <= dictation.frame.minY
    }
  }

  /// Whether the keyboard on screen has our purple microphone above the keys, at the right edge.
  /// Without the focus there is no keyboard, and what is purple there is a button of the page.
  private var isMicrophoneDrawn: Bool {
    guard KeyboardOpening(for: practice).hasFocus else { return false }
    guard let screen = XCUIScreen.main.screenshot().image.cgImage else { return false }
    let width = screen.width * 15 / 100
    let height = screen.height * 42 / 100
    let edge = CGRect(
      x: screen.width - width, y: screen.height - height, width: width, height: height)
    return count(of: [Palette.accent.resolvedColor(with: .current)], in: screen, at: edge) > 100
  }

  /// How many pixels of that part of the screen have one of these colours, or nearly.
  private func count(of colours: [UIColor], in screen: CGImage, at place: CGRect) -> Int {
    guard let part = screen.cropping(to: place) else { return 0 }
    let (width, height) = (part.width, part.height)
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    guard
      let canvas = CGContext(
        data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return 0 }
    canvas.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
    let wanted = colours.map { $0.cgColor.components!.map { $0 * 255 } }
    return stride(from: 0, to: pixels.count, by: 4).count { start in
      wanted.contains { colour in
        (0..<3).allSatisfy { abs(CGFloat(pixels[start + $0]) - colour[$0]) < 12 }
      }
    }
  }

  /// The strip above the keys, left of its message, where the lips stand.
  private var lipsPlace: CGRect {
    let message = app.staticTexts["status"]
    XCTAssertTrue(message.appears(within: 10))
    return CGRect(x: 0, y: message.frame.midY - 16, width: message.frame.minX, height: 32)
  }

  /// Whether the lips' yellow and light blue, which nothing else there has, are on screen.
  private func areLipsDrawn(in place: CGRect) -> Bool {
    let shot = XCUIScreen.main.screenshot().image
    guard let screen = shot.cgImage else { return false }
    let scale = CGFloat(screen.width) / shot.size.width
    return count(
      of: [Palette.colour(0xFFD700), Palette.colour(0x00FFFF)], in: screen,
      at: place.applying(CGAffineTransform(scaleX: scale, y: scale))) > 100
  }

  /// Returns as soon as the condition holds, and fails if it never does.
  private func eventually(
    _ what: String, atOnce: Bool = true, _ condition: @escaping @MainActor () -> Bool
  ) {
    // XCTest takes its own first look only after a second.
    if atOnce, condition() { return }
    let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { condition() } }
    let holds = XCTNSPredicateExpectation(predicate: predicate, object: nil)
    // deadline-fallback: the signal is the condition itself, polled by XCTest
    let result = XCTWaiter.wait(for: [holds], timeout: 15)
    // On a busy Mac one look at the app can outlast the whole wait, so a last look decides.
    XCTAssertTrue(
      result == .completed || condition(), "Never happened: \(what)\n\(app.debugDescription)")
  }
}

extension XCUIElement {
  fileprivate var isOff: Bool { value as? String == "0" }
  /// A Settings row answers taps only on the switch at its trailing edge.
  fileprivate func flip() {
    coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
  }
}
