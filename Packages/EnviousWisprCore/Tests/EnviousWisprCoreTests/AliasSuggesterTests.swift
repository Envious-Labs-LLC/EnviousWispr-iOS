import Foundation
import Security
import Testing

@testable import EnviousWisprCore

@Suite("AliasSuggester")
struct AliasSuggesterTests {
  private static func makeKeyStore(
    key: String?,
    provider: CloudPolishProvider,
    selfHosted: SelfHostedConfig? = nil,
    overrideStatus: OSStatus? = nil
  ) -> KeychainAPIKeyStore {
    let backend = InMemoryKeychainBackend()
    let service = "com.enviouswispr.ios.alias-test.\(UUID().uuidString)"
    let accessGroup = "TEAMID.com.enviouswispr.ios.alias-test"
    let store = KeychainAPIKeyStore(service: service, accessGroup: accessGroup, backend: backend)
    if let key {
      try? store.saveKey(key, for: provider, selfHosted: selfHosted)
    }
    if let overrideStatus {
      backend.setCopyMatchingOverride(status: overrideStatus)
    }
    return store
  }

  private static func providerJSON(for provider: CloudPolishProvider, content: String) -> Data {
    let payload: [String: Any]
    switch provider {
    case .openAI:
      payload = [
        "choices": [
          [
            "finish_reason": "stop",
            "message": ["content": content],
          ]
        ]
      ]
    case .gemini:
      payload = [
        "candidates": [
          [
            "finishReason": "STOP",
            "content": ["parts": [["text": content]]],
          ]
        ]
      ]
    case .claude:
      payload = [
        "stop_reason": "end_turn",
        "content": [["type": "text", "text": content]],
      ]
    case .selfHosted:
      payload = [
        "message": ["role": "assistant", "content": content],
        "done": true,
      ]
    }
    return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
  }

  // MARK: - Offline Pass

  @Test("CamelCase and PascalCase words split cleanly")
  func camelCaseSplits() {
    #expect(AliasSuggester.suggestOffline(for: "PostHog").contains("post hog"))
    #expect(AliasSuggester.suggestOffline(for: "EnviousWispr").contains("envious wispr"))
    #expect(AliasSuggester.suggestOffline(for: "DevOps").contains("dev ops"))
    #expect(AliasSuggester.suggestOffline(for: "APIGateway").contains("api gateway"))
  }

  @Test("Initialisms space cleanly and never emit ordinary English words")
  func initialismsAndOrdinaryWordGuard() {
    let grpc = AliasSuggester.suggestOffline(for: "gRPC")
    #expect(grpc.contains("g rpc"))
    #expect(grpc.contains("g r p c"))

    let sql = AliasSuggester.suggestOffline(for: "SQL")
    #expect(sql == ["s q l"])
    #expect(!sql.contains("sequel"))

    let k8s = AliasSuggester.suggestOffline(for: "k8s")
    #expect(k8s.contains("k eights"))
  }

  @Test("Plural acronyms, curly apostrophes, and nonbreaking hyphens split cleanly")
  func pluralAcronymsPossessivesAndNonbreakingHyphens() {
    let urls = AliasSuggester.suggestOffline(for: "URLs")
    #expect(urls.contains("u r l s"))
    #expect(!urls.contains("ur ls"))

    let apis = AliasSuggester.suggestOffline(for: "APIs")
    #expect(apis.contains("a p i s"))
    #expect(!apis.contains("ap is"))

    let ids = AliasSuggester.suggestOffline(for: "IDs")
    #expect(ids.contains("i d s"))

    let sqlPossessive = AliasSuggester.suggestOffline(for: "SQL\u{2019}s")
    #expect(sqlPossessive.contains("s q l's"))
    #expect(!sqlPossessive.contains("sequel"))
    #expect(!sqlPossessive.contains("sequels"))

    let postHogPossessive = AliasSuggester.suggestOffline(for: "PostHog\u{2019}s")
    #expect(postHogPossessive.contains("post hog's"))

    let nonbreaking = AliasSuggester.suggestOffline(for: "Post\u{2011}Hog")
    #expect(nonbreaking.contains("post hog"))

    let multiWordPossessive = AliasSuggester.suggestOffline(for: "NASA\u{2019}s Artemis")
    #expect(multiWordPossessive.contains("n a s a's artemis"))
    #expect(multiWordPossessive.contains("n a s a s artemis"))
    #expect(!multiWordPossessive.contains("n a s a s artemi's"))
    #expect(!multiWordPossessive.contains("nasa artemis's"))

    #expect(AliasSuggester.suggestOffline(for: "k8s", excluding: ["keights"]).isEmpty)
  }

  @Test("Sanitizer rejects ordinary English words, short tokens, canonical matches, and exclusions")
  func sanitizerFilteringAndCap() {
    let sanitized = AliasSuggester.sanitize(
      [
        "sequel",
        "apple",
        "ai",
        "db",
        "x",
        "PostHog",
        "  post   hog ",
        "post, hog",
        "post\nhog",
        "post\u{2028}hog",
        "post\u{2029}hog",
        "post\r\nhog",
        "one variant",
        "two variant",
        "three variant",
        "four variant",
        "five variant",
        "six variant",
        "seven variant",
        "eight variant",
      ],
      canonical: "PostHog",
      excluding: ["post hog", "two variant"]
    )

    #expect(!sanitized.contains("sequel"))
    #expect(!sanitized.contains("apple"))
    #expect(!sanitized.contains("ai"))
    #expect(!sanitized.contains("db"))
    #expect(!sanitized.contains("x"))
    #expect(!sanitized.contains("PostHog"))
    #expect(!sanitized.contains("post hog"))
    #expect(!sanitized.contains("two variant"))
    #expect(!sanitized.contains("post, hog"))
    #expect(!sanitized.contains("post\nhog"))
    #expect(!sanitized.contains("post\u{2028}hog"))
    #expect(!sanitized.contains("post\u{2029}hog"))
    #expect(!sanitized.contains("post\r\nhog"))
    #expect(!sanitized.contains("seven variant"))
    #expect(!sanitized.contains("eight variant"))
    #expect(sanitized.count == AliasSuggester.maximumSuggestions)
    #expect(
      sanitized == [
        "one variant",
        "three variant",
        "four variant",
        "five variant",
        "six variant",
      ]
    )

    let newlineFiltered = AliasSuggester.sanitize(
      [
        "valid\nalias",
        "valid\u{000B}alias",
        "valid\u{000C}alias",
        "valid\u{0085}alias",
        "valid\u{2028}alias",
        "valid\u{2029}alias",
        "valid\r\nalias",
        "valid alias",
      ],
      canonical: "PostHog",
      excluding: []
    )
    #expect(newlineFiltered == ["valid alias"])
  }

  @Test("Offline pass honors excluding set and returns empty for blank or short inputs")
  func offlineExclusionsAndEmpty() {
    #expect(AliasSuggester.suggestOffline(for: "   ").isEmpty)
    #expect(AliasSuggester.suggestOffline(for: "AI", excluding: ["a i"]).isEmpty)
    #expect(AliasSuggester.suggestOffline(for: "PostHog", excluding: ["POST  HOG"]).isEmpty)
    #expect(AliasSuggester.suggestOffline(for: "Kubernetes").isEmpty)
  }

  // MARK: - AI Pass

  @Test("AI pass works across providers, sends only the word, and filters ordinary words")
  func aiPassProvidersAndSanitization() async throws {
    for provider in CloudPolishProvider.allCases {
      let apiKey = "alias-test-\(provider.rawValue)-\(UUID().uuidString)"
      let model =
        CloudPolishModel.choices(for: provider).first
        ?? CloudPolishModel(provider: provider, id: "qwen3:8b")
      let selfHostedConfig =
        provider == .selfHosted
        ? SelfHostedConfig(endpointURL: URL(string: "http://localhost:11434")!, apiStyle: .ollama)
        : nil
      let keyStore = Self.makeKeyStore(
        key: apiKey, provider: provider, selfHosted: selfHostedConfig)
      let responseText = """
        ```json
        ["sequel", "ai", "s cue el", "ess queue ell", "SQL", "s q l"]
        ```
        """

      StubURLProtocol.registerRoute(apiKey: apiKey) { _ in
        .http(statusCode: 200, data: Self.providerJSON(for: provider, content: responseText))
      }
      defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

      let result = await AliasSuggester.suggestWithAI(
        for: "SQL",
        excluding: ["s q l"],
        configuration: CloudPolishConfiguration(
          model: model,
          timeout: 3.0,
          maxOutputTokens: 160,
          selfHostedConfig: selfHostedConfig
        ),
        keyStore: keyStore,
        session: StubURLProtocol.makeIsolatedSession()
      )

      #expect(!result.contains("sequel"))
      #expect(!result.contains("ai"))
      #expect(!result.contains("SQL"))
      #expect(!result.contains("s q l"))
      #expect(result == ["s cue el", "ess queue ell"])

      let recorded = StubURLProtocol.recordedRequests(for: apiKey)
      #expect(recorded.count == 1)
      let bodyData = try #require(recorded.first?.bodyData)
      let bodyText = try #require(String(data: bodyData, encoding: .utf8))
      #expect(bodyText.contains("SQL"))
      #expect(!bodyText.contains("s q l"))
    }
  }

  @Test("AI pass accepts JSON object wrapper and rejects ordinary words")
  func aiPassObjectWrapper() async throws {
    let apiKey = "alias-object-\(UUID().uuidString)"
    let keyStore = Self.makeKeyStore(key: apiKey, provider: .openAI)
    let model = try #require(CloudPolishModel.choices(for: .openAI).first)

    StubURLProtocol.registerRoute(apiKey: apiKey) { _ in
      .http(
        statusCode: 200,
        data: Self.providerJSON(
          for: .openAI,
          content: #"{"aliases": ["kuber netes", "sequel", "cooper netties"]}"#
        )
      )
    }
    defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

    let result = await AliasSuggester.suggestWithAI(
      for: "Kubernetes",
      configuration: CloudPolishConfiguration(model: model, timeout: 3.0),
      keyStore: keyStore,
      session: StubURLProtocol.makeIsolatedSession()
    )

    #expect(result == ["kuber netes", "cooper netties"])
  }

  @Test("AI pass silently falls back to offline pass on missing or unreadable key")
  func aiPassFallsBackOnKeychainErrors() async throws {
    let model = try #require(CloudPolishModel.choices(for: .claude).first)
    let config = CloudPolishConfiguration(model: model, timeout: 3.0)

    let missingStore = Self.makeKeyStore(key: nil, provider: .claude)
    let missingResult = await AliasSuggester.suggestWithAI(
      for: "PostHog",
      configuration: config,
      keyStore: missingStore,
      session: StubURLProtocol.makeIsolatedSession()
    )
    #expect(missingResult == ["post hog"])

    let unreadableStore = Self.makeKeyStore(
      key: nil,
      provider: .claude,
      overrideStatus: errSecInteractionNotAllowed
    )
    let unreadableResult = await AliasSuggester.suggestWithAI(
      for: "PostHog",
      configuration: config,
      keyStore: unreadableStore,
      session: StubURLProtocol.makeIsolatedSession()
    )
    #expect(unreadableResult == ["post hog"])
  }

  @Test("AI pass silently falls back to offline pass on malformed JSON, HTTP errors, and redirects")
  func aiPassFallsBackOnMalformedOrError() async throws {
    let model = try #require(CloudPolishModel.choices(for: .gemini).first)

    for scenario in ["malformed", "http401", "redirect"] {
      let apiKey = "alias-\(scenario)-\(UUID().uuidString)"
      let keyStore = Self.makeKeyStore(key: apiKey, provider: .gemini)

      StubURLProtocol.registerRoute(apiKey: apiKey) { _ in
        switch scenario {
        case "malformed":
          return .http(
            statusCode: 200,
            data: Self.providerJSON(for: .gemini, content: "not json at all")
          )
        case "http401":
          return .http(statusCode: 401, data: Data())
        default:
          return .redirect(statusCode: 302, targetURL: URL(string: "https://example.com")!)
        }
      }
      defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

      let result = await AliasSuggester.suggestWithAI(
        for: "EnviousWispr",
        configuration: CloudPolishConfiguration(model: model, timeout: 3.0),
        keyStore: keyStore,
        session: StubURLProtocol.makeIsolatedSession()
      )
      #expect(result == ["envious wispr"])
    }
  }

  @Test("AI pass silently falls back to offline pass when request times out")
  func aiPassFallsBackOnTimeout() async throws {
    let apiKey = "alias-timeout-\(UUID().uuidString)"
    let keyStore = Self.makeKeyStore(key: apiKey, provider: .openAI)
    let model = try #require(CloudPolishModel.choices(for: .openAI).first)
    let started = AsyncSignal()
    let cancelled = AsyncSignal()

    StubURLProtocol.registerRoute(
      apiKey: apiKey,
      onStart: { started.signal() },
      onCancel: { cancelled.signal() },
      handler: { _ in .hangUntilCancelled }
    )
    defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

    let result = await AliasSuggester.suggestWithAI(
      for: "PostHog",
      configuration: CloudPolishConfiguration(model: model, timeout: 0.05),
      keyStore: keyStore,
      session: StubURLProtocol.makeIsolatedSession()
    )

    // deadline-fallback: generous upper bound prevents false failures on slow CI runners.
    #expect(await started.wait(timeoutSeconds: 30.0))
    // deadline-fallback: generous upper bound prevents false failures on slow CI runners.
    #expect(await cancelled.wait(timeoutSeconds: 30.0))
    #expect(result == ["post hog"])
  }
}
