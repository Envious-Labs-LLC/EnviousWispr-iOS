import Foundation
import Testing
import os

@testable import EnviousWisprCore

@Suite("FeedbackOutboxAndSender")
struct FeedbackOutboxAndSenderTests {
  private func withTempOutbox(_ body: (FeedbackOutbox, URL) async throws -> Void) async throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("FeedbackOutboxTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let outbox = FeedbackOutbox(
      rootURL: dir.appendingPathComponent("FeedbackOutbox", isDirectory: true))
    try await body(outbox, dir)
  }

  private func isExcludedFromBackup(_ url: URL) throws -> Bool {
    let fresh = URL(fileURLWithPath: url.path)
    let values = try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey])
    return values.isExcludedFromBackup == true
  }

  @Test("FeedbackDestination.configured defaults to nil")
  func defaultDestinationIsNil() {
    #expect(FeedbackDestination.configured == nil)
  }

  @Test("FeedbackValidation enforces 1...4000 graphemes, email format, and API key prefixes")
  func validationBoundariesAndKeyBlocking() {
    let empty = FeedbackValidation.validate(
      category: .bug,
      message: "   \n\t ",
      replyEmail: "",
      diagnosticsSummary: nil
    )
    #expect(empty == .failure(.emptyMessage))

    // Compound family emoji is 1 grapheme cluster even though it has multiple UTF-16 code units.
    let exact4000 = String(repeating: "a", count: 3_999) + "👨‍👩‍👧‍👦"
    #expect(exact4000.count == 4_000)
    let atLimit = FeedbackValidation.validate(
      category: .feature,
      message: exact4000,
      replyEmail: "user@example.com",
      diagnosticsSummary: "App: EnviousWispr 0.1.0 (1)"
    )
    switch atLimit {
    case .success(let payload):
      #expect(payload.message.count == 4_000)
      #expect(payload.replyEmail == "user@example.com")
      #expect(payload.diagnosticsSummary == "App: EnviousWispr 0.1.0 (1)")
    case .failure(let error):
      Issue.record("Expected 4000 graphemes to succeed, got \(error)")
    }

    let overLimit = String(repeating: "a", count: 4_001)
    let tooLong = FeedbackValidation.validate(
      category: .general,
      message: overLimit,
      replyEmail: "",
      diagnosticsSummary: nil
    )
    #expect(tooLong == .failure(.messageTooLong(count: 4_001, limit: 4_000)))

    // Ordinary hyphenated words must be allowed.
    let normalHyphen = FeedbackValidation.validate(
      category: .general,
      message: "Dictation on my desk-lamp task-1 setup works nicely.",
      replyEmail: "",
      diagnosticsSummary: nil
    )
    if case .failure(let err) = normalHyphen {
      Issue.record("Expected normal hyphenated words to pass, got \(err)")
    }

    // Blocked API key prefixes in message or email (case-insensitive, longest prefix first).
    for (sample, expectedPrefix) in [
      ("Please check sk-proj-1234567890abcdef", "sk-"),
      ("Please check SK-proj-1234567890abcdef", "sk-"),
      ("Key is sk-ant-api03-abcdef123456", "sk-ant-"),
      ("Key is sk-ANT-api03-abcdef123456", "sk-ant-"),
      ("Using AIzaSyDummyKey123456789", "AIza"),
      ("Using aizaSyDummyKey123456789", "AIza"),
    ] {
      let result = FeedbackValidation.validate(
        category: .bug,
        message: sample,
        replyEmail: "",
        diagnosticsSummary: nil
      )
      #expect(result == .failure(.containsPossibleAPIKey(prefix: expectedPrefix)))
    }

    for invalidEmail in ["not-an-email", "a\u{0000}b@x.com", "a@exámple.com"] {
      let badEmail = FeedbackValidation.validate(
        category: .bug,
        message: "Valid feedback body",
        replyEmail: invalidEmail,
        diagnosticsSummary: nil
      )
      #expect(badEmail == .failure(.invalidEmail))
    }
  }

  @Test("appPrivate resolves Application Support/FeedbackOutbox outside App Group")
  func appPrivatePathLivesInApplicationSupport() throws {
    let outbox = try #require(FeedbackOutbox.appPrivate())
    #expect(outbox.rootURL.lastPathComponent == "FeedbackOutbox")
    #expect(outbox.rootURL.deletingLastPathComponent().lastPathComponent == "Application Support")
    #expect(!outbox.rootURL.path.contains("group.com.enviouswispr.ios"))
  }

  @Test(
    "Draft persists across instances with whole-second updatedAt, recovers from corrupt files, and rejects API keys"
  )
  func draftPersistenceRecoveryAndKeyRejection() async throws {
    try await withTempOutbox { outbox, _ in
      // Fresh outbox with missing directory returns nil cleanly without error.
      #expect(try outbox.loadDraft() == nil)

      // saveDraft refuses API keys before touching disk.
      let leakyDraft = FeedbackDraft(
        category: .bug,
        message: "Here is my sk-ANT-api03-secret",
        replyEmail: "",
        includeDiagnostics: true
      )
      #expect(throws: FeedbackValidationError.containsPossibleAPIKey(prefix: "sk-ant-")) {
        try outbox.saveDraft(leakyDraft)
      }
      #expect(try outbox.loadDraft() == nil)

      let leakyEmailDraft = FeedbackDraft(
        category: .bug,
        message: "Normal message",
        replyEmail: "aizaSecret@example.com",
        includeDiagnostics: true
      )
      #expect(throws: FeedbackValidationError.containsPossibleAPIKey(prefix: "AIza")) {
        try outbox.saveDraft(leakyEmailDraft)
      }
      #expect(try outbox.loadDraft() == nil)

      // Fractional-second updatedAt normalizes to whole seconds for exact ISO-8601 round-trip.
      let draft = FeedbackDraft(
        category: .feature,
        message: "Add a shortcut for switching languages",
        replyEmail: "tester@example.com",
        includeDiagnostics: false,
        updatedAt: Date(timeIntervalSince1970: 1_800_000_000.789)
      )
      #expect(draft.updatedAt == Date(timeIntervalSince1970: 1_800_000_000))
      try outbox.saveDraft(draft)

      let reloaded = try FeedbackOutbox(rootURL: outbox.rootURL).loadDraft()
      #expect(reloaded == draft)

      let draftFile = outbox.rootURL.appendingPathComponent("draft.json")
      #expect(try isExcludedFromBackup(outbox.rootURL))
      #expect(try isExcludedFromBackup(draftFile))

      // 0-byte and corrupt JSON draft files recover cleanly to nil.
      try Data().write(to: draftFile)
      #expect(try outbox.loadDraft() == nil)

      try Data("{not-valid-json".utf8).write(to: draftFile)
      #expect(try outbox.loadDraft() == nil)

      try outbox.saveDraft(draft)
      try outbox.clearDraft()
      #expect(try outbox.loadDraft() == nil)
    }
  }

  @Test("Corrupt and 0-byte queue.json files recover cleanly across records, settle, and enqueue")
  func corruptAndZeroByteQueueRecovery() async throws {
    try await withTempOutbox { outbox, _ in
      try FileManager.default.createDirectory(at: outbox.rootURL, withIntermediateDirectories: true)
      let queueFile = outbox.rootURL.appendingPathComponent("queue.json")

      for badData in [Data(), Data("{broken-queue".utf8)] {
        try badData.write(to: queueFile)
        #expect(try outbox.records().isEmpty)
        #expect(try outbox.dueRecords().isEmpty)
        try badData.write(to: queueFile)
        try outbox.settle(id: UUID(), decision: .delivered)
        #expect(try outbox.records().isEmpty)
      }

      try Data("{broken-queue".utf8).write(to: queueFile)
      let payload = FeedbackSubmissionPayload(category: .general, message: "Recovered enqueue")
      try outbox.enqueue(payload)
      let recovered = try outbox.records()
      #expect(recovered.count == 1)
      #expect(recovered.first?.payload.message == "Recovered enqueue")
    }
  }

  @Test("Outbox enforces 20-record cap, 7-day expiry, and backup exclusion")
  func outboxCapExpiryAndBackupExclusion() async throws {
    try await withTempOutbox { outbox, _ in
      let baseDate = Date(timeIntervalSince1970: 1_800_000_000)

      // Enqueue 22 items; newest 20 should remain.
      var ids: [UUID] = []
      for i in 0..<22 {
        let payload = FeedbackSubmissionPayload(
          createdAt: baseDate.addingTimeInterval(TimeInterval(i)),
          category: .general,
          message: "Feedback item \(i)"
        )
        ids.append(payload.id)
        try outbox.enqueue(payload, now: baseDate.addingTimeInterval(TimeInterval(i)))
      }

      let stored = try outbox.records(now: baseDate.addingTimeInterval(30))
      #expect(stored.count == 20)
      #expect(stored.first?.payload.message == "Feedback item 2")
      #expect(stored.last?.payload.message == "Feedback item 21")
      #expect(try isExcludedFromBackup(outbox.rootURL.appendingPathComponent("queue.json")))

      // Advance past 7-day expiry: all 22 items enqueued at baseDate + <=21s expire.
      let afterEightDays = baseDate.addingTimeInterval(8 * 24 * 60 * 60)
      let remaining = try outbox.records(now: afterEightDays)
      #expect(remaining.isEmpty)
    }
  }

  @Test("makeEphemeralSessionConfiguration disables caches, cookies, and credential storage")
  func ephemeralSessionConfiguration() {
    let config = FeedbackSender.makeEphemeralSessionConfiguration()
    #expect(config.urlCache == nil)
    #expect(config.httpCookieStorage == nil)
    #expect(config.httpShouldSetCookies == false)
    #expect(config.urlCredentialStorage == nil)
    #expect(config.requestCachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
  }

  @Test("FeedbackSender sends infer_ip=never and only user-entered fields")
  func senderIncludesInferIPHeaderAndZeroPrivateData() async throws {
    let testID = UUID().uuidString
    let endpoint = try #require(URL(string: "https://feedback.example.invalid/v1/feedback"))
    let destination = FeedbackDestination(
      endpointURL: endpoint,
      headers: ["X-Feedback-Test-ID": testID]
    )

    FeedbackStubURLProtocol.register(testID: testID) { _ in
      .http(statusCode: 202, data: Data("{\"ok\":true}".utf8), headers: [:])
    }
    defer { FeedbackStubURLProtocol.unregister(testID: testID) }

    let sender = FeedbackSender(session: FeedbackStubURLProtocol.makeIsolatedSession())
    let payload = FeedbackSubmissionPayload(
      category: .bug,
      message: "Voice button stayed grey after unlock.",
      replyEmail: "user@example.com",
      diagnosticsSummary: "App: EnviousWispr 0.1.0 (1)"
    )

    let outcome = await sender.send(payload, to: destination)
    #expect(outcome == .delivered)

    let recorded = FeedbackStubURLProtocol.recordedRequests(for: testID)
    #expect(recorded.count == 1)
    let req = try #require(recorded.first)
    #expect(req.httpMethod == "POST")
    #expect(req.headers["infer_ip"] == "never")
    #expect(req.headers["Content-Type"] == "application/json; charset=utf-8")

    let bodyData = try #require(req.bodyData)
    let bodyString = String(decoding: bodyData, as: UTF8.self)
    #expect(bodyString.contains("Voice button stayed grey after unlock."))
    #expect(bodyString.contains("user@example.com"))
    #expect(bodyString.contains("App: EnviousWispr 0.1.0 (1)"))
  }

  @Test("HTTP redirects are blocked without following Location", arguments: [302, 307])
  func redirectIsBlockedWithoutFollowingLocation(statusCode: Int) async throws {
    let testID = "redirect-\(statusCode)-\(UUID().uuidString)"
    let endpoint = try #require(URL(string: "https://feedback.example.invalid/v1/feedback"))
    let stealURL = try #require(URL(string: "https://redirect.invalid/steal"))
    let destination = FeedbackDestination(
      endpointURL: endpoint,
      headers: ["X-Feedback-Test-ID": testID]
    )

    FeedbackStubURLProtocol.register(testID: testID) { _ in
      .redirect(statusCode: statusCode, targetURL: stealURL)
    }
    defer { FeedbackStubURLProtocol.unregister(testID: testID) }

    let sender = FeedbackSender(session: FeedbackStubURLProtocol.makeIsolatedSession())
    let payload = FeedbackSubmissionPayload(category: .general, message: "Hello team")
    let outcome = await sender.send(payload, to: destination)

    #expect(outcome == .retryableFailure(reason: .redirectBlocked, retryAfterSeconds: nil))
    let recorded = FeedbackStubURLProtocol.recordedRequests(for: testID)
    #expect(recorded.count == 1)
    #expect(recorded.contains { $0.url?.host == "redirect.invalid" } == false)

    // Negative control: without RedirectBlockingDelegate, URLSession follows the redirect.
    let controlID = "redirect-control-\(statusCode)-\(UUID().uuidString)"
    FeedbackStubURLProtocol.register(testID: controlID) { req in
      if req.url?.host == "redirect.invalid" {
        return .http(statusCode: 200, data: Data(), headers: [:])
      }
      return .redirect(statusCode: statusCode, targetURL: stealURL)
    }
    defer { FeedbackStubURLProtocol.unregister(testID: controlID) }

    var controlReq = URLRequest(url: endpoint)
    controlReq.setValue(controlID, forHTTPHeaderField: "X-Feedback-Test-ID")
    let (_, controlResp) = try await FeedbackStubURLProtocol.makeIsolatedSession().data(
      for: controlReq
    )
    #expect((controlResp as? HTTPURLResponse)?.url?.host == "redirect.invalid")
    #expect(
      FeedbackStubURLProtocol.recordedRequests(for: controlID).contains {
        $0.url?.host == "redirect.invalid"
      }
    )
  }

  @Test("Outbox flush handles 200 delivery, 400/413 drop, and 429/5xx retry backoff")
  func outboxFlushSettlementRules() async throws {
    try await withTempOutbox { outbox, _ in
      let now = Date(timeIntervalSince1970: 1_800_000_000)
      let payload200 = FeedbackSubmissionPayload(category: .general, message: "Delivered item")
      let payload400 = FeedbackSubmissionPayload(category: .bug, message: "Bad request item")
      let payload413 = FeedbackSubmissionPayload(category: .bug, message: "Too large item")
      let payload429 = FeedbackSubmissionPayload(category: .feature, message: "Rate limited item")
      let payload503 = FeedbackSubmissionPayload(category: .general, message: "Server error item")

      for payload in [payload200, payload400, payload413, payload429, payload503] {
        try outbox.enqueue(payload, now: now)
      }

      let testID = "flush-\(UUID().uuidString)"
      let endpoint = try #require(URL(string: "https://feedback.example.invalid/v1/feedback"))
      let destination = FeedbackDestination(
        endpointURL: endpoint,
        headers: ["X-Feedback-Test-ID": testID]
      )

      FeedbackStubURLProtocol.register(testID: testID) { req in
        let body = req.bodyData.map { String(decoding: $0, as: UTF8.self) } ?? ""
        if body.contains("Delivered item") {
          return .http(statusCode: 200, data: Data(), headers: [:])
        }
        if body.contains("Bad request item") {
          return .http(statusCode: 400, data: Data(), headers: [:])
        }
        if body.contains("Too large item") {
          return .http(statusCode: 413, data: Data(), headers: [:])
        }
        if body.contains("Rate limited item") {
          return .http(statusCode: 429, data: Data(), headers: ["Retry-After": "120"])
        }
        return .http(statusCode: 503, data: Data(), headers: [:])
      }
      defer { FeedbackStubURLProtocol.unregister(testID: testID) }

      let sender = FeedbackSender(session: FeedbackStubURLProtocol.makeIsolatedSession())
      let report = try await sender.flush(outbox: outbox, to: destination, now: now)

      #expect(report == FeedbackFlushReport(deliveredCount: 1, droppedCount: 2, retriedCount: 2))

      let remaining = try outbox.records(now: now)
      #expect(remaining.count == 2)

      let r429 = try #require(remaining.first { $0.id == payload429.id })
      #expect(r429.attemptCount == 1)
      #expect(r429.nextAttemptAt == now.addingTimeInterval(120))

      let r503 = try #require(remaining.first { $0.id == payload503.id })
      #expect(r503.attemptCount == 1)
      #expect(r503.nextAttemptAt == now.addingTimeInterval(FeedbackOutbox.baseRetryDelay))

      // Before retry delay elapses, nothing is due.
      #expect(try outbox.dueRecords(now: now.addingTimeInterval(10)).isEmpty)
      // At +30s, 503 is due while 429 still waits until +120s.
      let dueAt30 = try outbox.dueRecords(now: now.addingTimeInterval(30))
      #expect(dueAt30.map(\.id) == [payload503.id])
    }
  }

  @Test("flush honors x-sentry-rate-limits and HTTP-date Retry-After relative to injected now")
  func rateLimitHeadersAndHTTPDateRelativeToNow() async throws {
    try await withTempOutbox { outbox, _ in
      // 2027-01-14 12:00:00 GMT
      let now = Date(timeIntervalSince1970: 1_799_928_000)
      let httpDateTarget = "Thu, 14 Jan 2027 12:01:30 GMT"  // +90s relative to `now`

      let payloadRateLimitHeader = FeedbackSubmissionPayload(
        category: .feature,
        message: "Rate limit header item"
      )
      let payloadHTTPDate = FeedbackSubmissionPayload(
        category: .bug,
        message: "HTTP date item"
      )
      try outbox.enqueue(payloadRateLimitHeader, now: now)
      try outbox.enqueue(payloadHTTPDate, now: now)

      let testID = "rate-limit-\(UUID().uuidString)"
      let endpoint = try #require(URL(string: "https://feedback.example.invalid/v1/feedback"))
      let destination = FeedbackDestination(
        endpointURL: endpoint,
        headers: ["X-Feedback-Test-ID": testID]
      )

      FeedbackStubURLProtocol.register(testID: testID) { req in
        let body = req.bodyData.map { String(decoding: $0, as: UTF8.self) } ?? ""
        if body.contains("Rate limit header item") {
          return .http(
            statusCode: 429,
            data: Data(),
            headers: [
              "Retry-After": "45",
              "x-sentry-rate-limits": "60:error:org:quota, 180:feedback:key:reason",
            ]
          )
        }
        return .http(
          statusCode: 503,
          data: Data(),
          headers: ["Retry-After": httpDateTarget]
        )
      }
      defer { FeedbackStubURLProtocol.unregister(testID: testID) }

      let sender = FeedbackSender(session: FeedbackStubURLProtocol.makeIsolatedSession())
      let report = try await sender.flush(outbox: outbox, to: destination, now: now)
      #expect(report == FeedbackFlushReport(deliveredCount: 0, droppedCount: 0, retriedCount: 2))

      let remaining = try outbox.records(now: now)
      let rateLimited = try #require(remaining.first { $0.id == payloadRateLimitHeader.id })
      #expect(rateLimited.nextAttemptAt == now.addingTimeInterval(180))

      let httpDated = try #require(remaining.first { $0.id == payloadHTTPDate.id })
      #expect(httpDated.nextAttemptAt == now.addingTimeInterval(90))
    }
  }

  @Test("mailtoURL formats category, message, optional email, and optional diagnostics")
  func mailtoFormattingIncludesPreviewedContentOnly() throws {
    let payload = FeedbackSubmissionPayload(
      category: .bug,
      message: "Keyboard mic icon stopped responding.",
      replyEmail: "me@example.com",
      diagnosticsSummary: "App: EnviousWispr 0.1.0 (1)\niOS: 26.2"
    )
    let url = try #require(payload.mailtoURL())
    #expect(url.scheme == "mailto")

    let parsed = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    #expect(parsed.path == FeedbackDestination.defaultSupportEmail)
    let items = Dictionary(
      uniqueKeysWithValues: (parsed.queryItems ?? []).map { ($0.name, $0.value ?? "") }
    )
    #expect(items["subject"] == "EnviousWispr iPhone: Bug report")
    let body = try #require(items["body"])
    #expect(body.contains("Category: Bug report"))
    #expect(body.contains("Keyboard mic icon stopped responding."))
    #expect(body.contains("Reply email: me@example.com"))
    #expect(body.contains("App: EnviousWispr 0.1.0 (1)"))
  }
}

private final class FeedbackStubURLProtocol: URLProtocol, @unchecked Sendable {
  enum ResponseAction: Sendable {
    case http(statusCode: Int, data: Data, headers: [String: String])
    case redirect(statusCode: Int, targetURL: URL)
  }

  struct RecordedRequest: Sendable {
    let url: URL?
    let httpMethod: String?
    let headers: [String: String]
    let bodyData: Data?
  }

  private final class RouteEntry: @unchecked Sendable {
    let handler: @Sendable (RecordedRequest) -> ResponseAction
    var requests: [RecordedRequest] = []

    init(handler: @escaping @Sendable (RecordedRequest) -> ResponseAction) {
      self.handler = handler
    }
  }

  private static let stateLock = OSAllocatedUnfairLock(initialState: [String: RouteEntry]())

  static func register(
    testID: String,
    handler: @escaping @Sendable (RecordedRequest) -> ResponseAction
  ) {
    stateLock.withLock { routes in
      routes[testID] = RouteEntry(handler: handler)
    }
  }

  static func unregister(testID: String) {
    _ = stateLock.withLock { routes in
      routes.removeValue(forKey: testID)
    }
  }

  static func recordedRequests(for testID: String) -> [RecordedRequest] {
    stateLock.withLock { routes in
      routes[testID]?.requests ?? []
    }
  }

  static func makeIsolatedSession() -> URLSession {
    let config = FeedbackSender.makeEphemeralSessionConfiguration()
    config.protocolClasses = [FeedbackStubURLProtocol.self]
    return URLSession(configuration: config)
  }

  override class func canInit(with request: URLRequest) -> Bool {
    request.value(forHTTPHeaderField: "X-Feedback-Test-ID") != nil
  }

  override class func canonicalRequest(for request: URLRequest) -> URLRequest {
    request
  }

  override func startLoading() {
    guard let testID = request.value(forHTTPHeaderField: "X-Feedback-Test-ID") else {
      client?.urlProtocol(self, didFailWithError: URLError(.badURL))
      return
    }

    let recorded = RecordedRequest(
      url: request.url,
      httpMethod: request.httpMethod,
      headers: request.allHTTPHeaderFields ?? [:],
      bodyData: Self.readBody(from: request)
    )

    let handler: (@Sendable (RecordedRequest) -> ResponseAction)? = Self.stateLock.withLock {
      routes in
      guard let entry = routes[testID] else { return nil }
      entry.requests.append(recorded)
      return entry.handler
    }

    guard let handler else {
      client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
      return
    }

    switch handler(recorded) {
    case .http(let statusCode, let data, let extraHeaders):
      guard let url = request.url else {
        client?.urlProtocol(self, didFailWithError: URLError(.badURL))
        return
      }
      var headers = ["Content-Type": "application/json"]
      for (k, v) in extraHeaders {
        headers[k] = v
      }
      guard
        let response = HTTPURLResponse(
          url: url,
          statusCode: statusCode,
          httpVersion: "HTTP/1.1",
          headerFields: headers
        )
      else {
        client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
        return
      }
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: data)
      client?.urlProtocolDidFinishLoading(self)

    case .redirect(let statusCode, let targetURL):
      guard let url = request.url,
        let redirectResponse = HTTPURLResponse(
          url: url,
          statusCode: statusCode,
          httpVersion: "HTTP/1.1",
          headerFields: ["Location": targetURL.absoluteString]
        )
      else {
        client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
        return
      }
      var redirectRequest = URLRequest(url: targetURL)
      redirectRequest.allHTTPHeaderFields = request.allHTTPHeaderFields
      client?.urlProtocol(
        self,
        wasRedirectedTo: redirectRequest,
        redirectResponse: redirectResponse
      )
      client?.urlProtocol(self, didReceive: redirectResponse, cacheStoragePolicy: .notAllowed)
      client?.urlProtocolDidFinishLoading(self)
    }
  }

  override func stopLoading() {}

  private static func readBody(from request: URLRequest) -> Data? {
    if let body = request.httpBody {
      return body
    }
    guard let stream = request.httpBodyStream else {
      return nil
    }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
      let read = stream.read(&buffer, maxLength: buffer.count)
      if read <= 0 { break }
      data.append(buffer, count: read)
    }
    return data
  }
}
