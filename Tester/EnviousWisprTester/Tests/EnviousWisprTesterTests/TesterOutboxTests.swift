import Foundation
import Synchronization
import Testing

@testable import EnviousWisprDictation
@testable import EnviousWisprTester

/// Answers for the server, and remembers what it was sent.
private final class FakeServer: URLProtocol, @unchecked Sendable {
  struct State {
    /// Nil: no network.
    var status: Int? = 204
    var heard: [URLRequest] = []
  }
  static let state = Mutex(State())

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let request = request
    let status = Self.state.withLock { state in
      state.heard.append(request)
      return state.status
    }
    guard let status, let url = request.url,
      let answer = HTTPURLResponse(
        url: url, statusCode: status, httpVersion: nil, headerFields: nil)
    else {
      client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
      return
    }
    client?.urlProtocol(self, didReceive: answer, cacheStoragePolicy: .notAllowed)
    client?.urlProtocolDidFinishLoading(self)
  }
}

@Suite(.serialized, .timeLimit(.minutes(1))) final class TesterOutboxTests {
  private static let someDevice = "3f9a1c00-1111-4222-8333-444455556666"

  private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  private let suite = "outbox-\(UUID().uuidString)"
  private let device = Device()
  private let ended = AsyncStream.makeStream(of: Void.self)

  private final class Device: Sendable {
    let id = Mutex<String?>(TesterOutboxTests.someDevice)
  }

  init() { FakeServer.state.withLock { $0 = .init() } }

  deinit {
    try? FileManager.default.removeItem(at: folder)
    UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
  }

  private func outbox() throws -> TesterOutbox {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [FakeServer.self]
    let address = try #require(URL(string: "https://reports.test/v1/reports"))
    return TesterOutbox(
      folder: folder, server: .init(address: address, key: "key"),
      settings: try #require(UserDefaults(suiteName: suite)), configuration: configuration,
      device: { [device] in device.id.withLock { $0 } },
      ended: { [ended] in ended.continuation.yield() })
  }

  private func report(_ ending: DictationReport.Ending = .typed) -> DictationReport {
    var report = DictationReport(startedAt: Date(), language: "en_US")
    report.ending = ending
    report.heard = "zebra one"
    report.before = "zebra two"
    return report
  }

  /// Until one upload has been answered, or has failed.
  private func oneEnds() async {
    for await _ in ended.stream { return }
  }

  private var names: [String] {
    let found = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
    return (found ?? []).sorted()
  }

  private func answer(_ status: Int?) { FakeServer.state.withLock { $0.status = status } }

  private func name(_ report: DictationReport) -> String {
    "\(report.id.uuidString.lowercased()).json"
  }

  private func letter(_ name: String) throws -> TesterOutbox.Letter {
    try JSONDecoder().decode(
      TesterOutbox.Letter.self, from: Data(contentsOf: folder.appending(path: name)))
  }

  private func age(_ name: String, by seconds: TimeInterval) throws {
    try FileManager.default.setAttributes(
      [.modificationDate: Date(timeIntervalSinceNow: -seconds)],
      ofItemAtPath: folder.appending(path: name).path)
  }

  @Test func aReportTheServerHasIsGone() async throws {
    let outbox = try outbox()
    let report = report()
    await outbox.keep(report, facts: ["memory_gb": .number(8)])
    #expect(names == [name(report)])
    let letter = try letter(name(report))
    #expect(letter.device == Self.someDevice)
    #expect(letter.words.heard == "zebra one")
    #expect(letter.facts["memory_gb"] == .number(8))
    #expect(letter.facts["result"] == .text("typed"))
    #expect(letter.endedAt.hasSuffix("Z"))
    // The words are in their own part only.
    #expect(!"\(letter.facts)".contains("zebra"))
    #expect(await outbox.send() == 1)
    await oneEnds()
    #expect(names.isEmpty)
    let request = try #require(FakeServer.state.withLock { $0.heard.first })
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer key")
  }

  @Test(arguments: [nil, 401, 429, 500, 503])
  func whatDidNotArriveIsSentAgain(status: Int?) async throws {
    let first = try outbox()
    answer(status)
    await first.keep(report(), facts: [:])
    #expect(await first.send() == 1)
    await oneEnds()
    #expect(names.count == 1)
    answer(204)
    // The next keyboard finds it.
    let next = try outbox()
    #expect(await next.send() == 1)
    await oneEnds()
    #expect(names.isEmpty)
  }

  @Test(arguments: [400, 409, 413])
  func whatTheServerWillNeverTakeIsGone(status: Int) async throws {
    let outbox = try outbox()
    answer(status)
    await outbox.keep(report(), facts: [:])
    await outbox.send()
    await oneEnds()
    #expect(names.isEmpty)
  }

  @Test func anUnfinishedOneWaitsTenMinutes() async throws {
    let outbox = try outbox()
    let early = report(.polishing)
    await outbox.keep(early, facts: [:])
    let name = "\(early.id.uuidString.lowercased()).early.json"
    #expect(names == [name])
    #expect(await outbox.send() == 0)
    try age(name, by: 11 * 60)
    #expect(await outbox.send() == 1)
    await oneEnds()
    #expect(names.isEmpty)
  }

  @Test func theFinishedOneTakesItsPlace() async throws {
    let outbox = try outbox()
    var report = report(.polishing)
    await outbox.keep(report, facts: [:])
    report.ending = .typed
    await outbox.keep(report, facts: [:])
    #expect(names == [name(report)])
  }

  @Test func withoutADeviceItWaits() async throws {
    let outbox = try outbox()
    device.id.withLock { $0 = nil }
    let report = report()
    await outbox.keep(report, facts: [:])
    #expect(await outbox.send() == 0)
    #expect(names == [name(report)])
    device.id.withLock { $0 = Self.someDevice }
    #expect(await outbox.send() == 1)
    await oneEnds()
    #expect(names.isEmpty)
  }

  @Test func onlyTheNewestAreKept() async throws {
    let outbox = try outbox()
    // None may leave, or there would be fewer for another reason.
    device.id.withLock { $0 = nil }
    let first = report()
    await outbox.keep(first, facts: [:])
    try age(name(first), by: 60)
    for _ in 0..<TesterOutbox.most { await outbox.keep(report(), facts: [:]) }
    await outbox.send()
    #expect(names.count == TesterOutbox.most)
    #expect(!names.contains(name(first)))
  }

  @Test func afterThirtyDaysItIsGone() async throws {
    let outbox = try outbox()
    await outbox.keep(report(), facts: [:])
    try age(try #require(names.first), by: 31 * 24 * 60 * 60)
    #expect(await outbox.send() == 0)
    #expect(names.isEmpty)
  }

  @Test func aDayHasALimitAndTheNextOneSaysHowManyWereLeftOut() async throws {
    let outbox = try outbox()
    for _ in 0..<(TesterOutbox.mostADay + 2) { await outbox.keep(report(), facts: [:]) }
    #expect(names.count == TesterOutbox.mostADay)
    let settings = try #require(UserDefaults(suiteName: suite))
    // One that finishes over the limit leaves nothing that says it did not.
    var over = report(.polishing)
    await outbox.keep(over, facts: [:])
    over.ending = .typed
    await outbox.keep(over, facts: [:])
    #expect(names.count == TesterOutbox.mostADay)
    var saved = try #require(settings.dictionary(forKey: "tester.day"))
    #expect(saved["leftOut"] as? Int == 3)
    saved["day"] = "2000-01-01"
    settings.set(saved, forKey: "tester.day")
    let next = report()
    await outbox.keep(next, facts: [:])
    #expect(try letter(name(next)).facts["reports_left_out"] == .number(3))
  }
}
