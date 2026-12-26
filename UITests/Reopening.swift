import XCTest
import notify

@MainActor extension XCTestCase {
  /// Closes the app and starts it, past the first run unless the test is about those pages.
  /// GitHub's Mac sometimes stalls for longer than XCTest waits for either, so only the second try
  /// has to work.
  func reopen(_ app: XCUIApplication, showingFirstRun: Bool = false) {
    if let at = app.launchArguments.firstIndex(of: "-firstRun") {
      app.launchArguments.removeSubrange(at...(at + 1))
    }
    if !showingFirstRun { app.launchArguments += ["-firstRun", "finished"] }
    var stalled = false
    let options = XCTExpectedFailure.Options()
    options.isStrict = false
    options.issueMatcher = { issue in
      let signs = ["Failed to terminate", "does not have a process ID"]
      stalled = signs.contains { issue.compactDescription.contains($0) }
      return stalled
    }
    // Otherwise XCTest ends the test at the first stall, and counts it as passed.
    let stopsAtFailures = !continueAfterFailure
    continueAfterFailure = true
    XCTExpectFailure("The Mac stalled", options: options) {
      app.launch()
    }
    continueAfterFailure = !stopsAtFailures
    if stalled { app.launch() }
  }
}

@MainActor extension XCUIApplication {
  /// Apple's accessibility audit. On a slow Mac it can run out of time, which says nothing about
  /// the page, so then it runs once more.
  func audit(
    for types: XCUIAccessibilityAuditType,
    _ handle: ((XCUIAccessibilityAuditIssue) throws -> Bool)? = nil
  ) throws {
    do {
      try performAccessibilityAudit(for: types, handle)
    } catch let error as NSError
      where error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56
    {
      print("== the accessibility audit ran out of time, running it once more")
      try performAccessibilityAudit(for: types, handle)
    }
  }

  /// Types once the keyboard has its keys. When an app closes while its keyboard is still starting,
  /// iOS keeps that keyboard's process, and crashes it as soon as the next app shows a keyboard.
  func type(_ text: String, into field: XCUIElement) {
    KeyboardOpening(for: field).open(until: keys.firstMatch)
    // Not `appears`: the second it takes to look is part of what keeps that from happening.
    _ = keys.firstMatch.waitForExistence(timeout: 30)
    field.typeText(text)
  }
}

/// Opens the keyboard for a text field. On a stalled Mac iOS can lose its own keyboard program and
/// take the focus away again (#86). A person would tap once more, and so does this, but only once
/// and only when iOS did it: a page that drops the focus by itself has to fail.
@MainActor final class KeyboardOpening {
  private let field: XCUIElement
  private var token: Int32 = 0
  private var isDropped = false
  private var hasTappedAgain = false

  init(for field: XCUIElement) {
    self.field = field
    // Sent by `FocusLog` in the app.
    let status = notify_register_check("ew.focus.dropped", &token)
    XCTAssertEqual(status, UInt32(NOTIFY_STATUS_OK))
  }

  deinit { notify_cancel(token) }

  var hasFocus: Bool { field.exists && field.value(forKey: "hasKeyboardFocus") as? Bool == true }

  func open(until key: XCUIElement) {
    tap()
    wait(for: key)
  }

  /// For a keyboard that was there and may have gone since.
  func restore(until key: XCUIElement) {
    if !hasFocus, tapAgain() { wait(for: key) }
  }

  private func wait(for key: XCUIElement) {
    var hadFocus = false
    // deadline-fallback: the signals are the key, the focus and iOS's own
    var deadline = Date.now + 60
    while Date.now < deadline {
      if isOpen(with: key) { return }
      if hasFocus {
        hadFocus = true
      } else if hadFocus || wasDropped {
        guard tapAgain() else { return }
        hadFocus = false
        deadline = Date.now + 60
      }
    }
    // On a busy Mac one look at the app can outlast the whole wait, so a last look decides.
    if !isOpen(with: key) { XCTFail("No keyboard came. Focus: \(hasFocus)") }
  }

  private func isOpen(with key: XCUIElement) -> Bool {
    guard key.appears(within: 2) else { return false }
    // Only a tap here brings the focus back, so a signal from before this look is about an earlier
    // focus and must not excuse the page for losing this one.
    _ = wasDropped
    guard hasFocus else { return false }
    isDropped = false
    return true
  }

  /// False, with the test failed, when that would hide something.
  private func tapAgain() -> Bool {
    // deadline-fallback: the signal can arrive just after the focus is seen to be gone
    let deadline = Date.now + 2
    while !wasDropped, Date.now < deadline {}
    guard wasDropped else {
      XCTFail("The page lost the focus by itself")
      return false
    }
    guard !hasTappedAgain else {
      XCTFail("iOS dropped its own keyboard twice")
      return false
    }
    print("== iOS dropped its own keyboard, tapping once more")
    hasTappedAgain = true
    tap()
    return true
  }

  private func tap() {
    // What came before this tap is not about it.
    if wasDropped { isDropped = false }
    field.tap()
  }

  /// Whether iOS's signal came since the last tap.
  private var wasDropped: Bool {
    var isNew: Int32 = 0
    notify_check(token, &isNew)
    if isNew != 0 { isDropped = true }
    return isDropped
  }
}
