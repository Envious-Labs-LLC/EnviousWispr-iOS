import Foundation

public final class CloudPolishClient: Sendable {
  private let keyStore: KeychainAPIKeyStore
  private let session: URLSession
  private let ownsSession: Bool

  public static func makeEphemeralSessionConfiguration() -> URLSessionConfiguration {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.urlCredentialStorage = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    return configuration
  }

  public init(keyStore: KeychainAPIKeyStore) {
    self.keyStore = keyStore
    self.session = URLSession(configuration: Self.makeEphemeralSessionConfiguration())
    self.ownsSession = true
  }

  public init(keyStore: KeychainAPIKeyStore, session: URLSession) {
    self.keyStore = keyStore
    self.session = session
    self.ownsSession = false
  }

  deinit {
    if ownsSession {
      session.finishTasksAndInvalidate()
    }
  }

  public func polish(
    _ cleanedText: String,
    configuration: CloudPolishConfiguration
  ) async -> CloudPolishResult {
    if cleanedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return CloudPolishResult(
        text: cleanedText,
        didPolish: false,
        fallbackReason: .emptyInput
      )
    }

    guard configuration.timeout.isFinite else {
      return CloudPolishResult(
        text: cleanedText,
        didPolish: false,
        fallbackReason: .invalidConfiguration
      )
    }

    if let temperature = configuration.temperature, !temperature.isFinite {
      return CloudPolishResult(
        text: cleanedText,
        didPolish: false,
        fallbackReason: .invalidConfiguration
      )
    }

    let trimmedModel = configuration.model.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedModel.isEmpty else {
      return CloudPolishResult(
        text: cleanedText,
        didPolish: false,
        fallbackReason: .invalidConfiguration
      )
    }
    if configuration.provider == .gemini,
      GeminiConnector.validateModel(configuration.model) == nil
    {
      return CloudPolishResult(
        text: cleanedText,
        didPolish: false,
        fallbackReason: .invalidConfiguration
      )
    }
    let prevalidatedSelfHostedURL: URL?
    if configuration.provider == .selfHosted {
      guard let url = SelfHostedConnector.resolveChatURL(for: configuration.selfHostedConfig) else {
        return CloudPolishResult(
          text: cleanedText,
          didPolish: false,
          fallbackReason: .invalidConfiguration
        )
      }
      prevalidatedSelfHostedURL = url
    } else {
      prevalidatedSelfHostedURL = nil
    }

    if configuration.timeout <= 0 {
      return CloudPolishResult(
        text: cleanedText,
        didPolish: false,
        fallbackReason: .timedOut
      )
    }

    if Task.isCancelled {
      return CloudPolishResult(
        text: cleanedText,
        didPolish: false,
        fallbackReason: .cancelled
      )
    }

    let keyOutcome = Result {
      try keyStore.readKey(
        for: configuration.provider,
        selfHosted: configuration.selfHostedConfig
      )
    }
    if Task.isCancelled {
      return CloudPolishResult(
        text: cleanedText,
        didPolish: false,
        fallbackReason: .cancelled
      )
    }

    let apiKey: String
    switch keyOutcome {
    case .success(let storedKey?):
      apiKey = storedKey
    case .success(nil):
      guard !configuration.provider.requiresAPIKey else {
        return CloudPolishResult(
          text: cleanedText,
          didPolish: false,
          fallbackReason: .apiKeyMissing
        )
      }
      apiKey = ""
    case .failure:
      return CloudPolishResult(
        text: cleanedText,
        didPolish: false,
        fallbackReason: .apiKeyUnreadable
      )
    }

    let connector = Self.connector(
      for: configuration, prevalidatedSelfHostedURL: prevalidatedSelfHostedURL)
    let prompt = CloudFixedPromptBuilder.build(
      transcript: cleanedText,
      configuration: configuration
    )

    let request: URLRequest
    do {
      request = try connector.makeRequest(
        apiKey: apiKey,
        prompt: prompt,
        configuration: configuration
      )
    } catch let error as ProviderConnectorError {
      return CloudPolishResult(
        text: cleanedText,
        didPolish: false,
        fallbackReason: error.reason
      )
    } catch {
      return CloudPolishResult(
        text: cleanedText,
        didPolish: false,
        fallbackReason: .invalidConfiguration
      )
    }

    let networkOutcome = await performRequestWithDeadline(
      request: request,
      connector: connector,
      timeout: configuration.timeout,
      session: session
    )

    let rawOutput: String
    switch networkOutcome {
    case .success(let text):
      rawOutput = text
    case .failure(let error):
      return CloudPolishResult(
        text: cleanedText,
        didPolish: false,
        fallbackReason: error.reason
      )
    }

    let filtered = EnviousOutputFilter.filter(input: cleanedText, output: rawOutput)
    guard filtered.accepted else {
      return CloudPolishResult(
        text: cleanedText,
        didPolish: false,
        fallbackReason: filtered.fallbackReason,
        guardTripped: filtered.guardTripped
      )
    }

    return CloudPolishResult(
      text: filtered.text,
      didPolish: true,
      fallbackReason: nil,
      guardTripped: filtered.guardTripped
    )
  }

  private static func connector(
    for configuration: CloudPolishConfiguration,
    prevalidatedSelfHostedURL: URL? = nil
  ) -> any CloudPolishConnector {
    switch configuration.provider {
    case .openAI:
      return OpenAIConnector()
    case .gemini:
      return GeminiConnector()
    case .claude:
      return ClaudeConnector()
    case .selfHosted:
      return SelfHostedConnector(
        style: configuration.selfHostedConfig?.apiStyle ?? .openAICompatible,
        prevalidatedEndpointURL: prevalidatedSelfHostedURL
      )
    }
  }

  private final class RedirectBlockingDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
      _ session: URLSession,
      task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse,
      newRequest request: URLRequest,
      completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
      completionHandler(nil)
    }
  }

  private enum RaceOutcome: Sendable {
    case response(Result<String, ProviderConnectorError>)
    case deadlineExpired
    case parentCancelled
  }

  private func performRequestWithDeadline(
    request: URLRequest,
    connector: any CloudPolishConnector,
    timeout: TimeInterval,
    session: URLSession
  ) async -> Result<String, ProviderConnectorError> {
    let clampedSeconds = min(timeout, 86_400)
    return await withTaskGroup(of: RaceOutcome.self) { group in
      group.addTask {
        do {
          let delegate = RedirectBlockingDelegate()
          let (data, response) = try await session.data(for: request, delegate: delegate)
          guard let httpResponse = response as? HTTPURLResponse else {
            return .response(.failure(ProviderConnectorError(.invalidResponse)))
          }
          if (300...399).contains(httpResponse.statusCode) {
            return .response(.failure(ProviderConnectorError(.redirectBlocked)))
          }
          let parsed = try connector.parseResponse(
            statusCode: httpResponse.statusCode,
            data: data
          )
          return .response(.success(parsed))
        } catch let error as ProviderConnectorError {
          return .response(.failure(error))
        } catch is CancellationError {
          return .parentCancelled
        } catch let urlError as URLError where urlError.code == .cancelled {
          return .parentCancelled
        } catch let urlError as URLError where urlError.code == .timedOut {
          return .response(.failure(ProviderConnectorError(.timedOut)))
        } catch {
          return .response(.failure(ProviderConnectorError(.networkError)))
        }
      }

      group.addTask {
        do {
          try await Task.sleep(for: .seconds(clampedSeconds), clock: .continuous)
          return .deadlineExpired
        } catch {
          return .parentCancelled
        }
      }

      guard let first = await group.next() else {
        return .failure(ProviderConnectorError(Task.isCancelled ? .cancelled : .networkError))
      }
      group.cancelAll()

      switch first {
      case .response(let result):
        return result
      case .deadlineExpired:
        return .failure(ProviderConnectorError(Task.isCancelled ? .cancelled : .timedOut))
      case .parentCancelled:
        return .failure(ProviderConnectorError(.cancelled))
      }
    }
  }
}
