import Foundation

public enum CloudPolishProvider: String, Codable, CaseIterable, Hashable, Sendable {
  case openAI
  case gemini
  case claude

  public var keychainAccount: String {
    switch self {
    case .openAI:
      return "openai-api-key"
    case .gemini:
      return "gemini-api-key"
    case .claude:
      return "claude-api-key"
    }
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

public enum CloudPolishThinkingMode: Equatable, Hashable, Codable, Sendable {
  case openAIEffort(String)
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

  public init(
    provider: CloudPolishProvider,
    id: String,
    thinkingMode: CloudPolishThinkingMode? = nil,
    temperature: Double? = nil,
    isRecommended: Bool = false
  ) {
    self.provider = provider
    self.id = id
    self.thinkingMode = thinkingMode
    self.temperature = temperature
    self.isRecommended = isRecommended
  }

  public static func choices(for provider: CloudPolishProvider) -> [CloudPolishModel] {
    switch provider {
    case .openAI:
      return [
        CloudPolishModel(
          provider: .openAI,
          id: "gpt-5.6-luna",
          thinkingMode: .openAIEffort("none"),
          temperature: nil,
          isRecommended: true
        ),
        CloudPolishModel(
          provider: .openAI,
          id: "gpt-5.6-terra",
          thinkingMode: .openAIEffort("none"),
          temperature: nil,
          isRecommended: false
        ),
        CloudPolishModel(
          provider: .openAI,
          id: "gpt-4.1-mini",
          thinkingMode: nil,
          temperature: 0.0,
          isRecommended: false
        ),
      ]
    case .gemini:
      return [
        CloudPolishModel(
          provider: .gemini,
          id: "gemini-3.8-flash",
          thinkingMode: .geminiLevel("low"),
          temperature: 0.0,
          isRecommended: true
        ),
        CloudPolishModel(
          provider: .gemini,
          id: "gemini-3.6-flash",
          thinkingMode: .geminiLevel("minimal"),
          temperature: 0.0,
          isRecommended: false
        ),
        CloudPolishModel(
          provider: .gemini,
          id: "gemini-2.5-flash",
          thinkingMode: .geminiBudget(0),
          temperature: 0.0,
          isRecommended: false
        ),
      ]
    case .claude:
      return [
        CloudPolishModel(
          provider: .claude,
          id: "claude-haiku-5-5",
          thinkingMode: .claudeDisabled,
          temperature: nil,
          isRecommended: true
        ),
        CloudPolishModel(
          provider: .claude,
          id: "claude-sonnet-5",
          thinkingMode: .claudeDisabled,
          temperature: nil,
          isRecommended: false
        ),
        CloudPolishModel(
          provider: .claude,
          id: "claude-sonnet-5-5",
          thinkingMode: .claudeBetweenTools,
          temperature: nil,
          isRecommended: false
        ),
      ]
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

  public init(
    provider: CloudPolishProvider,
    model: String,
    language: String? = nil,
    customWords: [CustomWordEntry] = [],
    timeout: TimeInterval = 8.0,
    maxOutputTokens: Int? = nil,
    temperature: Double? = nil,
    thinkingMode: CloudPolishThinkingMode? = nil
  ) {
    self.provider = provider
    self.model = model
    self.language = language
    self.customWords = customWords
    self.timeout = timeout
    self.maxOutputTokens = maxOutputTokens
    self.temperature = temperature
    self.thinkingMode = thinkingMode
  }

  public init(
    model choice: CloudPolishModel,
    language: String? = nil,
    customWords: [CustomWordEntry] = [],
    timeout: TimeInterval = 8.0,
    maxOutputTokens: Int? = nil
  ) {
    self.init(
      provider: choice.provider,
      model: choice.id,
      language: language,
      customWords: customWords,
      timeout: timeout,
      maxOutputTokens: maxOutputTokens,
      temperature: choice.temperature,
      thinkingMode: choice.thinkingMode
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
