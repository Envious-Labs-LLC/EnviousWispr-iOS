import Foundation

package struct GeminiConnector: CloudPolishConnector {
  private static let baseURL = "https://generativelanguage.googleapis.com/v1beta/models"
  private static let unsafeModelCharacters = CharacterSet(charactersIn: "/?#&%")
  private static let blockedFinishReasons: Set<String> = [
    "SAFETY",
    "RECITATION",
    "PROHIBITED_CONTENT",
    "BLOCKLIST",
    "SPII",
  ]

  package init() {}

  package static func validateModel(_ rawModel: String) -> String? {
    let model = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !model.isEmpty else { return nil }
    guard model != ".", model != "..", !model.contains("..") else { return nil }
    guard model.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
    guard model.rangeOfCharacter(from: unsafeModelCharacters) == nil else { return nil }
    return model
  }

  package func makeRequest(
    apiKey: String,
    prompt: (system: String, user: String),
    configuration: CloudPolishConfiguration
  ) throws -> URLRequest {
    guard let model = Self.validateModel(configuration.model),
      let url = URL(string: "\(Self.baseURL)/\(model):generateContent")
    else {
      throw ProviderConnectorError(.invalidConfiguration)
    }
    if let temperature = configuration.temperature, !temperature.isFinite {
      throw ProviderConnectorError(.invalidConfiguration)
    }

    let body = Self.makeRequestBody(prompt: prompt, configuration: configuration)
    let data: Data
    do {
      data = try JSONSerialization.data(withJSONObject: body)
    } catch {
      throw ProviderConnectorError(.invalidConfiguration)
    }

    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.timeoutInterval = configuration.timeout
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
    request.httpBody = data
    return request
  }

  package func parseResponse(statusCode: Int, data: Data) throws -> String {
    guard statusCode == 200 else {
      let bodyString = String(data: data, encoding: .utf8) ?? ""
      throw ProviderConnectorError(Self.classify(statusCode: statusCode, bodyString: bodyString))
    }

    guard let object = try? JSONSerialization.jsonObject(with: data),
      let json = object as? [String: Any]
    else {
      throw ProviderConnectorError(.invalidResponse)
    }

    if let promptFeedback = json["promptFeedback"] as? [String: Any],
      let blockReason = promptFeedback["blockReason"] as? String,
      !blockReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      throw ProviderConnectorError(.contentBlocked)
    }

    guard let candidates = json["candidates"] as? [[String: Any]] else {
      throw ProviderConnectorError(.invalidResponse)
    }
    guard let candidate = candidates.first else {
      throw ProviderConnectorError(.emptyResponse)
    }

    if let finishReason = candidate["finishReason"] as? String {
      if Self.blockedFinishReasons.contains(finishReason) {
        throw ProviderConnectorError(.contentBlocked)
      }
      if finishReason == "MAX_TOKENS" {
        throw ProviderConnectorError(.outputTruncated)
      }
    }

    guard let content = candidate["content"] as? [String: Any],
      let parts = content["parts"] as? [[String: Any]]
    else {
      throw ProviderConnectorError(.emptyResponse)
    }

    let text =
      parts
      .filter { $0["thought"] as? Bool != true }
      .compactMap { $0["text"] as? String }
      .joined()
      .trimmingCharacters(in: .whitespacesAndNewlines)

    guard !text.isEmpty else {
      throw ProviderConnectorError(.emptyResponse)
    }
    return text
  }

  package static func makeRequestBody(
    prompt: (system: String, user: String),
    configuration: CloudPolishConfiguration
  ) -> [String: Any] {
    var body: [String: Any] = [
      "systemInstruction": [
        "parts": [["text": prompt.system]]
      ],
      "contents": [
        ["parts": [["text": prompt.user]]]
      ],
    ]

    var generationConfig: [String: Any] = [:]
    if let temperature = configuration.temperature {
      generationConfig["temperature"] = temperature
    }
    if let maxOutputTokens = configuration.maxOutputTokens {
      generationConfig["maxOutputTokens"] = maxOutputTokens
    }
    switch configuration.thinkingMode {
    case .geminiBudget(let budget):
      generationConfig["thinkingConfig"] = ["thinkingBudget": budget]
    case .geminiLevel(let level):
      generationConfig["thinkingConfig"] = ["thinkingLevel": level]
    case .openAIEffort, .claudeDisabled, .claudeBetweenTools, .claudeEffortLow, .none:
      break
    }

    if !generationConfig.isEmpty {
      body["generationConfig"] = generationConfig
    }
    return body
  }

  package static func errorInfoReasons(_ bodyString: String) -> [String] {
    guard let data = bodyString.data(using: .utf8),
      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let error = root["error"] as? [String: Any],
      let details = error["details"] as? [[String: Any]]
    else {
      return []
    }
    return details.compactMap { detail in
      guard (detail["@type"] as? String) == "type.googleapis.com/google.rpc.ErrorInfo" else {
        return nil
      }
      return detail["reason"] as? String
    }
  }

  package static func classify(statusCode: Int, bodyString: String) -> CloudPolishFallbackReason {
    switch statusCode {
    case 400:
      if errorInfoReasons(bodyString).contains("API_KEY_INVALID")
        || bodyString.contains("API_KEY_INVALID")
      {
        return .apiKeyRejected
      }
      if bodyString.contains("exceeds the maximum number of tokens") {
        return .inputTooLong
      }
      if bodyString.contains("PROHIBITED_CONTENT") || bodyString.contains("blockReason") {
        return .contentBlocked
      }
      return .badRequest
    case 401:
      return .apiKeyRejected
    case 403:
      return .accessDenied
    case 404:
      return .modelUnavailable
    case 429:
      // Gemini's 429 RESOURCE_EXHAUSTED covers both rate limits and quota;
      // map conservatively to .rateLimited unless explicit billing text is present.
      return bodyString.uppercased().contains("BILLING") ? .outOfCredits : .rateLimited
    case 300...399:
      return .redirectBlocked
    case 500...599:
      return .providerServerError
    case 400...499:
      return .badRequest
    default:
      return .providerServerError
    }
  }
}
