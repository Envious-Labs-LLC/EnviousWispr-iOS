import Foundation

package struct OpenAIConnector: CloudPolishConnector {
  private static let endpointURLString = "https://api.openai.com/v1/chat/completions"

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
    if let temperature = configuration.temperature, !temperature.isFinite {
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
    request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = data
    return request
  }

  package func parseResponse(statusCode: Int, data: Data) throws -> String {
    guard statusCode == 200 else {
      let bodyString = String(data: data, encoding: .utf8) ?? ""
      throw ProviderConnectorError(Self.classify(statusCode: statusCode, bodyString: bodyString))
    }

    guard let object = try? JSONSerialization.jsonObject(with: data),
      let json = object as? [String: Any],
      let choices = json["choices"] as? [[String: Any]]
    else {
      throw ProviderConnectorError(.invalidResponse)
    }

    guard let firstChoice = choices.first else {
      throw ProviderConnectorError(.emptyResponse)
    }

    if let finishReason = firstChoice["finish_reason"] as? String {
      if finishReason == "length" {
        throw ProviderConnectorError(.outputTruncated)
      }
      if finishReason == "content_filter" {
        throw ProviderConnectorError(.contentBlocked)
      }
    }

    guard let message = firstChoice["message"] as? [String: Any],
      let content = message["content"] as? String
    else {
      throw ProviderConnectorError(.emptyResponse)
    }

    let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw ProviderConnectorError(.emptyResponse)
    }
    return trimmed
  }

  package static func makeRequestBody(
    model: String,
    prompt: (system: String, user: String),
    configuration: CloudPolishConfiguration
  ) -> [String: Any] {
    var body: [String: Any] = [
      "model": model,
      "messages": [
        ["role": "system", "content": prompt.system],
        ["role": "user", "content": prompt.user],
      ],
      "store": false,
    ]

    if let maxOutputTokens = configuration.maxOutputTokens {
      body["max_completion_tokens"] = maxOutputTokens
    }
    if let temperature = configuration.temperature {
      body["temperature"] = temperature
    }
    if case .openAIEffort(let effort) = configuration.thinkingMode {
      body["reasoning_effort"] = effort
    }
    return body
  }

  package static func classify(statusCode: Int, bodyString: String) -> CloudPolishFallbackReason {
    switch statusCode {
    case 401:
      return .apiKeyRejected
    case 403:
      return .accessDenied
    case 404:
      return .modelUnavailable
    case 429:
      return bodyString.contains("insufficient_quota") ? .outOfCredits : .rateLimited
    case 400:
      if bodyString.contains("context_length_exceeded") {
        return .inputTooLong
      }
      if bodyString.contains("content_filter") || bodyString.contains("content_policy") {
        return .contentBlocked
      }
      return .badRequest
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
