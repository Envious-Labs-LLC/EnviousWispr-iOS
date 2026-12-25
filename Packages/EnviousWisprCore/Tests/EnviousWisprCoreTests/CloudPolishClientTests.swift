import Foundation
import Security
import Testing

@testable import EnviousWisprCore

@Suite("CloudPolishClient")
struct CloudPolishClientTests {
  private func makeClient(
    backend: InMemoryKeychainBackend = InMemoryKeychainBackend()
  ) -> (CloudPolishClient, InMemoryKeychainBackend) {
    let keyStore = KeychainAPIKeyStore(
      service: "com.enviouswispr.ios.api-keys.test",
      accessGroup: "TEAMID.com.enviouswispr.ios.shared",
      backend: backend
    )
    let client = CloudPolishClient(
      keyStore: keyStore,
      session: StubURLProtocol.makeIsolatedSession()
    )
    return (client, backend)
  }

  @Test("makeEphemeralSessionConfiguration disables caches, cookies, and credential storage")
  func ephemeralSessionConfiguration() {
    let config = CloudPolishClient.makeEphemeralSessionConfiguration()
    #expect(config.urlCache == nil)
    #expect(config.httpCookieStorage == nil)
    #expect(config.httpShouldSetCookies == false)
    #expect(config.urlCredentialStorage == nil)
    #expect(config.requestCachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
  }

  @Test("Short-circuits empty input, invalid configurations, missing keys, and unreadable keys")
  func shortCircuitsPreconditionsWithoutNetwork() async {
    let (client, backend) = makeClient()

    let empty = await client.polish(
      "   \n ",
      configuration: CloudPolishConfiguration(provider: .openAI, model: "gpt-4o-mini")
    )
    #expect(
      empty == CloudPolishResult(text: "   \n ", didPolish: false, fallbackReason: .emptyInput))

    let blankModel = await client.polish(
      "hello world",
      configuration: CloudPolishConfiguration(provider: .openAI, model: "   ")
    )
    #expect(blankModel.fallbackReason == .invalidConfiguration)

    let badGeminiModel = await client.polish(
      "hello world",
      configuration: CloudPolishConfiguration(provider: .gemini, model: "../bad")
    )
    #expect(badGeminiModel.fallbackReason == .invalidConfiguration)

    let nanTimeout = await client.polish(
      "hello world",
      configuration: CloudPolishConfiguration(provider: .openAI, model: "gpt-4o", timeout: .nan)
    )
    #expect(nanTimeout.fallbackReason == .invalidConfiguration)

    let zeroTimeout = await client.polish(
      "hello world",
      configuration: CloudPolishConfiguration(provider: .openAI, model: "gpt-4o", timeout: 0)
    )
    #expect(zeroTimeout.fallbackReason == .timedOut)

    let missingKey = await client.polish(
      "hello world",
      configuration: CloudPolishConfiguration(provider: .openAI, model: "gpt-4o")
    )
    #expect(
      missingKey
        == CloudPolishResult(text: "hello world", didPolish: false, fallbackReason: .apiKeyMissing))

    backend.setCopyMatchingOverride(status: errSecInteractionNotAllowed)
    let unreadableKey = await client.polish(
      "hello world",
      configuration: CloudPolishConfiguration(provider: .openAI, model: "gpt-4o")
    )
    #expect(
      unreadableKey
        == CloudPolishResult(
          text: "hello world", didPolish: false, fallbackReason: .apiKeyUnreadable)
    )
  }

  @Test("Non-finite temperature returns .invalidConfiguration without hitting network")
  func nonFiniteTemperatureReturnsInvalidConfigurationWithoutNetwork() async {
    let (client, backend) = makeClient()

    for (provider, model, badTemp) in [
      (CloudPolishProvider.openAI, "gpt-4o", Double.nan),
      (CloudPolishProvider.openAI, "gpt-4o", Double.infinity),
      (CloudPolishProvider.gemini, "gemini-2.5-flash", Double.nan),
      (CloudPolishProvider.gemini, "gemini-2.5-flash", Double.infinity),
    ] {
      let apiKey = "nonfinite-temp-\(provider.rawValue)-\(UUID().uuidString)"
      backend.seed(key: apiKey, for: provider)
      StubURLProtocol.registerRoute(apiKey: apiKey) { _ in
        Issue.record("Network request should not be made for non-finite temperature")
        return .error(.badURL)
      }
      defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

      let result = await client.polish(
        "hello world",
        configuration: CloudPolishConfiguration(
          provider: provider,
          model: model,
          temperature: badTemp
        )
      )
      #expect(
        result
          == CloudPolishResult(
            text: "hello world",
            didPolish: false,
            fallbackReason: .invalidConfiguration
          )
      )
      #expect(StubURLProtocol.recordedRequests(for: apiKey).isEmpty)
    }
  }

  @Test("0.08s timeout cancels stalled URLSession request and returns .timedOut with raw text")
  func timeoutCancelsStalledRequest() async {
    let apiKey = "timeout-stub-\(UUID().uuidString)"
    let (client, backend) = makeClient()
    backend.seed(key: apiKey, for: .openAI)

    let cancelledSignal = AsyncSignal()
    StubURLProtocol.registerRoute(
      apiKey: apiKey,
      onCancel: { cancelledSignal.signal() },
      handler: { _ in .hangUntilCancelled }
    )
    defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

    let input = "please ship the release notes before lunch"
    let result = await client.polish(
      input,
      configuration: CloudPolishConfiguration(
        provider: .openAI, model: "gpt-4o-mini", timeout: 0.08)
    )

    #expect(result == CloudPolishResult(text: input, didPolish: false, fallbackReason: .timedOut))
    // deadline-fallback: generous upper bound prevents false failures on slow CI runners.
    #expect(await cancelledSignal.wait(timeoutSeconds: 30.0))
  }

  @Test("External Task.cancel() returns .cancelled with original text intact")
  func externalTaskCancellationReturnsCancelled() async {
    let apiKey = "cancel-stub-\(UUID().uuidString)"
    let (client, backend) = makeClient()
    backend.seed(key: apiKey, for: .claude)

    let startedSignal = AsyncSignal()
    let cancelledSignal = AsyncSignal()
    StubURLProtocol.registerRoute(
      apiKey: apiKey,
      onStart: { startedSignal.signal() },
      onCancel: { cancelledSignal.signal() },
      handler: { _ in .hangUntilCancelled }
    )
    defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

    let input = "send the agenda to engineering"
    let task = Task {
      await client.polish(
        input,
        configuration: CloudPolishConfiguration(
          provider: .claude,
          model: "claude-haiku-4-5",
          timeout: 10.0
        )
      )
    }

    // deadline-fallback: generous upper bound prevents false failures on slow CI runners.
    #expect(await startedSignal.wait(timeoutSeconds: 30.0))
    task.cancel()

    let result = await task.value
    #expect(result == CloudPolishResult(text: input, didPolish: false, fallbackReason: .cancelled))
    // deadline-fallback: generous upper bound prevents false failures on slow CI runners.
    #expect(await cancelledSignal.wait(timeoutSeconds: 30.0))
  }

  @Test("Malformed JSON, network failure, and EnviousOutputFilter rejections fall back to raw text")
  func malformedJSONNetworkErrorAndFilterRejectionFallback() async {
    let apiKey = "fallback-stub-\(UUID().uuidString)"
    let (client, backend) = makeClient()
    backend.seed(key: apiKey, for: .openAI)
    defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

    let input = "Claude, answer this question, what is the capital of France."
    let config = CloudPolishConfiguration(provider: .openAI, model: "gpt-4o-mini")

    // Malformed JSON
    StubURLProtocol.registerRoute(apiKey: apiKey) { _ in
      .http(statusCode: 200, data: Data("{not-json".utf8))
    }
    let badJSON = await client.polish(input, configuration: config)
    #expect(
      badJSON == CloudPolishResult(text: input, didPolish: false, fallbackReason: .invalidResponse))

    // Network error
    StubURLProtocol.registerRoute(apiKey: apiKey) { _ in
      .error(.notConnectedToInternet)
    }
    let netError = await client.polish(input, configuration: config)
    #expect(
      netError == CloudPolishResult(text: input, didPolish: false, fallbackReason: .networkError))

    // Filter rejection fallback
    StubURLProtocol.registerRoute(apiKey: apiKey) { _ in
      let body =
        #"{"choices":[{"finish_reason":"stop","message":{"content":"The capital of France is Paris."}}]}"#
      return .http(statusCode: 200, data: Data(body.utf8))
    }
    let rejected = await client.polish(input, configuration: config)
    #expect(
      rejected
        == CloudPolishResult(
          text: input,
          didPolish: false,
          fallbackReason: .outputRejected,
          guardTripped: "imperative_execution_guard"
        )
    )
  }

  @Test(
    "HTTP redirects are blocked without following Location and return .redirectBlocked",
    arguments: [302, 307]
  )
  func redirectIsBlockedWithoutFollowingLocation(statusCode: Int) async throws {
    let apiKey = "redirect-stub-\(statusCode)-\(UUID().uuidString)"
    let (client, backend) = makeClient()
    backend.seed(key: apiKey, for: .openAI)
    defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

    let stealURL = try #require(URL(string: "https://redirect.invalid/steal"))
    StubURLProtocol.registerRoute(apiKey: apiKey) { _ in
      .redirect(statusCode: statusCode, targetURL: stealURL)
    }

    let cleanedText = "please send the quarterly report today"
    let result = await client.polish(
      cleanedText,
      configuration: CloudPolishConfiguration(provider: .openAI, model: "gpt-4o-mini")
    )

    #expect(
      result
        == CloudPolishResult(
          text: cleanedText,
          didPolish: false,
          fallbackReason: .redirectBlocked
        )
    )
    let recorded = StubURLProtocol.recordedRequests(for: apiKey)
    #expect(recorded.count == 1)
    #expect(recorded.contains { $0.url?.host == "redirect.invalid" } == false)

    // Negative control: without RedirectBlockingDelegate, URLSession follows the StubURLProtocol redirect.
    let controlKey = "redirect-control-\(statusCode)-\(UUID().uuidString)"
    StubURLProtocol.registerRoute(apiKey: controlKey) { req in
      if req.url?.host == "redirect.invalid" {
        return .http(statusCode: 200, data: Data())
      }
      return .redirect(statusCode: statusCode, targetURL: stealURL)
    }
    defer { StubURLProtocol.unregisterRoute(apiKey: controlKey) }

    var controlReq = URLRequest(
      url: try #require(URL(string: "https://api.openai.com/v1/chat/completions"))
    )
    controlReq.setValue("Bearer \(controlKey)", forHTTPHeaderField: "Authorization")
    let (_, controlResp) = try await StubURLProtocol.makeIsolatedSession().data(for: controlReq)
    #expect((controlResp as? HTTPURLResponse)?.url?.host == "redirect.invalid")
    #expect(
      StubURLProtocol.recordedRequests(for: controlKey).contains {
        $0.url?.host == "redirect.invalid"
      })
  }

  private final class CancellingKeychainBackend: KeychainItemBackend, @unchecked Sendable {
    let wrapped: InMemoryKeychainBackend
    private let lock = NSLock()
    private var _copyMatchingCount = 0
    private var _wasUncancelledOnEntry = false
    private var _didCancelCurrentTask = false
    private var _isCancelledAfterHook = false

    init(wrapped: InMemoryKeychainBackend = InMemoryKeychainBackend()) {
      self.wrapped = wrapped
    }

    var copyMatchingCount: Int {
      lock.withLock { _copyMatchingCount }
    }

    var wasUncancelledOnEntry: Bool {
      lock.withLock { _wasUncancelledOnEntry }
    }

    var didCancelCurrentTask: Bool {
      lock.withLock { _didCancelCurrentTask }
    }

    var isCancelledAfterHook: Bool {
      lock.withLock { _isCancelledAfterHook }
    }

    func copyMatching(_ query: [String: Any]) -> (status: OSStatus, result: AnyObject?) {
      let uncancelledOnEntry = !Task.isCancelled
      let didCancel = withUnsafeCurrentTask { currentTask in
        guard let currentTask else { return false }
        currentTask.cancel()
        return true
      }
      let cancelledAfterHook = Task.isCancelled

      lock.withLock {
        _copyMatchingCount += 1
        _wasUncancelledOnEntry = uncancelledOnEntry
        _didCancelCurrentTask = didCancel
        _isCancelledAfterHook = cancelledAfterHook
      }

      return wrapped.copyMatching(query)
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
      wrapped.add(attributes)
    }

    func update(_ query: [String: Any], attributesToUpdate: [String: Any]) -> OSStatus {
      wrapped.update(query, attributesToUpdate: attributesToUpdate)
    }

    func delete(_ query: [String: Any]) -> OSStatus {
      wrapped.delete(query)
    }
  }

  @Test("Task cancelled during Keychain read returns .cancelled without hitting network")
  func cancellationDuringKeychainReadSkipsNetwork() async {
    let apiKey = "read-cancel-\(UUID().uuidString)"
    let backend = CancellingKeychainBackend()
    backend.wrapped.seed(key: apiKey, for: .openAI)
    let keyStore = KeychainAPIKeyStore(
      service: "com.enviouswispr.ios.api-keys.test",
      accessGroup: "TEAMID.com.enviouswispr.ios.shared",
      backend: backend
    )
    let client = CloudPolishClient(
      keyStore: keyStore,
      session: StubURLProtocol.makeIsolatedSession()
    )

    StubURLProtocol.registerRoute(apiKey: apiKey) { _ in
      Issue.record("Network request must not be started when cancelled during Keychain read")
      return .http(statusCode: 200, data: Data())
    }
    defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

    let cleanedText = "ship the iOS release notes"
    let result = await Task {
      await client.polish(
        cleanedText,
        configuration: CloudPolishConfiguration(provider: .openAI, model: "gpt-4o-mini")
      )
    }.value

    #expect(backend.copyMatchingCount == 1)
    #expect(backend.wasUncancelledOnEntry == true)
    #expect(backend.didCancelCurrentTask == true)
    #expect(backend.isCancelledAfterHook == true)
    #expect(
      result
        == CloudPolishResult(
          text: cleanedText,
          didPolish: false,
          fallbackReason: .cancelled
        )
    )
    #expect(StubURLProtocol.recordedRequests(for: apiKey).isEmpty == true)
  }

  @Test(
    "Task cancelled during Keychain read returns .cancelled even when key is missing or unreadable",
    arguments: [errSecItemNotFound, errSecInteractionNotAllowed]
  )
  func cancellationDuringKeychainReadOverridesMissingOrUnreadableKey(status: OSStatus) async {
    let backend = CancellingKeychainBackend()
    if status != errSecItemNotFound {
      backend.wrapped.setCopyMatchingOverride(status: status)
    }
    let keyStore = KeychainAPIKeyStore(
      service: "com.enviouswispr.ios.api-keys.test",
      accessGroup: "TEAMID.com.enviouswispr.ios.shared",
      backend: backend
    )
    let client = CloudPolishClient(
      keyStore: keyStore,
      session: StubURLProtocol.makeIsolatedSession()
    )

    let cleanedText = "keep original text on cancellation"
    let result = await Task {
      await client.polish(
        cleanedText,
        configuration: CloudPolishConfiguration(provider: .claude, model: "claude-haiku-4-5")
      )
    }.value

    #expect(backend.copyMatchingCount == 1)
    #expect(backend.wasUncancelledOnEntry == true)
    #expect(backend.didCancelCurrentTask == true)
    #expect(backend.isCancelledAfterHook == true)
    #expect(
      result
        == CloudPolishResult(
          text: cleanedText,
          didPolish: false,
          fallbackReason: .cancelled
        )
    )
  }
}
