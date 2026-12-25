import EnviousWisprCore
import Foundation
import Testing

/// Deterministic injectable clock for zero-sleep timing tests.
final class TestClock: @unchecked Sendable {
  // NSLock guards `_now` across concurrent store calls in tests.
  private let lock = NSLock()
  private var _now: Date

  init(_ initial: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
    self._now = initial
  }

  var now: Date {
    lock.withLock { _now }
  }

  func advance(by seconds: TimeInterval) {
    lock.withLock {
      _now = _now.addingTimeInterval(seconds)
    }
  }
}

func withTemporaryStoreDirectory(
  _ body: (URL) throws -> Void
) throws {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("EnviousWisprCoreTests-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer {
    try? FileManager.default.removeItem(at: root)
  }
  try body(root)
}

func withTemporaryStoreDirectoryAsync(
  _ body: (URL) async throws -> Void
) async throws {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("EnviousWisprCoreTests-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer {
    try? FileManager.default.removeItem(at: root)
  }
  try await body(root)
}

func makeEvenPCM(byte: UInt8, byteCount: Int) -> Data {
  precondition(byteCount % 2 == 0)
  return Data(repeating: byte, count: byteCount)
}

func expectStoreError(
  _ expected: DictationStoreError,
  sourceLocation: SourceLocation = #_sourceLocation,
  operation: () throws -> Void
) {
  do {
    try operation()
    Issue.record(
      "Expected error \(expected), but operation succeeded", sourceLocation: sourceLocation)
  } catch let actual as DictationStoreError {
    #expect(actual == expected, sourceLocation: sourceLocation)
  } catch {
    Issue.record(
      "Expected DictationStoreError.\(expected), got \(error)",
      sourceLocation: sourceLocation
    )
  }
}
