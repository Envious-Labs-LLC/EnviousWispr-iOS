import Foundation

public enum CloudPolishProvider: String, Codable, CaseIterable, Hashable, Sendable {
  case openAI
  case gemini
  case claude
  case selfHosted

  public var requiresAPIKey: Bool {
    self != .selfHosted
  }

  public var keychainAccount: String {
    switch self {
    case .openAI:
      return "openai-api-key"
    case .gemini:
      return "gemini-api-key"
    case .claude:
      return "claude-api-key"
    case .selfHosted:
      return "self-hosted-api-key"
    }
  }
}

public enum SelfHostedAPIStyle: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
  case openAICompatible
  case ollama

  package var chatPath: String {
    switch self {
    case .ollama: "/api/chat"
    case .openAICompatible: "/v1/chat/completions"
    }
  }
}

public struct SelfHostedConfig: Codable, Equatable, Hashable, Sendable {
  public let endpointURL: URL
  public let apiStyle: SelfHostedAPIStyle

  public init(endpointURL: URL, apiStyle: SelfHostedAPIStyle) {
    self.endpointURL = endpointURL
    self.apiStyle = apiStyle
  }

  public var destinationKey: String? {
    SelfHostedEndpointValidator.destinationKey(for: self)
  }
}

public enum KeychainError: Error, Equatable, Sendable {
  case invalidConfiguration
  case emptyKey
  case interactionNotAllowed
  case missingEntitlement
  case corruptData
  case operationFailed(OSStatus)
}

public enum KeyPresence: Equatable, Sendable {
  case present
  case absent
  case unreadable(KeychainError)
}

/// A saved choice holds one of these, so a case no listed model uses any more must stay: without it
/// the choice would not load and AI polish would turn itself off.
public enum CloudPolishThinkingMode: Equatable, Hashable, Codable, Sendable {
  case openAIEffort(String)
  /// Only choices saved for Gemini 2.5 Flash still hold this.
  case geminiBudget(Int)
  case geminiLevel(String)
  case claudeDisabled
  case claudeBetweenTools
  case claudeEffortLow
}

public struct CloudPolishModel: Identifiable, Codable, Equatable, Hashable, Sendable {
  public let provider: CloudPolishProvider
  public let id: String
  public let thinkingMode: CloudPolishThinkingMode?
  public let temperature: Double?
  public let isRecommended: Bool
  public let supportsThinking: Bool?

  public init(
    provider: CloudPolishProvider,
    id: String,
    thinkingMode: CloudPolishThinkingMode? = nil,
    temperature: Double? = nil,
    isRecommended: Bool = false,
    supportsThinking: Bool? = nil
  ) {
    self.provider = provider
    self.id = id
    self.thinkingMode = thinkingMode
    self.temperature = temperature
    self.isRecommended = isRecommended
    self.supportsThinking = supportsThinking
  }

  /// The models on offer, checked against each company's own pages on 2026-12-25. None had an
  /// announced switch-off date in the months ahead. The settings are ones those pages accept; none
  /// sends a temperature. The recommended one is each company's fit for a short, quick rewrite:
  ///
  /// - OpenAI: GPT-6 Luna, "most efficient" for focused high-volume work and the cheapest.
  /// - Gemini: 3.8 Flash at its lowest thinking level, answering in about a second on the Mac.
  /// - Claude: Haiku 5.5, which Anthropic lists as its fastest and cheapest, with thinking off.
  public static func choices(for provider: CloudPolishProvider) -> [CloudPolishModel] {
    switch provider {
    case .openAI:
      return [
        CloudPolishModel(
          provider: .openAI,
          id: "gpt-6-luna",
          thinkingMode: .openAIEffort("none"),
          isRecommended: true
        ),
        CloudPolishModel(
          provider: .openAI,
          id: "gpt-5.6-luna",
          thinkingMode: .openAIEffort("none")
        ),
        CloudPolishModel(
          provider: .openAI,
          id: "gpt-6.1-terra",
          thinkingMode: .openAIEffort("none")
        ),
      ]
    case .gemini:
      return [
        CloudPolishModel(
          provider: .gemini,
          id: "gemini-3.8-flash",
          thinkingMode: .geminiLevel("low"),
          isRecommended: true
        ),
        CloudPolishModel(
          provider: .gemini,
          id: "gemini-3.6-flash",
          thinkingMode: .geminiLevel("minimal")
        ),
        CloudPolishModel(
          provider: .gemini,
          id: "gemini-3.5-flash-lite",
          thinkingMode: .geminiLevel("minimal")
        ),
      ]
    case .claude:
      return [
        CloudPolishModel(
          provider: .claude,
          id: "claude-haiku-5-5",
          thinkingMode: .claudeDisabled,
          isRecommended: true
        ),
        // Sonnet 5.6 cannot turn thinking off. Low effort is the least it does.
        CloudPolishModel(
          provider: .claude,
          id: "claude-sonnet-5-6",
          thinkingMode: .claudeEffortLow
        ),
        CloudPolishModel(
          provider: .claude,
          id: "claude-sonnet-5-5",
          thinkingMode: .claudeBetweenTools
        ),
      ]
    case .selfHosted:
      return []
    }
  }
}

public struct CloudPolishConfiguration: Codable, Equatable, Sendable {
  public let provider: CloudPolishProvider
  public let model: String
  public let language: String?
  public let customWords: [CustomWordEntry]
  public let timeout: TimeInterval
  public let maxOutputTokens: Int?
  public let temperature: Double?
  public let thinkingMode: CloudPolishThinkingMode?
  public let selfHostedConfig: SelfHostedConfig?
  public let selfHostedSupportsThinking: Bool

  public init(
    provider: CloudPolishProvider,
    model: String,
    language: String? = nil,
    customWords: [CustomWordEntry] = [],
    timeout: TimeInterval = 8.0,
    maxOutputTokens: Int? = nil,
    temperature: Double? = nil,
    thinkingMode: CloudPolishThinkingMode? = nil,
    selfHostedConfig: SelfHostedConfig? = nil,
    selfHostedSupportsThinking: Bool = false
  ) {
    self.provider = provider
    self.model = model
    self.language = language
    self.customWords = customWords
    self.timeout = timeout
    self.maxOutputTokens = maxOutputTokens
    self.temperature = temperature
    self.thinkingMode = thinkingMode
    self.selfHostedConfig = selfHostedConfig
    self.selfHostedSupportsThinking = selfHostedSupportsThinking
  }

  public init(
    model choice: CloudPolishModel,
    language: String? = nil,
    customWords: [CustomWordEntry] = [],
    timeout: TimeInterval = 8.0,
    maxOutputTokens: Int? = nil,
    selfHostedConfig: SelfHostedConfig? = nil,
    selfHostedSupportsThinking: Bool? = nil
  ) {
    self.init(
      provider: choice.provider,
      model: choice.id,
      language: language,
      customWords: customWords,
      timeout: timeout,
      maxOutputTokens: maxOutputTokens,
      temperature: choice.temperature,
      thinkingMode: choice.thinkingMode,
      selfHostedConfig: selfHostedConfig,
      selfHostedSupportsThinking: selfHostedSupportsThinking ?? (choice.supportsThinking == true)
    )
  }
}

public enum CloudPolishFallbackReason: String, Equatable, Codable, Sendable {
  case emptyInput
  case invalidConfiguration
  case apiKeyMissing
  case apiKeyUnreadable
  case apiKeyRejected
  case accessDenied
  case modelUnavailable
  case rateLimited
  case outOfCredits
  case inputTooLong
  case contentBlocked
  case outputTruncated
  case emptyResponse
  case badRequest
  case redirectBlocked
  case providerServerError
  case timedOut
  case cancelled
  case networkError
  case invalidResponse
  case outputRejected
}

public struct CloudPolishResult: Equatable, Sendable {
  public let text: String
  public let didPolish: Bool
  public let fallbackReason: CloudPolishFallbackReason?
  public let guardTripped: String?

  public init(
    text: String,
    didPolish: Bool,
    fallbackReason: CloudPolishFallbackReason? = nil,
    guardTripped: String? = nil
  ) {
    self.text = text
    self.didPolish = didPolish
    self.fallbackReason = fallbackReason
    self.guardTripped = guardTripped
  }
}

package struct ProviderConnectorError: Error, Equatable, Sendable {
  package let reason: CloudPolishFallbackReason

  package init(_ reason: CloudPolishFallbackReason) {
    self.reason = reason
  }
}

package protocol CloudPolishConnector: Sendable {
  func makeRequest(
    apiKey: String,
    prompt: (system: String, user: String),
    configuration: CloudPolishConfiguration
  ) throws -> URLRequest

  func parseResponse(statusCode: Int, data: Data) throws -> String
}
