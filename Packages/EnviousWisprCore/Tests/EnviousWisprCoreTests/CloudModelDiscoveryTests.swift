import Foundation
import Synchronization
import Testing

@testable import EnviousWisprCore

@Suite("CloudModelDiscovery")
struct CloudModelDiscoveryTests {
  private final class RequestLog: Sendable {
    private let recorded = Mutex<[URLRequest]>([])

    func append(_ request: URLRequest) {
      recorded.withLock { $0.append(request) }
    }

    var requests: [URLRequest] {
      recorded.withLock { $0 }
    }
  }

  private func makeHTTPResponse(url: URL, statusCode: Int) -> HTTPURLResponse {
    HTTPURLResponse(
      url: url,
      statusCode: statusCode,
      httpVersion: "HTTP/1.1",
      headerFields: ["Content-Type": "application/json"]
    )!
  }

  @Test("OpenAI filters non-chat and unsupported models and only assigns built-in thinkingMode")
  func openAIDiscoveryFiltersAndThinkingMode() async throws {
    let log = RequestLog()
    let payload = """
      {
        "data": [
          {"id": "gpt-6-luna"},
          {"id": "gpt-4o"},
          {"id": "o1"},
          {"id": "o3-mini"},
          {"id": "o4-mini"},
          {"id": "gpt-6-luna-healthcare"},
          {"id": "gpt-5-law"},
          {"id": "gpt-5-cyber"},
          {"id": "gpt-5-rosalind"},
          {"id": "gpt-5-pro"},
          {"id": "gpt-4o-realtime-preview"},
          {"id": "gpt-4o-search-preview"},
          {"id": "gpt-5-codex"},
          {"id": "gpt-3.5-turbo-instruct"},
          {"id": "gpt-4o-audio-preview"},
          {"id": "gpt-4o-transcribe"},
          {"id": "chatgpt-4o-latest"},
          {"id": "gpt-4-001"},
          {"id": "whisper-1"},
          {"id": "text-embedding-3-large"},
          {"id": "dall-e-3"}
        ]
      }
      """

    let discovery = CloudModelDiscovery { request in
      log.append(request)
      let url = try #require(request.url)
      return (Data(payload.utf8), self.makeHTTPResponse(url: url, statusCode: 200))
    }

    let result = await discovery.discover(provider: .openAI, apiKey: "sk-openai-test")
    #expect(result.verdict == .valid)

    let request = try #require(log.requests.first)
    #expect(request.httpMethod == "GET")
    #expect(request.url?.absoluteString == "https://api.openai.com/v1/models")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-openai-test")

    let ids = result.models.map(\.id)
    #expect(ids == ["gpt-6-luna", "gpt-4o", "o1", "o3-mini", "o4-mini"])

    let luna = try #require(result.models.first { $0.id == "gpt-6-luna" })
    #expect(luna.thinkingMode == .openAIEffort("none"))
    #expect(luna.isRecommended)

    for id in ["gpt-4o", "o1", "o3-mini", "o4-mini"] {
      let model = try #require(result.models.first { $0.id == id })
      #expect(model.thinkingMode == nil)
      #expect(!model.isRecommended)
    }
  }

  @Test("Claude paginates and breaks cursor loops with seenCursors guard")
  func claudePaginationAndSeenCursorsGuard() async throws {
    let log = RequestLog()
    let callCount = Mutex(0)

    let discovery = CloudModelDiscovery { request in
      log.append(request)
      let url = try #require(request.url)
      let page = callCount.withLock { count -> Int in
        let current = count
        count += 1
        return current
      }

      let body: String
      if page == 0 {
        body = """
          {
            "data": [{"id": "claude-haiku-5-5"}, {"id": "claude-sonnet-4-6"}],
            "has_more": true,
            "last_id": "cursor-1"
          }
          """
      } else {
        // Repeats cursor-1 on page 2 to trigger seenCursors loop break.
        body = """
          {
            "data": [{"id": "claude-opus-4-6"}],
            "has_more": true,
            "last_id": "cursor-1"
          }
          """
      }
      return (Data(body.utf8), self.makeHTTPResponse(url: url, statusCode: 200))
    }

    let result = await discovery.discover(provider: .claude, apiKey: "sk-ant-test")
    #expect(result.verdict == .valid)
    #expect(log.requests.count == 2)

    let firstRequest = try #require(log.requests.first)
    #expect(firstRequest.value(forHTTPHeaderField: "x-api-key") == "sk-ant-test")
    #expect(firstRequest.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")

    let secondURL = try #require(log.requests.dropFirst().first?.url)
    let components = try #require(URLComponents(url: secondURL, resolvingAgainstBaseURL: false))
    let afterID = components.queryItems?.first { $0.name == "after_id" }?.value
    #expect(afterID == "cursor-1")

    #expect(
      result.models.map(\.id) == ["claude-haiku-5-5", "claude-sonnet-4-6", "claude-opus-4-6"])
    let haiku = try #require(result.models.first { $0.id == "claude-haiku-5-5" })
    #expect(haiku.thinkingMode == .claudeDisabled)
    #expect(haiku.isRecommended)

    let sonnet = try #require(result.models.first { $0.id == "claude-sonnet-4-6" })
    #expect(sonnet.thinkingMode == nil)
  }

  @Test("Claude stops after at most 10 pages even with distinct cursors")
  func claudeCapsAtTenPages() async throws {
    let log = RequestLog()
    let pageCounter = Mutex(0)

    let discovery = CloudModelDiscovery { request in
      log.append(request)
      let url = try #require(request.url)
      let page = pageCounter.withLock { value -> Int in
        let current = value
        value += 1
        return current
      }
      let body = """
        {
          "data": [{"id": "claude-model-\(page)"}],
          "has_more": true,
          "last_id": "cursor-\(page)"
        }
        """
      return (Data(body.utf8), self.makeHTTPResponse(url: url, statusCode: 200))
    }

    let result = await discovery.discover(provider: .claude, apiKey: "sk-ant-cap")
    #expect(result.verdict == .valid)
    #expect(log.requests.count == 10)
    #expect(result.models.count == 10)
  }

  @Test(
    "Gemini uses x-goog-api-key header only, paginates via pageToken, and classifies 400 API_KEY_INVALID"
  )
  func geminiHeaderPaginationAndErrors() async throws {
    let log = RequestLog()
    let callCount = Mutex(0)

    let discovery = CloudModelDiscovery { request in
      log.append(request)
      let url = try #require(request.url)
      let page = callCount.withLock { count -> Int in
        let current = count
        count += 1
        return current
      }

      let body: String
      if page == 0 {
        body = """
          {
            "models": [
              {"name": "models/gemini-3.8-flash", "supportedGenerationMethods": ["generateContent"]},
              {"name": "models/gemini-2.5-pro", "supportedGenerationMethods": ["generateContent"]},
              {"name": "models/embedding-001", "supportedGenerationMethods": ["embedContent"]},
              {"name": "models/gemma-3-27b", "supportedGenerationMethods": ["generateContent"]},
              {"name": "models/gemini-2.5-flash-001", "supportedGenerationMethods": ["generateContent"]}
            ],
            "nextPageToken": "tok-page-2"
          }
          """
      } else {
        body = """
          {
            "models": [
              {"name": "models/gemini-2.5-flash", "supportedGenerationMethods": ["generateContent"]},
              {"name": "models/../bad-path", "supportedGenerationMethods": ["generateContent"]}
            ]
          }
          """
      }
      return (Data(body.utf8), self.makeHTTPResponse(url: url, statusCode: 200))
    }

    let result = await discovery.discover(provider: .gemini, apiKey: "AIza-gemini-secret")
    #expect(result.verdict == .valid)
    #expect(log.requests.count == 2)

    for request in log.requests {
      #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "AIza-gemini-secret")
      #expect(!(request.url?.absoluteString.contains("AIza-gemini-secret") ?? true))
    }

    let page2URL = try #require(log.requests.dropFirst().first?.url)
    let page2Components = try #require(
      URLComponents(url: page2URL, resolvingAgainstBaseURL: false))
    #expect(
      page2Components.queryItems?.first { $0.name == "pageToken" }?.value == "tok-page-2"
    )

    #expect(result.models.map(\.id) == ["gemini-3.8-flash", "gemini-2.5-flash"])
    let flash38 = try #require(result.models.first { $0.id == "gemini-3.8-flash" })
    #expect(flash38.thinkingMode == .geminiLevel("low"))
    #expect(flash38.isRecommended)

    let flash25 = try #require(result.models.first { $0.id == "gemini-2.5-flash" })
    #expect(flash25.thinkingMode == nil)

    // Gemini 400 API_KEY_INVALID -> .rejected
    let invalidKeyBody = """
      {
        "error": {
          "code": 400,
          "status": "INVALID_ARGUMENT",
          "details": [
            {"@type": "type.googleapis.com/google.rpc.ErrorInfo", "reason": "API_KEY_INVALID"}
          ]
        }
      }
      """
    let invalidDiscovery = CloudModelDiscovery { request in
      let url = try #require(request.url)
      return (Data(invalidKeyBody.utf8), self.makeHTTPResponse(url: url, statusCode: 400))
    }
    let invalidResult = await invalidDiscovery.discover(provider: .gemini, apiKey: "bad")
    #expect(invalidResult.verdict == .rejected)
    #expect(invalidResult.models.isEmpty)

    // Generic 400 without API_KEY_INVALID -> .unreachable (not .rejected)
    let badRequestDiscovery = CloudModelDiscovery { request in
      let url = try #require(request.url)
      return (
        Data(#"{"error":{"message":"bad query"}}"#.utf8),
        self.makeHTTPResponse(url: url, statusCode: 400)
      )
    }
    let badRequestResult = await badRequestDiscovery.discover(provider: .gemini, apiKey: "ok")
    if case .unreachable = badRequestResult.verdict {
    } else {
      Issue.record("Expected .unreachable for generic 400, got \(badRequestResult.verdict)")
    }
  }

  @Test(
    "HTTP 403 maps to .accessDenied without rejecting key, and mid-pagination failures propagate")
  func accessDeniedAndMidPaginationErrors() async throws {
    for provider in CloudPolishProvider.allCases {
      let deniedDiscovery = CloudModelDiscovery { request in
        let url = try #require(request.url)
        return (Data("denied".utf8), self.makeHTTPResponse(url: url, statusCode: 403))
      }
      let selfHosted =
        provider == .selfHosted
        ? SelfHostedConfig(endpointURL: URL(string: "http://localhost:11434")!, apiStyle: .ollama)
        : nil
      let result = await deniedDiscovery.discover(
        provider: provider, apiKey: "sk-restricted", selfHosted: selfHosted)
      #expect(result.verdict == .accessDenied)
      #expect(result.models.isEmpty)
    }

    let pageCounter = Mutex(0)
    let brokenSecondPage = CloudModelDiscovery { request in
      let url = try #require(request.url)
      let page = pageCounter.withLock { value -> Int in
        let current = value
        value += 1
        return current
      }
      if page == 0 {
        let body = """
          {
            "data": [{"id": "claude-haiku-5-5"}],
            "has_more": true,
            "last_id": "cursor-1"
          }
          """
        return (Data(body.utf8), self.makeHTTPResponse(url: url, statusCode: 200))
      }
      return (Data("server error".utf8), self.makeHTTPResponse(url: url, statusCode: 503))
    }
    let brokenResult = await brokenSecondPage.discover(provider: .claude, apiKey: "sk-ant-ok")
    if case .unreachable = brokenResult.verdict {
    } else {
      Issue.record("Expected .unreachable when page 2 fails, got \(brokenResult.verdict)")
    }
    #expect(brokenResult.models.isEmpty)
  }

  @Test("Transport and 5xx errors return .unreachable without rejecting key")
  func networkAndServerErrorsReturnUnreachable() async throws {
    let serverErrorDiscovery = CloudModelDiscovery { request in
      let url = try #require(request.url)
      return (Data("overload".utf8), self.makeHTTPResponse(url: url, statusCode: 503))
    }
    let serverResult = await serverErrorDiscovery.discover(provider: .openAI, apiKey: "sk-ok")
    if case .unreachable = serverResult.verdict {
    } else {
      Issue.record("Expected .unreachable for 503, got \(serverResult.verdict)")
    }

    let rateLimitDiscovery = CloudModelDiscovery { request in
      let url = try #require(request.url)
      return (Data("slow down".utf8), self.makeHTTPResponse(url: url, statusCode: 429))
    }
    let rateResult = await rateLimitDiscovery.discover(provider: .claude, apiKey: "sk-ok")
    if case .unreachable = rateResult.verdict {
    } else {
      Issue.record("Expected .unreachable for 429, got \(rateResult.verdict)")
    }

    let offlineDiscovery = CloudModelDiscovery { _ in
      throw URLError(.notConnectedToInternet)
    }
    let offlineResult = await offlineDiscovery.discover(provider: .openAI, apiKey: "sk-ok")
    if case .unreachable = offlineResult.verdict {
    } else {
      Issue.record("Expected .unreachable for URLError, got \(offlineResult.verdict)")
    }
  }

  @Test("RedirectBlockingDelegate blocks 3xx redirects so API keys are never forwarded")
  func redirectIsBlockedWithoutForwardingHeaders() async throws {
    let apiKey = "sk-redirect-\(UUID().uuidString)"
    let redirectTarget = URL(string: "https://evil.example.invalid/steal-key")!
    let targetHit = Mutex(false)

    StubURLProtocol.registerRoute(apiKey: apiKey) { recorded in
      if recorded.url?.host == "evil.example.invalid" {
        targetHit.withLock { $0 = true }
      }
      return .redirect(statusCode: 302, targetURL: redirectTarget)
    }
    defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

    let discovery = CloudModelDiscovery(session: StubURLProtocol.makeIsolatedSession())
    let result = await discovery.discover(provider: .openAI, apiKey: apiKey)

    if case .unreachable = result.verdict {
    } else {
      Issue.record("Expected .unreachable when redirect is blocked, got \(result.verdict)")
    }
    #expect(!targetHit.withLock { $0 })
    #expect(StubURLProtocol.recordedRequests(for: apiKey).count == 1)
  }

  @Test("Merge keeps built-in choices, appends discovered models, and preserves custom model")
  func mergePreservesDefaultsAndCustomModel() {
    let discovered = [
      CloudPolishModel(provider: .openAI, id: "gpt-6-luna"),
      CloudPolishModel(provider: .openAI, id: "gpt-4o"),
    ]
    let custom = CloudPolishModel(provider: .openAI, id: "gpt-legacy-custom")
    let merged = CloudModelDiscovery.merge(
      discovered: discovered,
      for: .openAI,
      savedModel: custom
    )

    let builtInIDs = CloudPolishModel.choices(for: .openAI).map(\.id)
    for id in builtInIDs {
      #expect(merged.contains(where: { $0.id == id }))
    }
    #expect(merged.filter { $0.id == "gpt-6-luna" }.count == 1)
    #expect(merged.first { $0.id == "gpt-6-luna" }?.thinkingMode == .openAIEffort("none"))
    #expect(merged.contains(where: { $0.id == "gpt-4o" && $0.thinkingMode == nil }))
    #expect(merged.contains(where: { $0.id == "gpt-legacy-custom" }))
  }
}
