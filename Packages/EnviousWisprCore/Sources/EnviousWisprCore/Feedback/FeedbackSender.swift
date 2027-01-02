import Foundation

public enum FeedbackTransientFailureReason: Equatable, Sendable {
  case rateLimited
  case serverError(statusCode: Int)
  case redirectBlocked
  case timedOut
  case networkError
  case cancelled
  case invalidResponse
  case invalidDestination
}

public enum FeedbackSendOutcome: Equatable, Sendable {
  case delivered
  case rejectedPermanent(statusCode: Int)
  case retryableFailure(reason: FeedbackTransientFailureReason, retryAfterSeconds: TimeInterval?)
}

public struct FeedbackFlushReport: Equatable, Sendable {
  public let deliveredCount: Int
  public let droppedCount: Int
  public let retriedCount: Int

  public init(deliveredCount: Int, droppedCount: Int, retriedCount: Int) {
    self.deliveredCount = deliveredCount
    self.droppedCount = droppedCount
    self.retriedCount = retriedCount
  }
}

/// Ephemeral, redirect-blocking transport for optional remote feedback delivery.
/// Never caches responses, stores cookies, or sends user IP inference headers.
public final class FeedbackSender: Sendable {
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

  public init() {
    self.session = URLSession(configuration: Self.makeEphemeralSessionConfiguration())
    self.ownsSession = true
  }

  public init(session: URLSession) {
    self.session = session
    self.ownsSession = false
  }

  deinit {
    if ownsSession {
      session.finishTasksAndInvalidate()
    }
  }

  public func makeRequest(
    for payload: FeedbackSubmissionPayload,
    destination: FeedbackDestination
  ) throws -> URLRequest {
    let scheme = destination.endpointURL.scheme?.lowercased()
    guard scheme == "https" || scheme == "http",
      let host = destination.endpointURL.host,
      !host.isEmpty
    else {
      throw FeedbackSenderError.invalidDestination
    }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    let body = try encoder.encode(payload)

    var request = URLRequest(url: destination.endpointURL)
    request.httpMethod = "POST"
    request.httpBody = body
    for (field, value) in destination.headers {
      request.setValue(value, forHTTPHeaderField: field)
    }
    request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue("never", forHTTPHeaderField: "infer_ip")
    return request
  }

  public func send(
    _ payload: FeedbackSubmissionPayload,
    to destination: FeedbackDestination,
    timeout: TimeInterval = 15.0,
    now: Date = Date()
  ) async -> FeedbackSendOutcome {
    guard timeout.isFinite else {
      return .retryableFailure(reason: .invalidDestination, retryAfterSeconds: nil)
    }
    if timeout <= 0 {
      return .retryableFailure(reason: .timedOut, retryAfterSeconds: nil)
    }
    if Task.isCancelled {
      return .retryableFailure(reason: .cancelled, retryAfterSeconds: nil)
    }

    let request: URLRequest
    do {
      request = try makeRequest(for: payload, destination: destination)
    } catch {
      return .retryableFailure(reason: .invalidDestination, retryAfterSeconds: nil)
    }

    return await performRequest(request: request, timeout: timeout, now: now)
  }

  @discardableResult
  public func flush(
    outbox: FeedbackOutbox,
    to destination: FeedbackDestination,
    now: Date = Date(),
    timeout: TimeInterval = 15.0
  ) async throws -> FeedbackFlushReport {
    let due = try outbox.dueRecords(now: now)
    var deliveredCount = 0
    var droppedCount = 0
    var retriedCount = 0

    for record in due {
      if Task.isCancelled { break }
      let outcome = await send(record.payload, to: destination, timeout: timeout, now: now)
      switch outcome {
      case .delivered:
        try outbox.settle(id: record.id, decision: .delivered, now: now)
        deliveredCount += 1
      case .rejectedPermanent:
        try outbox.settle(id: record.id, decision: .dropPermanently, now: now)
        droppedCount += 1
      case .retryableFailure(_, let retryAfterSeconds):
        let delay =
          retryAfterSeconds
          ?? FeedbackOutbox.exponentialBackoffDelay(attemptCount: record.attemptCount)
        try outbox.settle(id: record.id, decision: .retry(delay: delay), now: now)
        retriedCount += 1
      }
    }

    return FeedbackFlushReport(
      deliveredCount: deliveredCount,
      droppedCount: droppedCount,
      retriedCount: retriedCount
    )
  }

  static func parseRetryAfter(
    from response: HTTPURLResponse,
    now: Date = Date()
  ) -> TimeInterval? {
    var candidates: [TimeInterval] = []
    if let raw = response.value(forHTTPHeaderField: "Retry-After")?
      .trimmingCharacters(in: .whitespacesAndNewlines),
      !raw.isEmpty
    {
      if let seconds = TimeInterval(raw), seconds.isFinite {
        candidates.append(max(1, seconds))
      } else {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = formatter.date(from: raw) {
          candidates.append(max(1, date.timeIntervalSince(now)))
        }
      }
    }

    if let rawRateLimits = response.value(forHTTPHeaderField: "x-sentry-rate-limits")?
      .trimmingCharacters(in: .whitespacesAndNewlines),
      !rawRateLimits.isEmpty
    {
      for entry in rawRateLimits.split(separator: ",") {
        let firstField =
          entry.split(separator: ":", maxSplits: 1).first?
          .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let seconds = TimeInterval(firstField), seconds.isFinite, seconds > 0 {
          candidates.append(max(1, seconds))
        }
      }
    }

    return candidates.max()
  }

  private enum FeedbackSenderError: Error {
    case invalidDestination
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
    case outcome(FeedbackSendOutcome)
    case deadlineExpired
    case parentCancelled
  }

  private func performRequest(
    request: URLRequest,
    timeout: TimeInterval,
    now: Date
  ) async -> FeedbackSendOutcome {
    let clampedSeconds = min(timeout, 86_400)
    return await withTaskGroup(of: RaceOutcome.self) { group in
      group.addTask {
        do {
          let delegate = RedirectBlockingDelegate()
          let (_, response) = try await self.session.data(for: request, delegate: delegate)
          guard let httpResponse = response as? HTTPURLResponse else {
            return .outcome(
              .retryableFailure(reason: .invalidResponse, retryAfterSeconds: nil)
            )
          }
          let statusCode = httpResponse.statusCode
          if (300...399).contains(statusCode) {
            return .outcome(
              .retryableFailure(reason: .redirectBlocked, retryAfterSeconds: nil)
            )
          }
          if (200...299).contains(statusCode) {
            return .outcome(.delivered)
          }
          if statusCode == 429 {
            return .outcome(
              .retryableFailure(
                reason: .rateLimited,
                retryAfterSeconds: Self.parseRetryAfter(from: httpResponse, now: now)
              )
            )
          }
          if statusCode == 408 || (500...599).contains(statusCode) {
            return .outcome(
              .retryableFailure(
                reason: .serverError(statusCode: statusCode),
                retryAfterSeconds: Self.parseRetryAfter(from: httpResponse, now: now)
              )
            )
          }
          if (400...499).contains(statusCode) {
            return .outcome(.rejectedPermanent(statusCode: statusCode))
          }
          return .outcome(
            .retryableFailure(reason: .invalidResponse, retryAfterSeconds: nil)
          )
        } catch is CancellationError {
          return .parentCancelled
        } catch let urlError as URLError where urlError.code == .cancelled {
          return .parentCancelled
        } catch let urlError as URLError where urlError.code == .timedOut {
          return .outcome(.retryableFailure(reason: .timedOut, retryAfterSeconds: nil))
        } catch {
          return .outcome(.retryableFailure(reason: .networkError, retryAfterSeconds: nil))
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
        return .retryableFailure(
          reason: Task.isCancelled ? .cancelled : .networkError,
          retryAfterSeconds: nil
        )
      }
      group.cancelAll()

      switch first {
      case .outcome(let result):
        return result
      case .deadlineExpired:
        return .retryableFailure(
          reason: Task.isCancelled ? .cancelled : .timedOut,
          retryAfterSeconds: nil
        )
      case .parentCancelled:
        return .retryableFailure(reason: .cancelled, retryAfterSeconds: nil)
      }
    }
  }
}
