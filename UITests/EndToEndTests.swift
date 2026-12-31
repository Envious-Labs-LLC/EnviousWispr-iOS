import XCTest
import notify

/// The end to end run: what only the running app, keyboard and a second app can show. It runs before
/// a build goes to testers, and when a change touches recording, transcribing or typing the words:
/// `scripts/test-app.sh`. Everything else is proven by the packages' tests, or looked at by hand.
/// The numbers are the order they run in, the heart first.
///
/// The Simulator has a fake microphone and no speech engine, so this proves that a recording becomes
/// text in the field, not that the words are right.
@MainActor final class EndToEndTests: XCTestCase {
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
    isInFirstRun = name.contains("TheFirstWords")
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

  // MARK: The heart

  /// A new iPhone: microphone, Settings, our keyboard, the first words.
  func test1TurningTheKeyboardOnAndTheFirstWords() {
    // The page after Settings. Where iOS already brings up our keyboard there, it has gone on.
    let after = app.staticTexts.matching(
      NSPredicate(
        format: "label IN %@",
        ["Hold the globe key and choose EnviousWispr", "Tap the mic and speak"])
    ).firstMatch
    XCTAssertTrue(after.appears(within: 20))
    showKeyboard()
    XCTAssertTrue(app.staticTexts["Tap the mic and speak"].appears(within: 10))
    // An iPhone can report the change of keyboard only now, with ours already up.
    notify_post("ew.input-mode.again")
    XCTAssertFalse(
      app.staticTexts["Tap the mic and speak"].waitForNonExistence(timeout: 3),
      "the page asks to open a keyboard that is already up")
    // With another keyboard up, the page no longer points at a microphone that is not there.
    app.buttons["Next keyboard"].firstMatch.tap()
    XCTAssertTrue(app.staticTexts["Hold the globe key and choose EnviousWispr"].appears(within: 10))
    showKeyboard()
    XCTAssertTrue(app.staticTexts["Tap the mic and speak"].appears(within: 10))
    startListening()
    app.buttons["Finish dictation"].tap()
    // Sent, and answered.
    let answer = app.descendants(matching: .any)["Maya: On it. See you soon!"]
    XCTAssertTrue(answer.appears(within: 20))
    let sent = app.descendants(matching: .any).matching(
      NSPredicate(format: "label BEGINSWITH %@", "You: Simulator recording")
    ).firstMatch
    XCTAssertTrue(sent.exists, app.debugDescription)
    app.buttons["Done"].tap()
    XCTAssertTrue(app.buttons["dictate"].appears(within: 10))

    // The page does not need the keyboard's messages, nor to know where the focus is.
    app.launchArguments = [
      "-simulatorFirstRun", "practising", "-simulatorDeafToKeyboard", "YES",
      "-simulatorNoFocusState", "YES",
    ]
    reopen(app, showingFirstRun: true)
    // Kept until this part ends: `showKeyboard` may start the app again.
    showKeyboard()
    XCTAssertTrue(app.staticTexts["Tap the mic and speak"].appears(within: 10))
    app.buttons["Next keyboard"].firstMatch.tap()
    XCTAssertTrue(app.staticTexts["Hold the globe key and choose EnviousWispr"].appears(within: 10))
    showKeyboard()
    XCTAssertTrue(app.staticTexts["Tap the mic and speak"].appears(within: 10))
    startListening()
    app.buttons["Finish dictation"].tap()
    XCTAssertTrue(answer.appears(within: 20))

    // Someone in a meeting cannot talk, so the page with the keyboard open can be left too.
    app.launchArguments = ["-simulatorFirstRun", "practising"]
    reopen(app, showingFirstRun: true)
    app.launchArguments = []
    showKeyboard()
    XCTAssertTrue(app.staticTexts["Tap the mic and speak"].appears(within: 10))
    app.buttons["Not now"].tap()
    XCTAssertTrue(app.buttons["dictate"].appears(within: 10))
  }

  func test2TypingAndDictating() {
    continueAfterFailure = true
    addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
    part("a typed word is put right, and dictation follows it") {
      XCTAssertTrue(app.buttons["dictate"].appears(within: 20))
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
    part("holding the microphone") {
      showKeyboard()
      app.buttons["Start dictation"].press(forDuration: 6)
      eventually("the recording's text is in the field") {
        self.typed.hasPrefix("Simulator recording")
      }
    }
    part("cancelling on the keyboard types nothing") {
      showKeyboard()
      // Beside both circles, near the corner of what takes the tap: iOS gives a keyboard no touch
      // where it draws nothing.
      app.buttons["Start dictation"]
        .coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.1)).tap()
      XCTAssertTrue(app.staticTexts["Listening"].waitForExistence(timeout: 15))
      app.buttons["Cancel dictation"]
        .coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: -0.08)).tap()
      // Not `appears`: the second also gives wrong words time to show, before the checks for none.
      XCTAssertTrue(app.buttons["Start dictation"].waitForExistence(timeout: 5))
      XCTAssertFalse(app.staticTexts["Listening"].exists)
      XCTAssertFalse(typed.contains("Simulator recording"))
    }
    part("cancelling in the app keeps no words", hearing: "These words are my own.") {
      let words = app.dictation(reading: "These words are my own.")
      app.startDictating()
      app.buttons["Cancel"].tap()
      XCTAssertTrue(app.dictate.appears(within: 5))
      // Not `appears`: the seconds also give wrong words time to show, before the check for none.
      XCTAssertFalse(words.waitForExistence(timeout: 3))
      // The next one is kept, in the same place.
      app.startDictating()
      app.finishDictating(reading: "These words are my own.")
    }
    part("a dictation from outside can be finished on any page", hearing: "Said in Settings.") {
      app.launchArguments = ["-simulatorDictateAfter", "15"]
      reopen(app)
      app.launchArguments = []
      app.openPage("Typing")
      let finish = app.buttons["Finish"]
      XCTAssertTrue(finish.appears(within: 40))
      eventually("the button is in reach") { self.isOnScreen(finish) }
      finish.tap()
      XCTAssertTrue(finish.waitForNonExistence(timeout: 20))
      app.openTab("Home")
      XCTAssertTrue(app.dictation(reading: "Said in Settings.").appears(within: 10))
    }
    part("one from outside leaves an unsaved snippet as it is", hearing: "Said meanwhile.") {
      app.launchArguments = ["-simulatorDictateAfter", "20"]
      reopen(app)
      app.launchArguments = []
      app.openTab("Dictionary")
      app.buttons["Snippets"].tap()
      app.buttons["Add snippet"].firstMatch.tap()
      let trigger = app.textFields["snippet trigger"]
      XCTAssertTrue(trigger.appears(within: 10))
      trigger.tap()
      trigger.typeText("half done")
      let finish = app.buttons.matching(identifier: "Finish")
      XCTAssertTrue(finish.firstMatch.appears(within: 40))
      // The tab under the page has one too, out of reach.
      var inReach: XCUIElement?
      eventually("the button is in reach") {
        inReach = finish.allElementsBoundByIndex.first { self.isOnScreen($0) }
        return inReach != nil
      }
      inReach?.tap()
      XCTAssertTrue(finish.firstMatch.waitForNonExistence(timeout: 20))
      XCTAssertEqual(trigger.value as? String, "half done")
      app.buttons["Close"].firstMatch.tap()
      app.openTab("Home")
      XCTAssertTrue(app.dictation(reading: "Said meanwhile.").appears(within: 10))
    }
    part("words whose language is missing come once it is here", hearing: "Worth the wait.") {
      app.launchArguments = ["-simulatorNoLanguage", "YES"]
      reopen(app)
      app.launchArguments = []
      let words = app.dictation(reading: "Worth the wait.")
      app.startDictating()
      app.buttons["Finish"].tap()
      let download = app.buttons["Download English and finish"]
      XCTAssertTrue(download.appears(within: 20))
      XCTAssertFalse(words.exists)
      download.tap()
      // Nothing more is asked.
      XCTAssertTrue(words.appears(within: 30))
      XCTAssertTrue(app.dictate.appears(within: 5))
    }
    part("a language fetched for itself leaves the recording alone", hearing: "Only when asked.") {
      // Another English: the first one is here since the last part.
      app.launchArguments = ["-simulatorNoLanguage", "YES", "-AppleLanguages", "(en-GB)"]
      reopen(app)
      app.launchArguments = []
      app.startDictating()
      app.buttons["Finish"].tap()
      XCTAssertTrue(app.buttons["Download English and finish"].appears(within: 20))
      app.openLanguages()
      app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'English ('")).firstMatch.tap()
      app.openTab("Home")
      let again = app.buttons["Try again"].firstMatch
      XCTAssertTrue(again.appears(within: 30))
      let words = app.dictation(reading: "Only when asked.")
      XCTAssertFalse(words.exists)
      again.tap()
      XCTAssertTrue(words.appears(within: 30))
    }
    part("a turned iPhone keeps the words") {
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
      app.launchArguments = ["-simulatorSpeech", "Said lying down."]
      reopen(app)
      app.launchArguments = []
      app.startDictating()
      let finish = app.buttons["Finish"]
      turn(.landscapeLeft)
      eventually("it still listens") { self.isOnScreen(finish) }
      finish.tap()
      let words = app.dictation(reading: "Said lying down.")
      eventually("the words are on screen") { self.isOnScreen(words) }
      turn(.portrait)
      eventually("the words stay on screen") { self.isOnScreen(words) }

      // Or they wait in the keyboard for the next test.
      showKeyboard()
      insert.tap()
      eventually("the words are in the field") { self.typed.hasPrefix("Said lying down.") }
    }
  }

  func test3LeavingKeepsTheWords() {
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

  func test4ClosingTheAppKeepsTheWords() {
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
  func test5TheKeyboardEndsADictationTheAppRecords() {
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
  func test6AnOutsidePressEndsTheKeyboardsDictation() {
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

  // MARK: Nothing is lost, and everything can be reached

  func test7NothingIsDeletedWithoutAYes() {
    continueAfterFailure = true
    part("the history keeps a dictation until it is deleted with a yes") {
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
      let newest = app.buttons.matching(identifier: "dictation").firstMatch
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
        self.app.navigationBars["EnviousWispr"].exists && self.rows(reading: row) == count - 1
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

      app.buttons["More"].tap()
      app.buttons["Delete all"].tap()
      let everything = app.sheets["Delete everything you dictated from this iPhone?"]
      XCTAssertTrue(everything.appears(within: 5))
      everything.buttons["Delete all"].tap()
      XCTAssertTrue(app.staticTexts["Nothing dictated yet"].appears(within: 10))
    }
    part("a dictation from outside closes the question, and deletes nothing") {
      app.startDictating()
      app.finishDictating()
      app.launchArguments = ["-simulatorDictateAfter", "20"]
      reopen(app)
      app.launchArguments = []
      app.buttons["More"].tap()
      app.buttons["Delete all"].tap()
      let question = app.sheets["Delete everything you dictated from this iPhone?"]
      XCTAssertTrue(question.appears(within: 5))
      XCTAssertTrue(app.buttons["Finish"].appears(within: 40))
      XCTAssertTrue(question.waitForNonExistence(timeout: 5))
      app.buttons["Cancel"].tap()
      XCTAssertTrue(
        app.buttons.matching(identifier: "dictation").firstMatch.appears(within: 5),
        "the dictations are still there")
    }
  }

  func test8VoiceOverAndContrast() throws {
    continueAfterFailure = true
    XCTContext.runActivity(named: "Part: text stands out from what is behind it") { _ in
      let words = [Palette.text, Palette.secondaryText, Palette.accent, Palette.problem]
      // The darkest and the lightest spot of the picture on the wall, which only the day has.
      let walls: [(UIUserInterfaceStyle, UIColor)] = [
        (.light, Palette.colour(0xDCD3EE)), (.light, Palette.colour(0xFADCD4)),
        (.light, Palette.background), (.dark, Palette.background),
      ]
      for (look, wall) in walls {
        let traits = UITraitCollection(userInterfaceStyle: look)
        func check(_ text: UIColor, on layers: [UIColor], _ place: String) {
          let behind = layers.reduce(wall.resolvedColor(with: traits)) {
            laid($1.resolvedColor(with: traits), over: $0)
          }
          let light = [text.resolvedColor(with: traits), behind].map(luminance).sorted()
          let contrast = (light[1] + 0.05) / (light[0] + 0.05)
          XCTAssertGreaterThan(contrast, 4.5, "\(text) on the \(place), look \(look.rawValue)")
        }
        for text in words {
          check(text, on: [], "wall")
          check(text, on: [Palette.surface], "card")
          check(text, on: [Palette.surface, Palette.field], "field")
        }
        check(Palette.text, on: [Palette.surface, Palette.tint], "tint")
        check(Palette.accent, on: [Palette.surface, Palette.tint], "tint")
        check(Palette.onButton, on: [Palette.button], "button")
        check(Palette.onAccent, on: [Palette.accent], "accent")
      }
    }
    reopen(app)
    func check() throws {
      // The audit looks for what is wrong, so what a page fills in late has to be there.
      Thread.sleep(forTimeInterval: 1)  // settle: no one element says that a page is finished
      try app.audit(
        for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait])
    }
    XCTAssertTrue(app.buttons["dictate"].appears(within: 20))
    try check()
    app.startDictating()
    try check()
    // Home again, now with a dictation on it.
    app.finishDictating()
    try check()
    app.openTab("Settings")
    try check()
    app.openDictionary()
    try check()
    app.backToStart()
    app.openPage("Typing")
    XCTAssertTrue(app.switches["Autocorrect"].appears(within: 10))
    try check()
    app.backToStart()
    app.openLanguages()
    try check()
    app.buttons["Add a language"].tap()
    XCTAssertTrue(app.navigationBars["Add a language"].appears(within: 10))
    try check()
    app.backToStart()
    app.openAIPolish()
    app.buttons["Claude"].tap()
    app.waitForPolishStatus("Add your Claude key")
    try check()
    app.buttons["Off"].tap()
    app.waitForPolishStatus("AI polish is off")
  }

  // MARK: Steps

  /// A part of a test, named in the report. Each starts the app afresh, so that one that failed
  /// leaves the others to run.
  ///
  /// `words` are what the Simulator hears next, so that nothing older passes for them. Whoever asks
  /// for them has to dictate them, or a later part would.
  private func part(_ name: String, hearing words: String? = nil, _ check: () -> Void) {
    XCTContext.runActivity(named: "Part: \(name)") { _ in
      if let words { app.launchArguments = ["-simulatorSpeech", words] }
      reopen(app)
      app.launchArguments = []
      check()
    }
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
    app.buttons.matching(identifier: "dictation")
      .matching(NSPredicate(format: "label == %@", label)).count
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
    XCTAssertTrue(app.staticTexts["Turn on the keyboard"].appears(within: 20))
    // As an earlier test left it, Settings may not go to our page.
    settings.terminate()
    let row = settings.buttons["Keyboards"]
    // A person whose keyboard is not there goes back like this.
    let back = app.buttons["Not in the list?"]
    let ours = app.buttons["Start dictation"]
    let onAPage = app.buttons.matching(
      NSPredicate(
        format: "label IN %@",
        ["Open Settings", "Not in the list?", "Start dictation"])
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
  /// Without the focus there is no keyboard, and what is purple there is a button of the page. The
  /// first run's page has a purple link right above another keyboard, a tenth of the key's purple.
  private var isMicrophoneDrawn: Bool {
    guard KeyboardOpening(for: practice).hasFocus else { return false }
    guard let screen = XCUIScreen.main.screenshot().image.cgImage else { return false }
    let width = screen.width * 15 / 100
    let height = screen.height * 42 / 100
    let edge = CGRect(
      x: screen.width - width, y: screen.height - height, width: width, height: height)
    let purple = count(of: [Palette.accent.resolvedColor(with: .current)], in: screen, at: edge)
    return purple * 50 > width * height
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

  nonisolated private func laid(_ colour: UIColor, over behind: UIColor) -> UIColor {
    let (top, bottom) = (colour.cgColor.components!, behind.cgColor.components!)
    let mixed = (0..<3).map { top[$0] * top[3] + bottom[$0] * (1 - top[3]) }
    return UIColor(red: mixed[0], green: mixed[1], blue: mixed[2], alpha: 1)
  }

  nonisolated private func luminance(_ colour: UIColor) -> CGFloat {
    let linear = colour.cgColor.components!.prefix(3).map {
      $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
  }
}

extension XCUIElement {
  fileprivate var isOff: Bool { value as? String == "0" }
  /// A Settings row answers taps only on the switch at its trailing edge.
  fileprivate func flip() {
    coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
  }
}
