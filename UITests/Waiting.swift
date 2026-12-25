import XCTest

@MainActor extension XCUIElement {
  /// `waitForExistence`, but looks before it waits: XCTest takes its own first look only after a
  /// second, even at an element that is there. Every test waits with this one. The plain wait stays
  /// only where that second does some work, and a comment there says which.
  func appears(within seconds: TimeInterval) -> Bool {
    exists || waitForExistence(timeout: seconds)
  }
}
