import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("CloudPolish Providers (OpenAI, Gemini, Claude)")
struct CloudPolishProviderTests {
  private func decodeJSONBody(
    from request: URLRequest,
    sourceLocation: SourceLocation = #_sourceLocation
  ) throws -> [String: Any] {
    let data = try #require(request.httpBody, sourceLocation: sourceLocation)
    return try #require(
      try JSONSerialization.jsonObject(with: data) as? [String: Any],
      sourceLocation: sourceLocation
    )
  }

  // MARK: - OpenAI

  @Test("OpenAI request serialization and thinking/temperature/token options")
  func openAIRequestShape() throws {
    let connector = OpenAIConnector()
    let config = CloudPolishConfiguration(
      provider: .openAI,
      model: "gpt-5-mini",
      timeout: 6.0,
      maxOutputTokens: 512,
      temperature: 0.0,
      thinkingMode: .openAIEffort("low")
    )
    let request = try connector.makeRequest(
      apiKey: "sk-openai-test",
      prompt: (system: "sys", user: "usr"),
      configuration: config
    )

    #expect(request.httpMethod == "POST")
    #expect(request.url?.absoluteString == "https://api.openai.com/v1/chat/completions")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-openai-test")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(request.timeoutInterval == 6.0)

    let bodyData = try #require(request.httpBody)
    let json = try #require(try JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
    #expect(json["model"] as? String == "gpt-5-mini")
    #expect(json["store"] as? Bool == false)
    #expect(json["max_completion_tokens"] as? Int == 512)
    #expect(json["temperature"] as? Double == 0.0)
    #expect(json["reasoning_effort"] as? String == "low")
    let messages = try #require(json["messages"] as? [[String: String]])
    #expect(
      messages == [["role": "system", "content": "sys"], ["role": "user", "content": "usr"]])
  }

  @Test(
    "OpenAI HTTP status classification",
    arguments: [
      (401, "", CloudPolishFallbackReason.apiKeyRejected),
      (403, "", CloudPolishFallbackReason.accessDenied),
      (404, "", CloudPolishFallbackReason.modelUnavailable),
      (429, #"{"error":{"code":"rate_limit_exceeded"}}"#, CloudPolishFallbackReason.rateLimited),
      (429, #"{"error":{"code":"insufficient_quota"}}"#, CloudPolishFallbackReason.outOfCredits),
      (
        400, #"{"error":{"code":"context_length_exceeded"}}"#,
        CloudPolishFallbackReason.inputTooLong
      ),
      (400, #"{"error":{"code":"content_filter"}}"#, CloudPolishFallbackReason.contentBlocked),
      (400, #"{"error":{"message":"bad param"}}"#, CloudPolishFallbackReason.badRequest),
      (503, "server unavailable", CloudPolishFallbackReason.providerServerError),
    ]
  )
  func openAIStatusClassification(
    statusCode: Int,
    body: String,
    expected: CloudPolishFallbackReason
  ) {
    let connector = OpenAIConnector()
    #expect(throws: ProviderConnectorError(expected)) {
      _ = try connector.parseResponse(statusCode: statusCode, data: Data(body.utf8))
    }
  }

  @Test("OpenAI response parsing covers success, finish reasons, and empty choices")
  func openAIResponseParsing() throws {
    let connector = OpenAIConnector()

    let okPayload =
      #"{"choices":[{"finish_reason":"stop","message":{"content":"  Clean text.  "}}]}"#
    #expect(
      try connector.parseResponse(statusCode: 200, data: Data(okPayload.utf8)) == "Clean text.")

    let truncatedPayload =
      #"{"choices":[{"finish_reason":"length","message":{"content":"Partial"}}]}"#
    #expect(throws: ProviderConnectorError(.outputTruncated)) {
      _ = try connector.parseResponse(statusCode: 200, data: Data(truncatedPayload.utf8))
    }

    let filteredPayload =
      #"{"choices":[{"finish_reason":"content_filter","message":{"content":""}}]}"#
    #expect(throws: ProviderConnectorError(.contentBlocked)) {
      _ = try connector.parseResponse(statusCode: 200, data: Data(filteredPayload.utf8))
    }

    let emptyChoices = #"{"choices":[]}"#
    #expect(throws: ProviderConnectorError(.emptyResponse)) {
      _ = try connector.parseResponse(statusCode: 200, data: Data(emptyChoices.utf8))
    }
  }

  // MARK: - Gemini

  @Test("Gemini model validation rejects path traversal and URL-unsafe characters")
  func geminiModelValidation() {
    #expect(GeminiConnector.validateModel("gemini-2.5-flash") == "gemini-2.5-flash")
    #expect(GeminiConnector.validateModel("") == nil)
    #expect(GeminiConnector.validateModel("..") == nil)
    #expect(GeminiConnector.validateModel("../models/evil") == nil)
    #expect(GeminiConnector.validateModel("gemini?key=1") == nil)
    #expect(GeminiConnector.validateModel("gemini/v1") == nil)
    #expect(GeminiConnector.validateModel("gemini 2.5") == nil)
  }

  @Test("Gemini request body serializes thinkingBudget vs thinkingLevel and ignores foreign modes")
  func geminiRequestBodyDialects() throws {
    let connector = GeminiConnector()

    let levelReq = try connector.makeRequest(
      apiKey: "gm-key",
      prompt: (system: "sys", user: "usr"),
      configuration: CloudPolishConfiguration(
        provider: .gemini,
        model: "gemini-3.0-flash",
        maxOutputTokens: 1024,
        temperature: 0.0,
        thinkingMode: .geminiLevel("minimal")
      )
    )
    #expect(
      levelReq.url?.absoluteString
        == "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.0-flash:generateContent"
    )
    #expect(levelReq.value(forHTTPHeaderField: "x-goog-api-key") == "gm-key")

    let levelJSON = try decodeJSONBody(from: levelReq)
    let levelGen = try #require(levelJSON["generationConfig"] as? [String: Any])
    let levelThinking = try #require(levelGen["thinkingConfig"] as? [String: Any])
    #expect(levelThinking["thinkingLevel"] as? String == "minimal")
    #expect(levelThinking["thinkingBudget"] == nil)

    let budgetReq = try connector.makeRequest(
      apiKey: "gm-key",
      prompt: (system: "sys", user: "usr"),
      configuration: CloudPolishConfiguration(
        provider: .gemini,
        model: "gemini-2.5-flash",
        thinkingMode: .geminiBudget(0)
      )
    )
    let budgetJSON = try decodeJSONBody(from: budgetReq)
    let budgetGen = try #require(budgetJSON["generationConfig"] as? [String: Any])
    let budgetThinking = try #require(budgetGen["thinkingConfig"] as? [String: Any])
    #expect(budgetThinking["thinkingBudget"] as? Int == 0)
    #expect(budgetThinking["thinkingLevel"] == nil)

    let foreignReq = try connector.makeRequest(
      apiKey: "gm-key",
      prompt: (system: "sys", user: "usr"),
      configuration: CloudPolishConfiguration(
        provider: .gemini,
        model: "gemini-2.5-flash",
        thinkingMode: .openAIEffort("low")
      )
    )
    let foreignJSON = try decodeJSONBody(from: foreignReq)
    #expect(foreignJSON["generationConfig"] == nil)
  }

  @Test("Gemini response parsing ignores thought parts and handles block/truncation states")
  func geminiResponseParsingAndClassification() throws {
    let connector = GeminiConnector()

    let okPayload = """
      {
        "candidates": [{
          "finishReason": "STOP",
          "content": {
            "parts": [
              {"thought": true, "text": "internal chain"},
              {"text": "Polished Gemini output."}
            ]
          }
        }]
      }
      """
    #expect(
      try connector.parseResponse(statusCode: 200, data: Data(okPayload.utf8))
        == "Polished Gemini output."
    )

    let promptBlocked = #"{"promptFeedback":{"blockReason":"SAFETY"}}"#
    #expect(throws: ProviderConnectorError(.contentBlocked)) {
      _ = try connector.parseResponse(statusCode: 200, data: Data(promptBlocked.utf8))
    }

    let safetyFinish = #"{"candidates":[{"finishReason":"SAFETY"}]}"#
    #expect(throws: ProviderConnectorError(.contentBlocked)) {
      _ = try connector.parseResponse(statusCode: 200, data: Data(safetyFinish.utf8))
    }

    let maxTokensFinish =
      #"{"candidates":[{"finishReason":"MAX_TOKENS","content":{"parts":[{"text":"cut"}]}}]}"#
    #expect(throws: ProviderConnectorError(.outputTruncated)) {
      _ = try connector.parseResponse(statusCode: 200, data: Data(maxTokensFinish.utf8))
    }

    let apiKeyInvalid400 = """
      {"error":{"details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"API_KEY_INVALID"}]}}
      """
    #expect(throws: ProviderConnectorError(.apiKeyRejected)) {
      _ = try connector.parseResponse(statusCode: 400, data: Data(apiKeyInvalid400.utf8))
    }
    #expect(throws: ProviderConnectorError(.rateLimited)) {
      _ = try connector.parseResponse(statusCode: 429, data: Data("RESOURCE_EXHAUSTED".utf8))
    }
    #expect(throws: ProviderConnectorError(.outOfCredits)) {
      _ = try connector.parseResponse(statusCode: 429, data: Data("BILLING disabled".utf8))
    }
  }

  // MARK: - Claude

  @Test("Claude request omits sampling parameters and serializes thinking modes")
  func claudeRequestShape() throws {
    let connector = ClaudeConnector()

    let disabledReq = try connector.makeRequest(
      apiKey: "sk-ant-test",
      prompt: (system: "sys prompt", user: "usr prompt"),
      configuration: CloudPolishConfiguration(
        provider: .claude,
        model: "claude-sonnet-4-6",
        maxOutputTokens: 700,
        temperature: 0.7,
        thinkingMode: .claudeDisabled
      )
    )
    #expect(disabledReq.url?.absoluteString == "https://api.anthropic.com/v1/messages")
    #expect(disabledReq.value(forHTTPHeaderField: "x-api-key") == "sk-ant-test")
    #expect(disabledReq.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")

    let disabledJSON = try decodeJSONBody(from: disabledReq)
    #expect(disabledJSON["temperature"] == nil)
    #expect(disabledJSON["top_p"] == nil)
    #expect(disabledJSON["top_k"] == nil)
    #expect(disabledJSON["max_tokens"] as? Int == 700)
    #expect(disabledJSON["system"] as? String == "sys prompt")
    let thinkingDisabled = try #require(disabledJSON["thinking"] as? [String: String])
    #expect(thinkingDisabled == ["type": "disabled"])

    let effortReq = try connector.makeRequest(
      apiKey: "sk-ant-test",
      prompt: (system: "", user: "usr"),
      configuration: CloudPolishConfiguration(
        provider: .claude,
        model: "claude-sonnet-4-6",
        thinkingMode: .claudeEffortLow
      )
    )
    let effortJSON = try decodeJSONBody(from: effortReq)
    #expect(effortJSON["system"] == nil)
    #expect(effortJSON["max_tokens"] as? Int == 4096)
    let outputConfig = try #require(effortJSON["output_config"] as? [String: String])
    #expect(outputConfig == ["effort": "low"])
  }

  @Test("Claude response parsing and HTTP status classification")
  func claudeResponseParsingAndClassification() throws {
    let connector = ClaudeConnector()

    let okPayload = """
      {
        "stop_reason": "end_turn",
        "content": [
          {"type": "thinking", "thinking": "..."},
          {"type": "text", "text": "Polished Claude output."}
        ]
      }
      """
    #expect(
      try connector.parseResponse(statusCode: 200, data: Data(okPayload.utf8))
        == "Polished Claude output."
    )

    let refusalPayload = #"{"stop_reason":"refusal","content":[{"type":"text","text":"no"}]}"#
    #expect(throws: ProviderConnectorError(.contentBlocked)) {
      _ = try connector.parseResponse(statusCode: 200, data: Data(refusalPayload.utf8))
    }

    let maxTokensPayload = #"{"stop_reason":"max_tokens","content":[{"type":"text","text":"cut"}]}"#
    #expect(throws: ProviderConnectorError(.outputTruncated)) {
      _ = try connector.parseResponse(statusCode: 200, data: Data(maxTokensPayload.utf8))
    }

    #expect(throws: ProviderConnectorError(.outOfCredits)) {
      _ = try connector.parseResponse(
        statusCode: 400,
        data: Data("Your credit balance is too low".utf8)
      )
    }
    #expect(throws: ProviderConnectorError(.inputTooLong)) {
      _ = try connector.parseResponse(statusCode: 400, data: Data("prompt is too long".utf8))
    }
    #expect(throws: ProviderConnectorError(.apiKeyRejected)) {
      _ = try connector.parseResponse(statusCode: 401, data: Data())
    }
    #expect(throws: ProviderConnectorError(.rateLimited)) {
      _ = try connector.parseResponse(statusCode: 429, data: Data())
    }
  }

  // MARK: - End-to-End Stubbed Round-Trips via CloudPolishClient

  @Test(
    "CloudPolishClient round-trips end-to-end across all three providers using isolated URLProtocol stubs",
    arguments: CloudPolishProvider.allCases
  )
  func clientRoundTripAcrossAllProviders(provider: CloudPolishProvider) async throws {
    let apiKey = "stub-roundtrip-\(provider.rawValue)-\(UUID().uuidString)"
    let selfHostedConfig =
      provider == .selfHosted
      ? SelfHostedConfig(endpointURL: URL(string: "http://localhost:11434")!, apiStyle: .ollama)
      : nil
    let backend = InMemoryKeychainBackend()
    let keyStore = KeychainAPIKeyStore(
      service: "com.enviouswispr.ios.api-keys.test",
      accessGroup: "TEAMID.com.enviouswispr.ios.shared",
      backend: backend
    )
    try keyStore.saveKey(apiKey, for: provider, selfHosted: selfHostedConfig)
    let client = CloudPolishClient(
      keyStore: keyStore, session: StubURLProtocol.makeIsolatedSession())

    StubURLProtocol.registerRoute(apiKey: apiKey) { _ in
      switch provider {
      case .openAI:
        let body =
          #"{"choices":[{"finish_reason":"stop","message":{"content":"Please send the report today."}}]}"#
        return .http(statusCode: 200, data: Data(body.utf8))
      case .gemini:
        let body =
          #"{"candidates":[{"finishReason":"STOP","content":{"parts":[{"text":"Please send the report today."}]}}]}"#
        return .http(statusCode: 200, data: Data(body.utf8))
      case .claude:
        let body =
          #"{"stop_reason":"end_turn","content":[{"type":"text","text":"Please send the report today."}]}"#
        return .http(statusCode: 200, data: Data(body.utf8))
      case .selfHosted:
        let body =
          #"{"message":{"role":"assistant","content":"Please send the report today."},"done":true}"#
        return .http(statusCode: 200, data: Data(body.utf8))
      }
    }
    defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

    let model: String =
      switch provider {
      case .openAI: "gpt-4o-mini"
      case .gemini: "gemini-2.5-flash"
      case .claude: "claude-haiku-4-5"
      case .selfHosted: "llama3.2"
      }
    let result = await client.polish(
      "please send the report today",
      configuration: CloudPolishConfiguration(
        provider: provider, model: model, selfHostedConfig: selfHostedConfig)
    )

    #expect(result.didPolish)
    #expect(result.fallbackReason == nil)
    #expect(result.text == "Please send the report today.")
    let recorded = StubURLProtocol.recordedRequests(for: apiKey)
    #expect(recorded.count == 1)
    #expect(recorded.first?.bodyData?.isEmpty == false)
  }

  @Test(
    "CloudPolishModel.choices(for:) exposes 3 unique models per cloud provider with exact recommended flag and valid wire payloads"
  )
  func modelChoicesAndWirePayloads() throws {
    let expected: [CloudPolishProvider: [String]] = [
      .openAI: ["gpt-6-luna", "gpt-5.6-luna", "gpt-6.1-terra"],
      .gemini: ["gemini-3.8-flash", "gemini-3.6-flash", "gemini-3.5-flash-lite"],
      .claude: ["claude-haiku-5-5", "claude-sonnet-5-6", "claude-sonnet-5-5"],
      .selfHosted: [],
    ]

    for provider in CloudPolishProvider.allCases {
      let choices = CloudPolishModel.choices(for: provider)
      #expect(choices.map(\.id) == expected[provider])
      #expect(choices.allSatisfy { $0.provider == provider })
      if let firstExpected = expected[provider]?.first {
        #expect(choices.filter(\.isRecommended).map(\.id) == [firstExpected])
      } else {
        #expect(choices.isEmpty)
      }
    }

    // OpenAI choices
    for choice in CloudPolishModel.choices(for: .openAI) {
      let req = try OpenAIConnector().makeRequest(
        apiKey: "sk-openai",
        prompt: (system: "sys", user: "usr"),
        configuration: CloudPolishConfiguration(model: choice)
      )
      let json = try decodeJSONBody(from: req)
      #expect(json["model"] as? String == choice.id)
      #expect(json["store"] as? Bool == false)
      #expect(json["reasoning_effort"] as? String == "none")
      #expect(json["temperature"] == nil)
    }

    // Gemini choices
    for choice in CloudPolishModel.choices(for: .gemini) {
      let req = try GeminiConnector().makeRequest(
        apiKey: "gm-key",
        prompt: (system: "sys", user: "usr"),
        configuration: CloudPolishConfiguration(model: choice)
      )
      #expect(
        req.url?.absoluteString
          == "https://generativelanguage.googleapis.com/v1beta/models/\(choice.id):generateContent"
      )
      let json = try decodeJSONBody(from: req)
      let gen = try #require(json["generationConfig"] as? [String: Any])
      let thinking = try #require(gen["thinkingConfig"] as? [String: String])
      #expect(gen["temperature"] == nil)
      #expect(thinking == ["thinkingLevel": choice.id == "gemini-3.8-flash" ? "low" : "minimal"])
    }

    // Claude choices
    for choice in CloudPolishModel.choices(for: .claude) {
      let req = try ClaudeConnector().makeRequest(
        apiKey: "sk-ant",
        prompt: (system: "sys", user: "usr"),
        configuration: CloudPolishConfiguration(model: choice)
      )
      let json = try decodeJSONBody(from: req)
      let thinking = json["thinking"] as? [String: String]
      let output = json["output_config"] as? [String: String]
      #expect(json["model"] as? String == choice.id)
      #expect(json["max_tokens"] as? Int == 4096)
      #expect(json["temperature"] == nil)
      switch choice.id {
      case "claude-haiku-5-5":
        #expect(thinking == ["type": "disabled"])
        #expect(output == nil)
      case "claude-sonnet-5-6":
        #expect(thinking == nil)
        #expect(output == ["effort": "low"])
      case "claude-sonnet-5-5":
        #expect(thinking == ["type": "between_tools"])
        #expect(output == nil)
      default:
        Issue.record("Unexpected Claude model choice: \(choice.id)")
      }
    }
  }

  @Test(
    "A saved choice of a switched off model leaves the words as they were and asks for another model",
    arguments: [
      (
        CloudPolishModel(provider: .openAI, id: "gpt-4.1-mini", temperature: 0),
        404, CloudPolishFallbackReason.modelUnavailable
      ),
      (
        CloudPolishModel(
          provider: .gemini, id: "gemini-2.5-flash", thinkingMode: .geminiBudget(0),
          temperature: 0),
        400, .badRequest
      ),
    ]
  )
  func switchedOffSavedModel(
    saved: CloudPolishModel, status: Int, reason: CloudPolishFallbackReason
  ) async {
    let apiKey = "switched-off-\(saved.id)-\(UUID().uuidString)"
    let backend = InMemoryKeychainBackend()
    backend.seed(key: apiKey, for: saved.provider)
    let keyStore = KeychainAPIKeyStore(
      service: "com.enviouswispr.ios.api-keys.test",
      accessGroup: "TEAMID.com.enviouswispr.ios.shared",
      backend: backend
    )
    let client = CloudPolishClient(
      keyStore: keyStore, session: StubURLProtocol.makeIsolatedSession())
    StubURLProtocol.registerRoute(apiKey: apiKey) { _ in
      .http(statusCode: status, data: Data(#"{"error":{"message":"made-up refusal"}}"#.utf8))
    }
    defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

    let input = "please ship the release notes today"
    let result = await client.polish(input, configuration: CloudPolishConfiguration(model: saved))

    #expect(
      result == CloudPolishResult(text: input, didPolish: false, fallbackReason: reason))
  }

  @Test(
    "Unlisted or retired string model IDs construct requests and map HTTP 404 to .modelUnavailable",
    arguments: CloudPolishProvider.allCases
  )
  func unlistedStringModelIDsAnd404Fallback(provider: CloudPolishProvider) async throws {
    let apiKey = "unlisted-404-\(provider.rawValue)-\(UUID().uuidString)"
    let selfHostedConfig =
      provider == .selfHosted
      ? SelfHostedConfig(endpointURL: URL(string: "http://localhost:11434")!, apiStyle: .ollama)
      : nil
    let backend = InMemoryKeychainBackend()
    let keyStore = KeychainAPIKeyStore(
      service: "com.enviouswispr.ios.api-keys.test",
      accessGroup: "TEAMID.com.enviouswispr.ios.shared",
      backend: backend
    )
    try keyStore.saveKey(apiKey, for: provider, selfHosted: selfHostedConfig)
    let client = CloudPolishClient(
      keyStore: keyStore, session: StubURLProtocol.makeIsolatedSession())

    StubURLProtocol.registerRoute(apiKey: apiKey) { _ in
      .http(statusCode: 404, data: Data(#"{"error":{"message":"model not found"}}"#.utf8))
    }
    defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

    let input = "please ship the release notes today"
    let result = await client.polish(
      input,
      configuration: CloudPolishConfiguration(
        provider: provider,
        model: "retired-custom-model-2025",
        selfHostedConfig: selfHostedConfig
      )
    )

    #expect(
      result
        == CloudPolishResult(
          text: input,
          didPolish: false,
          fallbackReason: .modelUnavailable
        )
    )
    #expect(StubURLProtocol.recordedRequests(for: apiKey).count == 1)
  }
}
