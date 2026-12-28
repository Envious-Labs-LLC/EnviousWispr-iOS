import Foundation
import Sentry
import Synchronization

/// Tells us when the app crashes or freezes, and where in our code. Never with words: a report is
/// cut down to the short list in `cut` just before it leaves.
public enum Crashes {
  /// Each kind goes at most once a day: ten of the same say no more than one.
  public static func start(
    sendingTo address: String, settings: sending UserDefaults,
    device: @escaping @Sendable () -> String?
  ) {
    let limit = Limit(settings: settings)
    SentrySDK.start { options in
      set(options, address: address)
      options.beforeSend = { event in
        guard let event = cut(event, device: device()), limit.allows(kind(of: event)) else {
          return nil
        }
        return event
      }
    }
  }

  static func set(_ options: Options, address: String) {
    options.dsn = address
    options.environment = "testflight"
    // As in the Mac app: a shorter one is a stall, not something to look into.
    options.appHangTimeoutInterval = 5
    options.sendDefaultPii = false
    options.enableAutoSessionTracking = false
    options.enableWatchdogTerminationTracking = false
    options.enableAutoPerformanceTracing = false
    options.enableAutoBreadcrumbTracking = false
    options.enableNetworkBreadcrumbs = false
    options.enableNetworkTracking = false
    options.enableCaptureFailedRequests = false
    options.enableSwizzling = false
    options.enableMetrics = false
    options.sendClientReports = false
    options.maxBreadcrumbs = 0
  }

  // MARK: - What may leave

  /// Without words, names of files or anything else that is not on this list. Nil: not a crash or
  /// freeze.
  static func cut(_ event: Event, device: String?) -> Event? {
    guard let exceptions = event.exceptions, !exceptions.isEmpty,
      // Those whose screen still moves point nowhere useful.
      !exceptions.contains(where: { $0.type?.contains("Non Fully Blocked") == true })
    else { return nil }
    exceptions.forEach(cut)
    for thread in event.threads ?? [] {
      thread.name = nil
      cut(thread.stacktrace)
    }
    cut(event.stacktrace)
    for image in event.debugMeta ?? [] {
      image.codeFile = image.codeFile.map { ($0 as NSString).lastPathComponent }
    }
    event.context = [
      "device": event.context?["device"]?.filter { ["family", "model"].contains($0.key) } ?? [:],
      "os": event.context?["os"]?.filter { ["name", "version", "build"].contains($0.key) } ?? [:],
    ]
    // Without an address, Sentry's server takes the connection's and adds the city.
    let user = User()
    user.ipAddress = "0.0.0.0"
    user.userId = device
    event.user = user
    event.tags = ["app": "enviouswispr-ios"].merging(
      device.map { ["analytics.distinct_id": $0] } ?? [:]
    ) { $1 }
    event.message = nil
    event.error = nil
    event.logger = nil
    event.serverName = nil
    event.transaction = nil
    event.extra = nil
    event.modules = nil
    event.fingerprint = nil
    event.breadcrumbs = nil
    event.request = nil
    return event
  }

  private static func cut(_ exception: Exception) {
    exception.type = name(exception.type)
    exception.value = nil
    exception.module = nil
    if let old = exception.mechanism {
      let new = Mechanism(type: old.type)
      new.handled = old.handled
      exception.mechanism = new
    }
    cut(exception.stacktrace)
  }

  /// The system's own names only. Sentry makes the others out of what the code said as it crashed.
  private static func name(_ type: String?) -> String {
    let known = /(EXC_|SIG|NS)[A-Za-z_]{1,60}|(Fatal )?App Hang Fully Blocked|App Hanging/
    guard let type, type == "C++ Exception" || type.wholeMatch(of: known) != nil else {
      return "Crash"
    }
    return type
  }

  /// Addresses only: we have the names ourselves. Registers can hold short texts.
  private static func cut(_ stack: SentryStacktrace?) {
    guard let stack else { return }
    stack.registers = [:]
    for frame in stack.frames {
      frame.symbolAddress = nil
      frame.fileName = nil
      frame.function = nil
      frame.module = nil
      frame.package = frame.package.map { ($0 as NSString).lastPathComponent }
      frame.contextLine = nil
      frame.preContext = nil
      frame.postContext = nil
      frame.vars = nil
    }
  }

  // MARK: - How often

  /// What happened, and where in our own code: the last of our frames, as an offset, since iOS
  /// loads the app at another address each time.
  static func kind(of event: Event) -> String {
    let exception = event.exceptions?.last
    let ours = exception?.stacktrace?.frames.last { $0.inApp?.boolValue == true }
    let place = zip(number(ours?.instructionAddress), number(ours?.imageAddress))
      .map { String($0 &- $1, radix: 16) }
    return "\(exception?.type ?? "") \(place ?? "")"
  }

  private static func number(_ text: String?) -> UInt64? {
    text.flatMap { UInt64($0.dropFirst(2), radix: 16) }
  }

  private static func zip<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    if let a, let b { (a, b) } else { nil }
  }

  final class Limit: Sendable {
    private static let key = "tester.crashes"
    private let settings: Mutex<UserDefaults>

    init(settings: sending UserDefaults) { self.settings = Mutex(settings) }

    func allows(_ kind: String, on day: Date = .now) -> Bool {
      let today = day.formatted(.iso8601.year().month().day())
      return settings.withLock { settings in
        let saved = settings.dictionary(forKey: Self.key) as? [String: [String]]
        let sent = saved?[today] ?? []
        guard !sent.contains(kind) else { return false }
        settings.set([today: sent + [kind]], forKey: Self.key)
        return true
      }
    }
  }
}
