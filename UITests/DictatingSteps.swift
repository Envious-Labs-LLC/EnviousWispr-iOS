import XCTest

@MainActor extension XCUIApplication {
  /// The button at the bottom of Home, once it takes a new dictation. By its identifier too: iOS
  /// has a hidden key of the same name.
  var dictate: XCUIElement {
    buttons.matching(NSPredicate(format: "identifier == 'dictate' AND label == 'Dictate'"))
      .firstMatch
  }

  /// The newest dictation on Home that begins with these words, or the newest of all.
  func dictation(reading words: String?) -> XCUIElement {
    let all = buttons.matching(identifier: "dictation")
    guard let words else { return all.firstMatch }
    return all.matching(NSPredicate(format: "label BEGINSWITH %@", words)).firstMatch
  }

  /// The words at the top of the history, without the line under them, which says when they were
  /// said or where they are now.
  var newestDictation: String {
    let newest = buttons.matching(identifier: "dictation").firstMatch
    guard newest.exists else { return "" }
    return newest.label.replacing(/, [^,]*(, waiting in the keyboard)?$/, with: "")
  }

  /// Taps Dictate on Home, and waits until it listens there.
  func startDictating() {
    XCTAssertTrue(dictate.appears(within: 20))
    dictate.tap()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let allow = springboard.alerts.buttons["Allow"].firstMatch
    // Not `appears`: a tap on a permission alert in its first moment does nothing.
    if allow.waitForExistence(timeout: 5) { allow.tap() }
    XCTAssertTrue(buttons["Finish"].appears(within: 20))
  }

  /// Finishes, and waits until the words are in the history above the button.
  func finishDictating(reading words: String? = "Simulator recording") {
    buttons["Finish"].tap()
    XCTAssertTrue(dictate.appears(within: 30))
    XCTAssertTrue(dictation(reading: words).appears(within: 10))
  }
}
