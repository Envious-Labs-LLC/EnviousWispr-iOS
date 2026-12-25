import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

@MainActor
final class BatchUpdateTests: XCTestCase {
  func testEngineBatchUpdatesCoalesceMultipleGeometryChangesIntoOneLayoutRebuild() {
    let engine = TypingEngine(suggestionExecution: .immediate, target: FixtureTextTarget())
    let startRevision = engine.layoutRevision

    engine.performBatchUpdates {
      engine.orientation = .landscape
      engine.horizontalInset = 44
      engine.width = 812
      engine.availableHeight = 198
      engine.showsGlobe = true
    }

    XCTAssertEqual(
      engine.layoutRevision,
      startRevision + 1,
      "five layout-affecting mutations inside performBatchUpdates rebuild KeyboardLayout once"
    )
    XCTAssertEqual(engine.layout.width, 812)
  }
}
