import Foundation
import Security

@testable import EnviousWisprCore

final class InMemoryKeychainBackend: KeychainItemBackend, @unchecked Sendable {
  private struct ItemKey: Hashable {
    let service: String
    let accessGroup: String
    let account: String
  }

  private let lock = NSLock()
  private var storage: [ItemKey: Data] = [:]
  private var copyMatchingOverride: (status: OSStatus, result: AnyObject?)?

  func seed(
    key: String,
    for provider: CloudPolishProvider,
    service: String = "com.enviouswispr.ios.api-keys.test",
    accessGroup: String = "TEAMID.com.enviouswispr.ios.shared"
  ) {
    let itemKey = ItemKey(
      service: service,
      accessGroup: accessGroup,
      account: provider.keychainAccount
    )
    lock.withLock {
      storage[itemKey] = Data(key.utf8)
    }
  }

  func setCopyMatchingOverride(status: OSStatus, result: AnyObject? = nil) {
    lock.withLock {
      copyMatchingOverride = (status, result)
    }
  }

  func copyMatching(_ query: [String: Any]) -> (status: OSStatus, result: AnyObject?) {
    lock.withLock {
      if let override = copyMatchingOverride {
        return override
      }
      guard let key = makeKey(from: query), let data = storage[key] else {
        return (errSecItemNotFound, nil)
      }
      return (errSecSuccess, data as NSData)
    }
  }

  func add(_ attributes: [String: Any]) -> OSStatus {
    lock.withLock {
      guard let key = makeKey(from: attributes),
        let data = attributes[kSecValueData as String] as? Data
      else {
        return errSecParam
      }
      if storage[key] != nil {
        return errSecDuplicateItem
      }
      storage[key] = data
      return errSecSuccess
    }
  }

  func update(_ query: [String: Any], attributesToUpdate: [String: Any]) -> OSStatus {
    lock.withLock {
      guard let key = makeKey(from: query), storage[key] != nil else {
        return errSecItemNotFound
      }
      guard let data = attributesToUpdate[kSecValueData as String] as? Data else {
        return errSecParam
      }
      storage[key] = data
      return errSecSuccess
    }
  }

  func delete(_ query: [String: Any]) -> OSStatus {
    lock.withLock {
      guard let key = makeKey(from: query) else {
        return errSecParam
      }
      return storage.removeValue(forKey: key) != nil ? errSecSuccess : errSecItemNotFound
    }
  }

  private func makeKey(from dict: [String: Any]) -> ItemKey? {
    guard let service = dict[kSecAttrService as String] as? String,
      let accessGroup = dict[kSecAttrAccessGroup as String] as? String,
      let account = dict[kSecAttrAccount as String] as? String
    else {
      return nil
    }
    return ItemKey(service: service, accessGroup: accessGroup, account: account)
  }
}

final class AsyncSignal: @unchecked Sendable {
  private let stream: AsyncStream<Void>
  private let continuation: AsyncStream<Void>.Continuation

  init() {
    let pair = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    self.stream = pair.stream
    self.continuation = pair.continuation
  }

  func signal() {
    continuation.yield(())
    continuation.finish()
  }

  func wait(timeoutSeconds: Double) async -> Bool {
    await withTaskGroup(of: Bool.self) { group in
      group.addTask {
        var iterator = self.stream.makeAsyncIterator()
        _ = await iterator.next()
        return true
      }
      group.addTask {
        // deadline-fallback: bounds signal wait so missing cancellation fails instead of hanging.
        try? await Task.sleep(for: .seconds(timeoutSeconds))
        return false
      }
      let first = await group.next() ?? false
      group.cancelAll()
      return first
    }
  }
}

final class StubURLProtocol: URLProtocol, @unchecked Sendable {
  enum ResponseAction: Sendable {
    case http(statusCode: Int, data: Data)
    case redirect(statusCode: Int, targetURL: URL)
    case nonHTTPResponse
    case error(URLError.Code)
    case hangUntilCancelled
  }

  struct RecordedRequest: @unchecked Sendable {
    let url: URL?
    let httpMethod: String?
    let headers: [String: String]
    let bodyData: Data?
  }

  private final class RouteEntry: @unchecked Sendable {
    let handler: @Sendable (RecordedRequest) -> ResponseAction
    let onStart: (@Sendable () -> Void)?
    let onCancel: (@Sendable () -> Void)?
    var requests: [RecordedRequest] = []

    init(
      handler: @escaping @Sendable (RecordedRequest) -> ResponseAction,
      onStart: (@Sendable () -> Void)?,
      onCancel: (@Sendable () -> Void)?
    ) {
      self.handler = handler
      self.onStart = onStart
      self.onCancel = onCancel
    }
  }

  private static let lock = NSLock()
  nonisolated(unsafe) private static var routes: [String: RouteEntry] = [:]

  private let cancelLock = NSLock()
  private var activeCancelCallback: (@Sendable () -> Void)?
  private var cancelled = false

  static func registerRoute(
    apiKey: String,
    onStart: (@Sendable () -> Void)? = nil,
    onCancel: (@Sendable () -> Void)? = nil,
    handler: @escaping @Sendable (RecordedRequest) -> ResponseAction
  ) {
    lock.withLock {
      routes[apiKey] = RouteEntry(handler: handler, onStart: onStart, onCancel: onCancel)
    }
  }

  static func unregisterRoute(apiKey: String) {
    _ = lock.withLock {
      routes.removeValue(forKey: apiKey)
    }
  }

  static func recordedRequests(for apiKey: String) -> [RecordedRequest] {
    lock.withLock {
      routes[apiKey]?.requests ?? []
    }
  }

  static func makeIsolatedSession() -> URLSession {
    let configuration = CloudPolishClient.makeEphemeralSessionConfiguration()
    configuration.protocolClasses = [StubURLProtocol.self]
    return URLSession(configuration: configuration)
  }

  override class func canInit(with request: URLRequest) -> Bool {
    extractAPIKey(from: request) != nil
  }

  override class func canonicalRequest(for request: URLRequest) -> URLRequest {
    request
  }

  override func startLoading() {
    guard let apiKey = Self.extractAPIKey(from: request) else {
      client?.urlProtocol(self, didFailWithError: URLError(.badURL))
      return
    }

    let recorded = RecordedRequest(
      url: request.url,
      httpMethod: request.httpMethod,
      headers: request.allHTTPHeaderFields ?? [:],
      bodyData: Self.readBody(from: request)
    )

    let entry: RouteEntry? = Self.lock.withLock {
      guard let found = Self.routes[apiKey] else { return nil }
      found.requests.append(recorded)
      return found
    }

    guard let entry else {
      client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
      return
    }

    cancelLock.withLock {
      activeCancelCallback = entry.onCancel
    }
    entry.onStart?()

    let action = entry.handler(recorded)
    let alreadyCancelled = cancelLock.withLock { cancelled }
    if alreadyCancelled { return }

    switch action {
    case .http(let statusCode, let data):
      guard let url = request.url,
        let response = HTTPURLResponse(
          url: url,
          statusCode: statusCode,
          httpVersion: "HTTP/1.1",
          headerFields: ["Content-Type": "application/json"]
        )
      else {
        client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
        return
      }
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: data)
      client?.urlProtocolDidFinishLoading(self)

    case .redirect(let statusCode, let targetURL):
      guard let url = request.url,
        let redirectResponse = HTTPURLResponse(
          url: url,
          statusCode: statusCode,
          httpVersion: "HTTP/1.1",
          headerFields: ["Location": targetURL.absoluteString]
        )
      else {
        client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
        return
      }
      var redirectRequest = URLRequest(url: targetURL)
      redirectRequest.allHTTPHeaderFields = request.allHTTPHeaderFields
      client?.urlProtocol(
        self,
        wasRedirectedTo: redirectRequest,
        redirectResponse: redirectResponse
      )
      client?.urlProtocol(self, didReceive: redirectResponse, cacheStoragePolicy: .notAllowed)
      client?.urlProtocolDidFinishLoading(self)

    case .nonHTTPResponse:
      guard let url = request.url else {
        client?.urlProtocol(self, didFailWithError: URLError(.badURL))
        return
      }
      let response = URLResponse(
        url: url,
        mimeType: "application/json",
        expectedContentLength: 0,
        textEncodingName: "utf-8"
      )
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocolDidFinishLoading(self)

    case .error(let code):
      client?.urlProtocol(self, didFailWithError: URLError(code))

    case .hangUntilCancelled:
      // Leave request open until `stopLoading()` fires from timeout or Task cancellation.
      break
    }
  }

  override func stopLoading() {
    let callback: (@Sendable () -> Void)? = cancelLock.withLock {
      guard !cancelled else { return nil }
      cancelled = true
      let cb = activeCancelCallback
      activeCancelCallback = nil
      return cb
    }
    callback?()
  }

  private static func extractAPIKey(from request: URLRequest) -> String? {
    if let auth = request.value(forHTTPHeaderField: "Authorization"),
      auth.hasPrefix("Bearer ")
    {
      return String(auth.dropFirst("Bearer ".count))
    }
    if let geminiKey = request.value(forHTTPHeaderField: "x-goog-api-key"),
      !geminiKey.isEmpty
    {
      return geminiKey
    }
    if let claudeKey = request.value(forHTTPHeaderField: "x-api-key"),
      !claudeKey.isEmpty
    {
      return claudeKey
    }
    return nil
  }

  private static func readBody(from request: URLRequest) -> Data? {
    if let body = request.httpBody {
      return body
    }
    guard let stream = request.httpBodyStream else {
      return nil
    }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
      let read = stream.read(&buffer, maxLength: buffer.count)
      if read <= 0 { break }
      data.append(buffer, count: read)
    }
    return data
  }
}
