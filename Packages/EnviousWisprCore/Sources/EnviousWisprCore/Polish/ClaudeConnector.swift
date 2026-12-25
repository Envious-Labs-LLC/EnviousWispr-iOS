import Foundation

package struct ClaudeConnector: CloudPolishConnector {
  private static let endpointURLString = "https://api.anthropic.com/v1/messages"
  private static let apiVersion = "2023-06-01"
  private static let defaultMaxTokens = 4096

  package init() {}

  package func makeRequest(
    apiKey: String,
    prompt: (system: String, user: String),
    configuration: CloudPolishConfiguration
  ) throws -> URLRequest {
    let model = configuration.model.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !model.isEmpty, let url = URL(string: Self.endpointURLString) else {
      throw ProviderConnectorError(.invalidConfiguration)
    }

    let body = Self.makeRequestBody(
      model: model,
      prompt: prompt,
      configuration: configuration
    )

    let data: Data
    do {
      data = try JSONSerialization.data(withJSONObject: body)
    } catch {
      throw ProviderConnectorError(.invalidConfiguration)
    }

    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.timeoutInterval = configuration.timeout
    request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
    request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
    request.setValue("application/json", forHTTPHeaderField: "content-type")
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

    if let stopReason = json["stop_reason"] as? String {
      if stopReason == "refusal" {
        throw ProviderConnectorError(.contentBlocked)
      }
      if stopReason == "max_tokens" {
        throw ProviderConnectorError(.outputTruncated)
      }
    }

    guard let content = json["content"] as? [[String: Any]] else {
      throw ProviderConnectorError(.invalidResponse)
    }

    let text =
      content
      .filter { ($0["type"] as? String) == "text" }
      .compactMap { $0["text"] as? String }
      .joined()
      .trimmingCharacters(in: .whitespacesAndNewlines)

    guard !text.isEmpty else {
      throw ProviderConnectorError(.emptyResponse)
    }
    return text
  }

  package static func makeRequestBody(
    model: String,
    prompt: (system: String, user: String),
    configuration: CloudPolishConfiguration
  ) -> [String: Any] {
    var body: [String: Any] = [
      "model": model,
      "max_tokens": configuration.maxOutputTokens ?? defaultMaxTokens,
      "messages": [
        ["role": "user", "content": prompt.user]
      ],
    ]

    if !prompt.system.isEmpty {
      body["system"] = prompt.system
    }

    // Newer Claude models reject non-default temperature/top_p/top_k with HTTP 400.
    switch configuration.thinkingMode {
    case .claudeDisabled:
      body["thinking"] = ["type": "disabled"]
    case .claudeBetweenTools:
      body["thinking"] = ["type": "between_tools"]
    case .claudeEffortLow:
      body["output_config"] = ["effort": "low"]
    case .openAIEffort, .geminiBudget, .geminiLevel, .none:
      break
    }

    return body
  }

  package static func classify(statusCode: Int, bodyString: String) -> CloudPolishFallbackReason {
    switch statusCode {
    case 400:
      if bodyString.contains("credit balance") {
        return .outOfCredits
      }
      if bodyString.contains("prompt is too long") {
        return .inputTooLong
      }
      return .badRequest
    case 401:
      return .apiKeyRejected
    case 402:
      return .outOfCredits
    case 403:
      return .accessDenied
    case 404:
      return .modelUnavailable
    case 413:
      return .inputTooLong
    case 429:
      return .rateLimited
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
