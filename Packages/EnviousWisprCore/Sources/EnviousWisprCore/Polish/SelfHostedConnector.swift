import Foundation

package struct SelfHostedConnector: CloudPolishConnector {
  private static let thinkBlockRegex = try? NSRegularExpression(
    pattern: #"<think>.*?</think>\s*"#,
    options: [.dotMatchesLineSeparators, .caseInsensitive]
  )

  private let style: SelfHostedAPIStyle
  private let prevalidatedEndpointURL: URL?

  package init(style: SelfHostedAPIStyle, prevalidatedEndpointURL: URL? = nil) {
    self.style = style
    self.prevalidatedEndpointURL = prevalidatedEndpointURL
  }

  package static func resolveChatURL(for config: SelfHostedConfig?) -> URL? {
    guard let config else { return nil }
    return SelfHostedEndpointValidator.endpointURL(
      base: config.endpointURL, appendingPath: config.apiStyle.chatPath)
  }

  package func makeRequest(
    apiKey: String,
    prompt: (system: String, user: String),
    configuration: CloudPolishConfiguration
  ) throws -> URLRequest {
    let url: URL
    if let prevalidatedEndpointURL {
      guard configuration.selfHostedConfig?.apiStyle == style else {
        throw ProviderConnectorError(.invalidConfiguration)
      }
      url = prevalidatedEndpointURL
    } else {
      guard let selfHosted = configuration.selfHostedConfig,
        selfHosted.apiStyle == style,
        let resolved = Self.resolveChatURL(for: selfHosted)
      else {
        throw ProviderConnectorError(.invalidConfiguration)
      }
      url = resolved
    }

    let model = configuration.model.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !model.isEmpty else {
      throw ProviderConnectorError(.invalidConfiguration)
    }
    if let temperature = configuration.temperature, !temperature.isFinite {
      throw ProviderConnectorError(.invalidConfiguration)
    }

    let body = Self.makeRequestBody(
      style: style,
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
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmedKey.isEmpty {
      request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
    }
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

    switch style {
    case .ollama:
      return try Self.parseOllamaResponse(json)
    case .openAICompatible:
      return try Self.parseOpenAICompatibleResponse(json)
    }
  }

  package static func makeRequestBody(
    style: SelfHostedAPIStyle,
    model: String,
    prompt: (system: String, user: String),
    configuration: CloudPolishConfiguration
  ) -> [String: Any] {
    var messages: [[String: String]] = []
    if !prompt.system.isEmpty {
      messages.append(["role": "system", "content": prompt.system])
    }
    messages.append(["role": "user", "content": prompt.user])

    switch style {
    case .ollama:
      var body: [String: Any] = [
        "model": model,
        "messages": messages,
        "stream": false,
      ]
      var options: [String: Any] = [:]
      if let maxOutputTokens = configuration.maxOutputTokens {
        options["num_predict"] = maxOutputTokens
      }
      if let temperature = configuration.temperature {
        options["temperature"] = temperature
      }
      if !options.isEmpty {
        body["options"] = options
      }
      // Never emit boolean `"think": false`; only send `"think": "low"` when capabilities report `"thinking"`.
      if configuration.selfHostedSupportsThinking {
        body["think"] = "low"
      }
      return body

    case .openAICompatible:
      var body: [String: Any] = [
        "model": model,
        "messages": messages,
      ]
      if let maxOutputTokens = configuration.maxOutputTokens {
        body["max_tokens"] = maxOutputTokens
      }
      if let temperature = configuration.temperature {
        body["temperature"] = temperature
      }
      return body
    }
  }

  package static func stripThinkingBlocks(from text: String) -> String {
    var cleaned = text
    if let regex = thinkBlockRegex {
      let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
      cleaned = regex.stringByReplacingMatches(in: cleaned, range: range, withTemplate: "")
    }
    if let openTag = cleaned.range(of: "<think>", options: .caseInsensitive) {
      cleaned = String(cleaned[..<openTag.lowerBound])
    }
    return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  package static func classify(statusCode: Int, bodyString: String) -> CloudPolishFallbackReason {
    switch statusCode {
    case 300...399:
      return .redirectBlocked
    case 401:
      return .apiKeyRejected
    case 402:
      return .outOfCredits
    case 403:
      return .accessDenied
    case 404:
      return .modelUnavailable
    case 429:
      return .rateLimited
    case 400, 413:
      let lowered = bodyString.lowercased()
      if lowered.contains("context_length_exceeded") || lowered.contains("context length")
        || lowered.contains("too long") || lowered.contains("maximum context")
      {
        return .inputTooLong
      }
      return .badRequest
    case 500...599:
      return .providerServerError
    case 400...499:
      return .badRequest
    default:
      return .providerServerError
    }
  }

  // MARK: - Response Parsing

  private static func parseOllamaResponse(_ json: [String: Any]) throws -> String {
    if let errorText = json["error"] as? String, !errorText.isEmpty {
      if errorText.localizedCaseInsensitiveContains("not found") {
        throw ProviderConnectorError(.modelUnavailable)
      }
      throw ProviderConnectorError(.providerServerError)
    }

    if let doneReason = json["done_reason"] as? String, doneReason == "length" {
      throw ProviderConnectorError(.outputTruncated)
    }

    guard let message = json["message"] as? [String: Any],
      let content = message["content"] as? String
    else {
      throw ProviderConnectorError(.invalidResponse)
    }

    let cleaned = stripThinkingBlocks(from: content)
    guard !cleaned.isEmpty else {
      throw ProviderConnectorError(.emptyResponse)
    }
    return cleaned
  }

  private static func parseOpenAICompatibleResponse(_ json: [String: Any]) throws -> String {
    guard let choices = json["choices"] as? [[String: Any]] else {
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

    let cleaned = stripThinkingBlocks(from: content)
    guard !cleaned.isEmpty else {
      throw ProviderConnectorError(.emptyResponse)
    }
    return cleaned
  }
}
