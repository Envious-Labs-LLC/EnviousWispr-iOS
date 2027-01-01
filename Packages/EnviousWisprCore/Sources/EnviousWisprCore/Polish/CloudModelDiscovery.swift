import Foundation

public typealias CloudDiscoveryTransport =
  @Sendable (URLRequest) async throws -> (
    Data, URLResponse
  )

public enum KeyCheckVerdict: Equatable, Sendable {
  case valid
  case rejected
  case unreachable(String)
}

public struct DiscoveryResult: Equatable, Sendable {
  public let verdict: KeyCheckVerdict
  public let models: [CloudPolishModel]

  public init(verdict: KeyCheckVerdict, models: [CloudPolishModel]) {
    self.verdict = verdict
    self.models = models
  }
}

public final class CloudModelDiscovery: Sendable {
  private static let maxPages = 10
  private static let requestTimeout: TimeInterval = 15

  static let excludePatterns = [
    "tts", "image", "robotics", "computer-use", "deep-research",
    "gemma", "exp-", "embedding", "aqa", "vision", "nano-banana",
    "lyria", "omni", "antigravity", "gpt-live", "transcribe", "audio",
    "realtime", "search", "codex", "instruct", "-pro",
  ]
  private static let versionedSuffixes = ["-001", "-002", "-003"]
  private static let aliasPatterns = ["latest"]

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

  private let session: URLSession?
  private let transport: CloudDiscoveryTransport

  public init() {
    let delegate = RedirectBlockingDelegate()
    let session = URLSession(
      configuration: CloudPolishClient.makeEphemeralSessionConfiguration(),
      delegate: delegate,
      delegateQueue: nil
    )
    self.session = session
    self.transport = { request in
      try await session.data(for: request, delegate: delegate)
    }
  }

  public init(transport: @escaping CloudDiscoveryTransport) {
    self.session = nil
    self.transport = transport
  }

  package init(session: URLSession) {
    let delegate = RedirectBlockingDelegate()
    self.session = nil
    self.transport = { request in
      try await session.data(for: request, delegate: delegate)
    }
  }

  deinit {
    session?.finishTasksAndInvalidate()
  }

  public func discover(provider: CloudPolishProvider, apiKey: String) async -> DiscoveryResult {
    let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedKey.isEmpty else {
      return DiscoveryResult(verdict: .unreachable("Missing API key."), models: [])
    }

    switch provider {
    case .openAI:
      return await fetchOpenAIModels(apiKey: trimmedKey)
    case .claude:
      return await fetchClaudeModels(apiKey: trimmedKey)
    case .gemini:
      return await fetchGeminiModels(apiKey: trimmedKey)
    }
  }

  public static func merge(
    discovered: [CloudPolishModel],
    for provider: CloudPolishProvider,
    savedModel: CloudPolishModel? = nil
  ) -> [CloudPolishModel] {
    var result: [CloudPolishModel] = []
    var seenIDs: Set<String> = []

    for builtIn in CloudPolishModel.choices(for: provider) {
      if seenIDs.insert(builtIn.id).inserted {
        result.append(builtIn)
      }
    }

    let extraDiscovered =
      discovered
      .filter { $0.provider == provider }
      .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    for model in extraDiscovered {
      if seenIDs.insert(model.id).inserted {
        result.append(model)
      }
    }

    if let savedModel, savedModel.provider == provider, seenIDs.insert(savedModel.id).inserted {
      result.append(savedModel)
    }

    return result
  }

  // MARK: - OpenAI

  private func fetchOpenAIModels(apiKey: String) async -> DiscoveryResult {
    guard let url = URL(string: "https://api.openai.com/v1/models") else {
      return DiscoveryResult(verdict: .unreachable("Invalid URL."), models: [])
    }
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.timeoutInterval = Self.requestTimeout
    request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

    switch await performJSONRequest(request, provider: .openAI) {
    case .failure(let verdict):
      return DiscoveryResult(verdict: verdict, models: [])
    case .success(let json):
      guard let rows = json["data"] as? [[String: Any]] else {
        return DiscoveryResult(verdict: .unreachable("Invalid response."), models: [])
      }
      let builtIns = Dictionary(
        uniqueKeysWithValues: CloudPolishModel.choices(for: .openAI).map { ($0.id, $0) }
      )
      var seen: Set<String> = []
      var models: [CloudPolishModel] = []
      for row in rows {
        guard let id = row["id"] as? String else { continue }
        guard Self.isOpenAICandidate(id) else { continue }
        guard seen.insert(id).inserted else { continue }
        models.append(Self.makeModel(id: id, provider: .openAI, builtIns: builtIns))
      }
      return DiscoveryResult(verdict: .valid, models: models)
    }
  }

  static func isOpenAICandidate(_ id: String) -> Bool {
    let lowered = id.lowercased()
    let isChatFamily =
      lowered.hasPrefix("gpt-") || lowered.hasPrefix("o-") || lowered.hasPrefix("o1")
      || lowered.hasPrefix("o3") || lowered.hasPrefix("o4") || lowered.hasPrefix("chatgpt-")
    guard isChatFamily else { return false }
    return !isExcludedID(id)
  }

  // MARK: - Claude

  private func fetchClaudeModels(apiKey: String) async -> DiscoveryResult {
    let builtIns = Dictionary(
      uniqueKeysWithValues: CloudPolishModel.choices(for: .claude).map { ($0.id, $0) }
    )
    var seenIDs: Set<String> = []
    var models: [CloudPolishModel] = []
    var afterID: String?
    var seenCursors: Set<String> = []

    for page in 0..<Self.maxPages {
      guard let request = makeClaudeRequest(apiKey: apiKey, afterID: afterID) else {
        if page == 0 {
          return DiscoveryResult(verdict: .unreachable("Invalid URL."), models: [])
        }
        break
      }

      switch await performJSONRequest(request, provider: .claude) {
      case .failure(let verdict):
        if page == 0 {
          return DiscoveryResult(verdict: verdict, models: [])
        }
        return DiscoveryResult(verdict: .valid, models: models)
      case .success(let json):
        guard let rows = json["data"] as? [[String: Any]] else {
          if page == 0 {
            return DiscoveryResult(verdict: .unreachable("Invalid response."), models: [])
          }
          return DiscoveryResult(verdict: .valid, models: models)
        }
        for row in rows {
          guard let id = row["id"] as? String else { continue }
          guard Self.isClaudeCandidate(id) else { continue }
          guard seenIDs.insert(id).inserted else { continue }
          models.append(Self.makeModel(id: id, provider: .claude, builtIns: builtIns))
        }

        let hasMore = (json["has_more"] as? Bool) ?? false
        let lastID = json["last_id"] as? String
        guard hasMore, let nextCursor = lastID, !nextCursor.isEmpty,
          seenCursors.insert(nextCursor).inserted
        else {
          return DiscoveryResult(verdict: .valid, models: models)
        }
        afterID = nextCursor
      }
    }

    return DiscoveryResult(verdict: .valid, models: models)
  }

  private func makeClaudeRequest(apiKey: String, afterID: String?) -> URLRequest? {
    guard var components = URLComponents(string: "https://api.anthropic.com/v1/models") else {
      return nil
    }
    var items = [URLQueryItem(name: "limit", value: "1000")]
    if let afterID {
      items.append(URLQueryItem(name: "after_id", value: afterID))
    }
    components.queryItems = items
    guard let url = components.url else { return nil }
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.timeoutInterval = Self.requestTimeout
    request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
    request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
    return request
  }

  static func isClaudeCandidate(_ id: String) -> Bool {
    let lowered = id.lowercased()
    guard lowered.hasPrefix("claude-") else { return false }
    return !isExcludedID(id)
  }

  // MARK: - Gemini

  private func fetchGeminiModels(apiKey: String) async -> DiscoveryResult {
    let builtIns = Dictionary(
      uniqueKeysWithValues: CloudPolishModel.choices(for: .gemini).map { ($0.id, $0) }
    )
    var seenIDs: Set<String> = []
    var models: [CloudPolishModel] = []
    var pageToken: String?
    var seenCursors: Set<String> = []

    for page in 0..<Self.maxPages {
      guard let request = makeGeminiRequest(apiKey: apiKey, pageToken: pageToken) else {
        if page == 0 {
          return DiscoveryResult(verdict: .unreachable("Invalid URL."), models: [])
        }
        break
      }

      switch await performJSONRequest(request, provider: .gemini) {
      case .failure(let verdict):
        if page == 0 {
          return DiscoveryResult(verdict: verdict, models: [])
        }
        return DiscoveryResult(verdict: .valid, models: models)
      case .success(let json):
        let rows: [[String: Any]]
        if let rawModels = json["models"] {
          guard let parsed = rawModels as? [[String: Any]] else {
            if page == 0 {
              return DiscoveryResult(verdict: .unreachable("Invalid response."), models: [])
            }
            return DiscoveryResult(verdict: .valid, models: models)
          }
          rows = parsed
        } else {
          rows = []
        }

        for row in rows {
          guard let rawName = row["name"] as? String else { continue }
          guard let methods = row["supportedGenerationMethods"] as? [String],
            methods.contains("generateContent")
          else { continue }
          let stripped =
            rawName.hasPrefix("models/")
            ? String(rawName.dropFirst("models/".count))
            : rawName
          guard let id = GeminiConnector.validateModel(stripped) else { continue }
          guard !Self.isExcludedID(id) else { continue }
          guard seenIDs.insert(id).inserted else { continue }
          models.append(Self.makeModel(id: id, provider: .gemini, builtIns: builtIns))
        }

        let nextToken = json["nextPageToken"] as? String
        guard let token = nextToken, !token.isEmpty,
          seenCursors.insert(token).inserted
        else {
          return DiscoveryResult(verdict: .valid, models: models)
        }
        pageToken = token
      }
    }

    return DiscoveryResult(verdict: .valid, models: models)
  }

  private func makeGeminiRequest(apiKey: String, pageToken: String?) -> URLRequest? {
    guard
      var components = URLComponents(
        string: "https://generativelanguage.googleapis.com/v1beta/models")
    else {
      return nil
    }
    if let pageToken {
      components.queryItems = [URLQueryItem(name: "pageToken", value: pageToken)]
    }
    guard let url = components.url else { return nil }
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.timeoutInterval = Self.requestTimeout
    request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
    return request
  }

  // MARK: - Shared Helpers

  private enum JSONFetchOutcome {
    case success([String: Any])
    case failure(KeyCheckVerdict)
  }

  private func performJSONRequest(
    _ request: URLRequest,
    provider: CloudPolishProvider
  ) async -> JSONFetchOutcome {
    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await transport(request)
    } catch is CancellationError {
      return .failure(.unreachable("Cancelled."))
    } catch let urlError as URLError where urlError.code == .cancelled {
      return .failure(.unreachable("Cancelled."))
    } catch let urlError as URLError where urlError.code == .timedOut {
      return .failure(.unreachable("Timed out."))
    } catch {
      return .failure(.unreachable("Network error."))
    }

    guard let httpResponse = response as? HTTPURLResponse else {
      return .failure(.unreachable("Invalid response."))
    }

    if (300...399).contains(httpResponse.statusCode) {
      return .failure(.unreachable("Redirect blocked."))
    }

    guard httpResponse.statusCode == 200 else {
      let bodyString = String(data: data, encoding: .utf8) ?? ""
      return .failure(
        Self.classifyHTTPError(
          provider: provider, statusCode: httpResponse.statusCode, bodyString: bodyString))
    }

    guard let object = try? JSONSerialization.jsonObject(with: data),
      let json = object as? [String: Any]
    else {
      return .failure(.unreachable("Invalid response."))
    }
    return .success(json)
  }

  static func classifyHTTPError(
    provider: CloudPolishProvider,
    statusCode: Int,
    bodyString: String
  ) -> KeyCheckVerdict {
    let reason: CloudPolishFallbackReason
    switch provider {
    case .openAI:
      reason = OpenAIConnector.classify(statusCode: statusCode, bodyString: bodyString)
    case .claude:
      reason = ClaudeConnector.classify(statusCode: statusCode, bodyString: bodyString)
    case .gemini:
      reason = GeminiConnector.classify(statusCode: statusCode, bodyString: bodyString)
    }

    switch reason {
    case .apiKeyRejected, .accessDenied:
      return .rejected
    case .rateLimited:
      return .unreachable("Rate limited (HTTP \(statusCode)).")
    case .outOfCredits:
      return .unreachable("Account out of credits (HTTP \(statusCode)).")
    case .redirectBlocked:
      return .unreachable("Redirect blocked.")
    case .providerServerError:
      return .unreachable("Server error (HTTP \(statusCode)).")
    default:
      return .unreachable("HTTP \(statusCode).")
    }
  }

  static func isExcludedID(_ id: String) -> Bool {
    let lowered = id.lowercased()
    if excludePatterns.contains(where: { lowered.contains($0) }) { return true }
    if versionedSuffixes.contains(where: { lowered.hasSuffix($0) }) { return true }
    if aliasPatterns.contains(where: { lowered.contains($0) }) { return true }
    return false
  }

  private static func makeModel(
    id: String,
    provider: CloudPolishProvider,
    builtIns: [String: CloudPolishModel]
  ) -> CloudPolishModel {
    if let builtIn = builtIns[id] {
      return builtIn
    }
    return CloudPolishModel(provider: provider, id: id)
  }
}
