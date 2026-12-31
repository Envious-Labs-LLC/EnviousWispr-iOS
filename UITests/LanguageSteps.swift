import XCTest

/// Uses the app's pages about speech language, the way a person does.
@MainActor extension XCUIApplication {
  func openLanguages() {
    openPage("Speech language")
    XCTAssertTrue(navigationBars["Languages"].appears(within: 10))
  }
}
