import Foundation
import Network

/// A small web server on this Mac, with byte ranges and an entity tag as the model server has. A
/// test can make it hold back, drop or spoil a file.
final class TestServer: @unchecked Sendable {
  struct Request: Equatable {
    let file: String
    /// The byte a ranged request starts at.
    let from: Int?
  }

  private let listener: NWListener
  private let queue = DispatchQueue(label: "test-server")
  private var files: [String: Data]
  private var held: [String: Int] = [:]
  private var dropped: [String: Int] = [:]
  private var alwaysDropped: [String: Int] = [:]
  private var missing: Set<String> = []
  private var busy: [String: [Int]] = [:]
  private var log: [Request] = []
  private var counts: [AsyncStream<Int>.Continuation] = []
  private var connections: [NWConnection] = []

  private init(files: [String: Data]) throws {
    self.files = files
    listener = try NWListener(using: .tcp, on: .any)
  }

  static func start(files: [String: Data]) async throws -> TestServer {
    let server = try TestServer(files: files)
    server.listener.newConnectionHandler = { [weak server] in server?.accept($0) }
    await withCheckedContinuation { continuation in
      server.listener.stateUpdateHandler = { [weak server] state in
        guard case .ready = state else { return }
        server?.listener.stateUpdateHandler = nil
        continuation.resume()
      }
      server.listener.start(queue: server.queue)
    }
    return server
  }

  deinit { listener.cancel() }

  var address: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)/models")! }
  var requests: [Request] { queue.sync { log } }
  /// How many requests have come, now and after each one more.
  func requestCounts() -> AsyncStream<Int> {
    let (stream, continuation) = AsyncStream.makeStream(of: Int.self)
    queue.sync {
      continuation.yield(log.count)
      counts.append(continuation)
    }
    return stream
  }

  /// Sends only the first bytes of a file, and leaves the connection open.
  func hold(_ file: String, after bytes: Int) { queue.sync { held[file] = bytes } }
  func letGo() { queue.sync { held = [:] } }
  /// Sends the first bytes of a file and then drops the line, once.
  func drop(_ file: String, after bytes: Int) { queue.sync { dropped[file] = bytes } }
  /// Drops the line every time, and answers a ranged request with the whole file again.
  func alwaysDrop(_ file: String, after bytes: Int) { queue.sync { alwaysDropped[file] = bytes } }
  /// Answers with these statuses, one per request, before it serves the file again.
  func busy(_ file: String, _ statuses: Int...) { queue.sync { busy[file] = statuses } }
  func lose(_ file: String) { queue.sync { _ = missing.insert(file) } }
  func find(_ file: String) { queue.sync { _ = missing.remove(file) } }
  func replace(_ file: String, with data: Data) { queue.sync { files[file] = data } }

  private func accept(_ connection: NWConnection) {
    connections.append(connection)
    connection.start(queue: queue)
    read(connection, Data())
  }

  private func read(_ connection: NWConnection, _ soFar: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) {
      [weak self] piece, _, isComplete, error in
      let request = soFar + (piece ?? Data())
      if request.range(of: Data("\r\n\r\n".utf8)) != nil {
        self?.answer(connection, String(decoding: request, as: UTF8.self))
      } else if !isComplete, error == nil {
        self?.read(connection, request)
      }
    }
  }

  private func answer(_ connection: NWConnection, _ request: String) {
    let lines = request.components(separatedBy: "\r\n")
    let file = String(lines[0].split(separator: " ")[1].split(separator: "/").last!)
    let from = lines.first { $0.lowercased().hasPrefix("range: bytes=") }
      .flatMap { Int($0.dropFirst("range: bytes=".count).prefix { $0.isNumber }) }
    log.append(Request(file: file, from: from))
    for count in counts { count.yield(log.count) }
    guard !missing.contains(file), let data = files[file] else {
      let head = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
      connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
      return
    }
    if let status = busy[file]?.first {
      busy[file]?.removeFirst()
      // With a page, as a real server sends.
      let page = Data(repeating: 0x21, count: 5000)
      let head =
        "HTTP/1.1 \(status) Busy\r\nContent-Length: \(page.count)\r\nConnection: close\r\n\r\n"
      connection.send(content: Data(head.utf8) + page, completion: .contentProcessed { _ in })
      return
    }
    let ranged = alwaysDropped[file] == nil ? from : nil
    let start = min(ranged ?? 0, data.count)
    var head = ranged == nil ? "HTTP/1.1 200 OK\r\n" : "HTTP/1.1 206 Partial Content\r\n"
    head += "Content-Length: \(data.count - start)\r\n"
    if ranged != nil {
      head += "Content-Range: bytes \(start)-\(data.count - 1)/\(data.count)\r\n"
    }
    head += "Accept-Ranges: bytes\r\nETag: \"\(file)-1\"\r\n"
    head += "Last-Modified: Thu, 01 Jan 2026 00:00:00 GMT\r\nConnection: close\r\n\r\n"
    var body = Data(data.dropFirst(start))
    let dropAfter = alwaysDropped[file] ?? dropped.removeValue(forKey: file)
    let limit = dropAfter ?? held[file]
    if let limit { body = Data(body.prefix(limit)) }
    connection.send(
      content: Data(head.utf8) + body,
      completion: .contentProcessed { _ in
        if dropAfter != nil { connection.cancel() }
      })
  }
}
