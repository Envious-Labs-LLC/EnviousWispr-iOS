import Foundation
import Security
import Testing

@testable import EnviousWisprCore

private final class SelfHostedStubURLProtocol: URLProtocol, @unchecked Sendable {
  enum ResponseAction: Sendable {
    case http(statusCode: Int, contentType: String = "application/json", data: Data)
    case redirect(statusCode: Int, targetURL: URL)
    case error(URLError.Code)
  }

  struct RecordedRequest: @unchecked Sendable {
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

  private static let lock = NSLock()
  nonisolated(unsafe) private static var routes: [String: RouteEntry] = [:]

  static func registerRoute(
    marker: String,
    handler: @escaping @Sendable (RecordedRequest) -> ResponseAction
  ) {
    lock.withLock {
      routes[marker] = RouteEntry(handler: handler)
    }
  }

  static func unregisterRoute(marker: String) {
    _ = lock.withLock {
      routes.removeValue(forKey: marker)
    }
  }

  static func recordedRequests(for marker: String) -> [RecordedRequest] {
    lock.withLock {
      routes[marker]?.requests ?? []
    }
  }

  static func makeIsolatedSession() -> URLSession {
    let configuration = CloudPolishClient.makeEphemeralSessionConfiguration()
    configuration.protocolClasses = [SelfHostedStubURLProtocol.self]
    return URLSession(configuration: configuration)
  }

  override class func canInit(with request: URLRequest) -> Bool {
    matchingMarker(for: request.url) != nil
  }

  override class func canonicalRequest(for request: URLRequest) -> URLRequest {
    request
  }

  override func startLoading() {
    guard let marker = Self.matchingMarker(for: request.url) else {
      client?.urlProtocol(self, didFailWithError: URLError(.badURL))
      return
    }
    let recorded = RecordedRequest(
      url: request.url,
      httpMethod: request.httpMethod,
      headers: request.allHTTPHeaderFields ?? [:],
      bodyData: Self.readBody(from: request)
    )
    let entry = Self.lock.withLock { () -> RouteEntry? in
      guard let found = Self.routes[marker] else { return nil }
      found.requests.append(recorded)
      return found
    }
    guard let entry else {
      client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
      return
    }
    switch entry.handler(recorded) {
    case .http(let statusCode, let contentType, let data):
      guard let url = request.url,
        let response = HTTPURLResponse(
          url: url,
          statusCode: statusCode,
          httpVersion: "HTTP/1.1",
          headerFields: ["Content-Type": contentType]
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
        self, wasRedirectedTo: redirectRequest, redirectResponse: redirectResponse)
      client?.urlProtocol(self, didReceive: redirectResponse, cacheStoragePolicy: .notAllowed)
      client?.urlProtocolDidFinishLoading(self)

    case .error(let code):
      client?.urlProtocol(self, didFailWithError: URLError(code))
    }
  }

  override func stopLoading() {}

  private static func matchingMarker(for url: URL?) -> String? {
    guard let path = url?.path else { return nil }
    return lock.withLock {
      routes.keys.first { path.contains($0) }
    }
  }

  private static func readBody(from request: URLRequest) -> Data? {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return nil }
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

@Suite("SelfHostedPolish")
struct SelfHostedPolishTests {
  private func makeKeyStore(
    key: String? = nil,
    overrideStatus: OSStatus? = nil
  ) -> KeychainAPIKeyStore {
    let backend = InMemoryKeychainBackend()
    let service = "com.enviouswispr.ios.selfhosted-test.\(UUID().uuidString)"
    let accessGroup = "TEAMID.com.enviouswispr.ios.selfhosted-test"
    if let key {
      backend.seed(key: key, for: .selfHosted, service: service, accessGroup: accessGroup)
    }
    if let overrideStatus {
      backend.setCopyMatchingOverride(status: overrideStatus)
    }
    return KeychainAPIKeyStore(service: service, accessGroup: accessGroup, backend: backend)
  }

  // MARK: - Endpoint Validation

  @Test(
    "Allows HTTPS anywhere valid and HTTP only for ATS-exempt local/LAN hosts",
    arguments: [
      "https://llm.example.com",
      "https://100.64.0.1:11434",
      "https://100.127.255.254/ollama",
      "https://macmini.tailnet.ts.net",
      "http://localhost:11434",
      "http://127.0.0.1:11434",
      "http://127.10.20.30:8080",
      "http://[::1]:11434",
      "http://studio.local:11434",
      "http://10.0.0.12:11434",
      "http://172.16.0.1:11434",
      "http://172.31.255.254:11434",
      "http://192.168.1.42:11434",
      "http://169.254.1.20:11434",
      "http://[fe80::1]:11434",
      "http://[fc00::1]:11434",
      "http://[fd12:3456:789a::1]:11434",
      "http://[::ffff:127.0.0.1]:11434",
      "http://[::ffff:192.168.1.10]:11434",
      "http://[::ffff:169.254.5.5]:11434",
    ]
  )
  func endpointValidationAllowsValidTargets(raw: String) throws {
    let result = SelfHostedEndpointValidator.validate(raw)
    guard case .success(let url) = result else {
      Issue.record("Expected success for \(raw), got \(result)")
      return
    }
    #expect(!url.absoluteString.hasSuffix("/"))
  }

  @Test(
    "Rejects HTTP on CGNAT, Tailscale, and public hosts plus malformed or unspecified URLs",
    arguments: [
      ("", SelfHostedEndpointValidationError.empty),
      ("   \n ", SelfHostedEndpointValidationError.empty),
      ("localhost:11434", SelfHostedEndpointValidationError.unsupportedScheme),
      ("ftp://localhost:11434", SelfHostedEndpointValidationError.unsupportedScheme),
      ("https://user:pass@example.com", SelfHostedEndpointValidationError.userinfoNotAllowed),
      ("http://user@localhost:11434", SelfHostedEndpointValidationError.userinfoNotAllowed),
      ("https://example.com?token=1", SelfHostedEndpointValidationError.queryOrFragmentNotAllowed),
      ("https://example.com#section", SelfHostedEndpointValidationError.queryOrFragmentNotAllowed),
      ("https://", SelfHostedEndpointValidationError.missingHost),
      ("http://0.0.0.0:11434", SelfHostedEndpointValidationError.unspecifiedAddressNotAllowed),
      ("https://0.0.0.0:11434", SelfHostedEndpointValidationError.unspecifiedAddressNotAllowed),
      ("http://[::]:11434", SelfHostedEndpointValidationError.unspecifiedAddressNotAllowed),
      ("https://[::]:11434", SelfHostedEndpointValidationError.unspecifiedAddressNotAllowed),
      (
        "https://[::ffff:0.0.0.0]:11434",
        SelfHostedEndpointValidationError.unspecifiedAddressNotAllowed
      ),
      ("http://100.64.0.1:11434", SelfHostedEndpointValidationError.httpNotAllowedForRemoteHost),
      (
        "http://100.100.100.100:11434",
        SelfHostedEndpointValidationError.httpNotAllowedForRemoteHost
      ),
      (
        "http://mac.tailnet.ts.net:11434",
        SelfHostedEndpointValidationError.httpNotAllowedForRemoteHost
      ),
      (
        "http://mac.tailnet.ts.net.:11434",
        SelfHostedEndpointValidationError.httpNotAllowedForRemoteHost
      ),
      (
        "http://[::ffff:100.64.0.1]:11434",
        SelfHostedEndpointValidationError.httpNotAllowedForRemoteHost
      ),
      ("http://172.15.0.1:11434", SelfHostedEndpointValidationError.httpNotAllowedForRemoteHost),
      ("http://172.32.0.1:11434", SelfHostedEndpointValidationError.httpNotAllowedForRemoteHost),
      ("http://8.8.8.8:11434", SelfHostedEndpointValidationError.httpNotAllowedForRemoteHost),
      (
        "http://ollama.example.com:11434",
        SelfHostedEndpointValidationError.httpNotAllowedForRemoteHost
      ),
    ]
  )
  func endpointValidationRejectsDisallowedTargets(
    raw: String,
    expected: SelfHostedEndpointValidationError
  ) {
    #expect(SelfHostedEndpointValidator.validate(raw) == .failure(expected))
  }

  @Test("Subpath normalization strips trailing slashes and appends API endpoints cleanly")
  func subpathNormalization() throws {
    let normalized = try SelfHostedEndpointValidator.validate(
      "https://HOST.Example.com/ollama///"
    ).get()
    #expect(normalized.absoluteString == "https://host.example.com/ollama")

    #expect(
      SelfHostedEndpointValidator.endpointURL(base: normalized, appendingPath: "/api/chat")?
        .absoluteString == "https://host.example.com/ollama/api/chat"
    )
    #expect(
      SelfHostedEndpointValidator.endpointURL(base: normalized, appendingPath: "/api/tags")?
        .absoluteString == "https://host.example.com/ollama/api/tags"
    )
    #expect(
      SelfHostedEndpointValidator.endpointURL(
        base: normalized, appendingPath: "/v1/chat/completions"
      )?.absoluteString == "https://host.example.com/ollama/v1/chat/completions"
    )
    #expect(
      SelfHostedEndpointValidator.endpointURL(base: normalized, appendingPath: "/v1/models")?
        .absoluteString == "https://host.example.com/ollama/v1/models"
    )
  }

  @Test("Origin comparison treats default ports as equal and detects scheme/host/port changes")
  func originComparison() {
    let a = URL(string: "https://llm.example.com/one")
    let b = URL(string: "https://llm.example.com:443/two")
    let c = URL(string: "https://llm.example.com:8443/one")
    let d = URL(string: "http://localhost:11434")
    #expect(SelfHostedEndpointValidator.hasSameOrigin(a, b))
    #expect(!SelfHostedEndpointValidator.hasSameOrigin(a, c))
    #expect(!SelfHostedEndpointValidator.hasSameOrigin(a, d))
    #expect(!SelfHostedEndpointValidator.hasSameOrigin(a, nil))
    #expect(SelfHostedEndpointValidator.hasSameOrigin(nil, nil))
  }

  // MARK: - SelfHostedConnector Wire Format & Thinking Parity

  @Test("Ollama request omits think key when not thinking and sends think=low when supported")
  func ollamaThinkingPayloadParity() throws {
    let base = URL(string: "https://host.example.com/ollama")!
    let connector = SelfHostedConnector(style: .ollama)

    let nonThinkingConfig = CloudPolishConfiguration(
      provider: .selfHosted,
      model: "llama3.2:latest",
      selfHostedConfig: SelfHostedConfig(endpointURL: base, apiStyle: .ollama),
      selfHostedSupportsThinking: false
    )
    let nonThinkingReq = try connector.makeRequest(
      apiKey: "",
      prompt: (system: "sys", user: "usr"),
      configuration: nonThinkingConfig
    )
    #expect(nonThinkingReq.url?.absoluteString == "https://host.example.com/ollama/api/chat")
    #expect(nonThinkingReq.value(forHTTPHeaderField: "Authorization") == nil)
    let nonThinkingData = try #require(nonThinkingReq.httpBody)
    let nonThinkingBody = try #require(
      try JSONSerialization.jsonObject(with: nonThinkingData) as? [String: Any]
    )
    #expect(nonThinkingBody["stream"] as? Bool == false)
    #expect(nonThinkingBody["think"] == nil)

    let thinkingConfig = CloudPolishConfiguration(
      provider: .selfHosted,
      model: "qwen3:8b",
      maxOutputTokens: 256,
      temperature: 0.1,
      selfHostedConfig: SelfHostedConfig(endpointURL: base, apiStyle: .ollama),
      selfHostedSupportsThinking: true
    )
    let thinkingReq = try connector.makeRequest(
      apiKey: "optional-secret",
      prompt: (system: "sys", user: "usr"),
      configuration: thinkingConfig
    )
    #expect(thinkingReq.value(forHTTPHeaderField: "Authorization") == "Bearer optional-secret")
    let thinkingData = try #require(thinkingReq.httpBody)
    let thinkingBody = try #require(
      try JSONSerialization.jsonObject(with: thinkingData) as? [String: Any]
    )
    #expect(thinkingBody["stream"] as? Bool == false)
    #expect(thinkingBody["think"] as? String == "low")
    let options = try #require(thinkingBody["options"] as? [String: Any])
    #expect(options["num_predict"] as? Int == 256)
    #expect(options["temperature"] as? Double == 0.1)
  }

  @Test("OpenAI-compatible request serializes /v1/chat/completions and optional Bearer header")
  func openAICompatibleRequestShape() throws {
    let base = URL(string: "http://192.168.1.50:1234/")!
    let connector = SelfHostedConnector(style: .openAICompatible)
    let config = CloudPolishConfiguration(
      provider: .selfHosted,
      model: "qwen2.5-7b-instruct",
      maxOutputTokens: 200,
      selfHostedConfig: SelfHostedConfig(endpointURL: base, apiStyle: .openAICompatible)
    )
    let request = try connector.makeRequest(
      apiKey: "",
      prompt: (system: "sys", user: "usr"),
      configuration: config
    )
    #expect(request.url?.absoluteString == "http://192.168.1.50:1234/v1/chat/completions")
    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)

    let bodyData = try #require(request.httpBody)
    let body = try #require(
      try JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
    )
    #expect(body["model"] as? String == "qwen2.5-7b-instruct")
    #expect(body["max_tokens"] as? Int == 200)
    let messages = try #require(body["messages"] as? [[String: String]])
    #expect(
      messages == [["role": "system", "content": "sys"], ["role": "user", "content": "usr"]])
  }

  @Test(
    "HTTP status and HTML proxy error mapping",
    arguments: [
      (
        401, "application/json", #"{"error":"unauthorized"}"#,
        CloudPolishFallbackReason.apiKeyRejected
      ),
      (403, "application/json", #"{"error":"forbidden"}"#, CloudPolishFallbackReason.accessDenied),
      (
        404, "application/json", #"{"error":"not found"}"#,
        CloudPolishFallbackReason.modelUnavailable
      ),
      (429, "application/json", #"{"error":"rate limit"}"#, CloudPolishFallbackReason.rateLimited),
      (
        502, "text/html", "<html><body>502 Bad Gateway</body></html>",
        CloudPolishFallbackReason.providerServerError
      ),
      (
        200, "text/html", "<html><body>Sign in</body></html>",
        CloudPolishFallbackReason.invalidResponse
      ),
    ]
  )
  func httpAndHTMLErrorMapping(
    statusCode: Int,
    contentType: String,
    body: String,
    expected: CloudPolishFallbackReason
  ) {
    _ = contentType
    for style in SelfHostedAPIStyle.allCases {
      let connector = SelfHostedConnector(style: style)
      #expect(throws: ProviderConnectorError(expected)) {
        _ = try connector.parseResponse(statusCode: statusCode, data: Data(body.utf8))
      }
    }
  }

  @Test("Strips closed <think> blocks and rejects unclosed thinking-only output")
  func stripsThinkBlocks() throws {
    let ollama = SelfHostedConnector(style: .ollama)
    let closedPayload =
      #"{"message":{"role":"assistant","content":"<think>\nplan step\n</think>\nMeet me at noon."},"done":true}"#
    #expect(
      try ollama.parseResponse(statusCode: 200, data: Data(closedPayload.utf8))
        == "Meet me at noon."
    )

    let openAI = SelfHostedConnector(style: .openAICompatible)
    let openAIClosed =
      #"{"choices":[{"finish_reason":"stop","message":{"content":"<THINK>reasoning</THINK>  Ship it today. "}}]}"#
    #expect(
      try openAI.parseResponse(statusCode: 200, data: Data(openAIClosed.utf8)) == "Ship it today."
    )

    let unclosedOnly =
      #"{"message":{"role":"assistant","content":"<think>still thinking without answer"},"done":true}"#
    #expect(throws: ProviderConnectorError(.emptyResponse)) {
      _ = try ollama.parseResponse(statusCode: 200, data: Data(unclosedOnly.utf8))
    }
  }

  // MARK: - Key-Optional End-to-End Round-Trips & Redirect Blocking

  @Test("CloudPolishClient works without API key for self-hosted and blocks redirects")
  func clientUnauthenticatedRoundTripAndRedirectBlock() async throws {
    let marker = "sh-test-\(UUID().uuidString)"
    let endpoint = try #require(URL(string: "http://localhost:11434/\(marker)"))
    let keyStore = makeKeyStore(key: nil)
    let client = CloudPolishClient(
      keyStore: keyStore,
      session: SelfHostedStubURLProtocol.makeIsolatedSession()
    )

    SelfHostedStubURLProtocol.registerRoute(marker: marker) { _ in
      let body =
        #"{"message":{"role":"assistant","content":"<think>hidden</think>\nPlease send the update today."},"done":true}"#
      return .http(statusCode: 200, data: Data(body.utf8))
    }
    defer { SelfHostedStubURLProtocol.unregisterRoute(marker: marker) }

    let config = CloudPolishConfiguration(
      provider: .selfHosted,
      model: "qwen3:8b",
      selfHostedConfig: SelfHostedConfig(endpointURL: endpoint, apiStyle: .ollama),
      selfHostedSupportsThinking: true
    )
    let result = await client.polish("please send the update today", configuration: config)
    #expect(result.didPolish)
    #expect(result.text == "Please send the update today.")
    let recorded = try #require(SelfHostedStubURLProtocol.recordedRequests(for: marker).first)
    #expect(recorded.headers["Authorization"] == nil)

    // Redirect is blocked even on unauthenticated self-hosted requests.
    let redirectMarker = "sh-redir-\(UUID().uuidString)"
    let redirectEndpoint = try #require(URL(string: "http://localhost:11434/\(redirectMarker)"))
    SelfHostedStubURLProtocol.registerRoute(marker: redirectMarker) { _ in
      .redirect(statusCode: 302, targetURL: URL(string: "https://evil.example.invalid/capture")!)
    }
    defer { SelfHostedStubURLProtocol.unregisterRoute(marker: redirectMarker) }

    let redirectResult = await client.polish(
      "please send the update today",
      configuration: CloudPolishConfiguration(
        provider: .selfHosted,
        model: "qwen3:8b",
        selfHostedConfig: SelfHostedConfig(endpointURL: redirectEndpoint, apiStyle: .ollama)
      )
    )
    #expect(redirectResult.didPolish == false)
    #expect(redirectResult.fallbackReason == .redirectBlocked)
    #expect(SelfHostedStubURLProtocol.recordedRequests(for: redirectMarker).count == 1)
  }

  @Test("CloudPolishClient fails cleanly on unreadable Keychain or missing selfHostedConfig")
  func clientFailsOnUnreadableKeyOrMissingConfig() async throws {
    let endpoint = try #require(URL(string: "http://localhost:11434"))
    let unreadableClient = CloudPolishClient(
      keyStore: makeKeyStore(overrideStatus: errSecInteractionNotAllowed),
      session: SelfHostedStubURLProtocol.makeIsolatedSession()
    )
    let unreadableResult = await unreadableClient.polish(
      "hello world today",
      configuration: CloudPolishConfiguration(
        provider: .selfHosted,
        model: "llama3.2",
        selfHostedConfig: SelfHostedConfig(endpointURL: endpoint, apiStyle: .ollama)
      )
    )
    #expect(unreadableResult.fallbackReason == .apiKeyUnreadable)

    let missingConfigClient = CloudPolishClient(
      keyStore: makeKeyStore(key: nil),
      session: SelfHostedStubURLProtocol.makeIsolatedSession()
    )
    let missingConfigResult = await missingConfigClient.polish(
      "hello world today",
      configuration: CloudPolishConfiguration(
        provider: .selfHosted,
        model: "llama3.2",
        selfHostedConfig: nil
      )
    )
    #expect(missingConfigResult.fallbackReason == .invalidConfiguration)
  }

  // MARK: - Discovery & AliasSuggester

  @Test(
    "CloudModelDiscovery parses Ollama /api/tags capabilities and OpenAI /v1/models without key")
  func discoveryOllamaAndOpenAICompatible() async throws {
    let ollamaMarker = "disc-ollama-\(UUID().uuidString)"
    let ollamaURL = try #require(URL(string: "http://localhost:11434/\(ollamaMarker)"))
    SelfHostedStubURLProtocol.registerRoute(marker: ollamaMarker) { _ in
      let body = """
        {
          "models": [
            {"name": "qwen3:8b", "capabilities": ["completion", "thinking"]},
            {"name": "llama3.2:latest", "capabilities": ["completion"]},
            {"name": "nomic-embed-text", "capabilities": ["embedding"]},
            {"name": "legacy-model"}
          ]
        }
        """
      return .http(statusCode: 200, data: Data(body.utf8))
    }
    defer { SelfHostedStubURLProtocol.unregisterRoute(marker: ollamaMarker) }

    let discovery = CloudModelDiscovery(session: SelfHostedStubURLProtocol.makeIsolatedSession())
    let ollamaResult = await discovery.discover(
      provider: .selfHosted,
      apiKey: nil,
      selfHosted: SelfHostedConfig(endpointURL: ollamaURL, apiStyle: .ollama)
    )
    #expect(ollamaResult.verdict == .valid)
    #expect(ollamaResult.models.map(\.id) == ["qwen3:8b", "llama3.2:latest", "legacy-model"])
    #expect(ollamaResult.models.first { $0.id == "qwen3:8b" }?.supportsThinking == true)
    #expect(ollamaResult.models.first { $0.id == "llama3.2:latest" }?.supportsThinking == false)
    #expect(ollamaResult.models.first { $0.id == "legacy-model" }?.supportsThinking == nil)

    let openAIMarker = "disc-oai-\(UUID().uuidString)"
    let openAIURL = try #require(URL(string: "https://llm.example.com/\(openAIMarker)"))
    SelfHostedStubURLProtocol.registerRoute(marker: openAIMarker) { _ in
      let body = """
        {
          "data": [
            {"id": "meta-llama/Llama-3.3-70B-Instruct"},
            {"id": "gemma-3-27b-it"}
          ]
        }
        """
      return .http(statusCode: 200, data: Data(body.utf8))
    }
    defer { SelfHostedStubURLProtocol.unregisterRoute(marker: openAIMarker) }

    let openAIResult = await discovery.discover(
      provider: .selfHosted,
      apiKey: "sk-selfhosted",
      selfHosted: SelfHostedConfig(endpointURL: openAIURL, apiStyle: .openAICompatible)
    )
    #expect(openAIResult.verdict == .valid)
    #expect(
      openAIResult.models.map(\.id) == ["meta-llama/Llama-3.3-70B-Instruct", "gemma-3-27b-it"]
    )
    let recordedOAI = try #require(
      SelfHostedStubURLProtocol.recordedRequests(for: openAIMarker).first)
    #expect(recordedOAI.headers["Authorization"] == "Bearer sk-selfhosted")
  }

  @Test("AliasSuggester works for unauthenticated self-hosted endpoints")
  func aliasSuggesterWithoutAPIKey() async throws {
    let marker = "alias-sh-\(UUID().uuidString)"
    let endpoint = try #require(URL(string: "http://127.0.0.1:11434/\(marker)"))
    SelfHostedStubURLProtocol.registerRoute(marker: marker) { _ in
      let body =
        #"{"message":{"role":"assistant","content":"<think>check</think>\n[\"kuber netes\", \"cooper netties\"]"},"done":true}"#
      return .http(statusCode: 200, data: Data(body.utf8))
    }
    defer { SelfHostedStubURLProtocol.unregisterRoute(marker: marker) }

    let result = await AliasSuggester.suggestWithAI(
      for: "Kubernetes",
      configuration: CloudPolishConfiguration(
        provider: .selfHosted,
        model: "qwen3:8b",
        timeout: 3.0,
        selfHostedConfig: SelfHostedConfig(endpointURL: endpoint, apiStyle: .ollama),
        selfHostedSupportsThinking: true
      ),
      keyStore: makeKeyStore(key: nil),
      session: SelfHostedStubURLProtocol.makeIsolatedSession()
    )
    #expect(result == ["kuber netes", "cooper netties"])
  }
}
