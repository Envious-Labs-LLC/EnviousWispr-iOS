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

public enum CloudPolishThinkingMode: Equatable, Codable, Sendable {
  case openAIEffort(String)
  case geminiBudget(Int)
  case geminiLevel(String)
  case claudeDisabled
  case claudeBetweenTools
  case claudeEffortLow
}

public struct CloudPolishConfiguration: Codable, Equatable, Sendable {
  public let provider: CloudPolishProvider
  public let model: String
  public let language: String?
  public let appName: String?
  public let customWords: [CustomWordEntry]
  public let timeout: TimeInterval
  public let maxOutputTokens: Int?
  public let temperature: Double?
  public let thinkingMode: CloudPolishThinkingMode?

  public init(
    provider: CloudPolishProvider,
    model: String,
    language: String? = nil,
    appName: String? = nil,
    customWords: [CustomWordEntry] = [],
    timeout: TimeInterval = 8.0,
    maxOutputTokens: Int? = nil,
    temperature: Double? = nil,
    thinkingMode: CloudPolishThinkingMode? = nil
  ) {
    self.provider = provider
    self.model = model
    self.language = language
    self.appName = appName
    self.customWords = customWords
    self.timeout = timeout
    self.maxOutputTokens = maxOutputTokens
    self.temperature = temperature
    self.thinkingMode = thinkingMode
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
