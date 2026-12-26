import XCTest

/// Uses the app's pages about speech language, the way a person does.
@MainActor extension XCUIApplication {
  func openLanguages() {
    openPage("Speech language")
    XCTAssertTrue(navigationBars["Speech language"].appears(within: 10))
  }
}
