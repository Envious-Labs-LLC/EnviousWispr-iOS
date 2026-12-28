import Foundation
import Sentry
import Testing

@testable import EnviousWisprCrashes

@Suite struct CrashesTests {
  private static let word = "marzipan"
  private static let device = "3f9a1c00-1111-4222-8333-444455556666"

  /// With the word in every place that takes a text.
  private static func crash(
    type: String = "EXC_BREAKPOINT", at address: UInt64 = 0x1_0000_4242,
    image: UInt64 = 0x1_0000_0000
  ) -> Event {
    let frame = Frame()
    frame.instructionAddress = "0x" + String(address, radix: 16)
    frame.imageAddress = "0x" + String(image, radix: 16)
    frame.inApp = true
    frame.symbolAddress = word
    frame.fileName = word
    frame.function = word
    frame.module = word
    frame.package = "/\(word)/EnviousWispr"
    frame.contextLine = word
    frame.preContext = [word]
    frame.postContext = [word]
    frame.vars = ["said": word]
    let stack = SentryStacktrace(frames: [frame], registers: ["x0": word])

    let mechanism = Mechanism(type: "mach")
    mechanism.handled = false
    mechanism.desc = word
    mechanism.data = ["said": word]
    mechanism.helpLink = word
    mechanism.meta = MechanismContext()
    mechanism.meta?.signal = ["name": word]
    let exception = Exception(value: word, type: type)
    exception.module = word
    exception.mechanism = mechanism
    exception.stacktrace = stack

    let thread = SentryThread(threadId: 1)
    thread.name = word
    thread.stacktrace = SentryStacktrace(frames: [frame], registers: ["x1": word])

    let image = DebugMeta()
    image.codeFile = "/\(word)/EnviousWispr"
    image.debugID = "A1"

    let event = Event(level: .fatal)
    event.exceptions = [exception]
    event.threads = [thread]
    event.stacktrace = stack
    event.debugMeta = [image]
    event.context = [
      "device": ["model": "iPhone16,2", "name": word], "os": ["version": "26.6", "said": word],
      "app": ["said": word], word: ["said": word],
    ]
    event.user = User(userId: word)
    event.tags = [word: word]
    event.message = SentryMessage(formatted: word)
    event.error = NSError(domain: word, code: 1)
    event.logger = word
    event.serverName = word
    event.transaction = word
    event.extra = ["said": word]
    event.modules = [word: word]
    event.fingerprint = [word]
    event.breadcrumbs = [Breadcrumb(level: .info, category: word)]
    let request = SentryRequest()
    request.url = word
    event.request = request
    return event
  }

  @Test func noWordLeaves() throws {
    #expect("\(Self.crash().serialize())".contains(Self.word))
    let event = try #require(Crashes.cut(Self.crash(), device: Self.device))
    let sent = "\(event.serialize())"
    #expect(!sent.contains(Self.word))
    #expect(sent.contains("0x100004242") && sent.contains("iPhone16,2"))
    #expect(event.user?.userId == Self.device && event.user?.ipAddress == "0.0.0.0")
    #expect(event.tags?["analytics.distinct_id"] == Self.device)
    #expect(event.exceptions?.first?.type == "EXC_BREAKPOINT")
  }

  /// Sentry takes the kind from what the code said as it crashed.
  @Test(arguments: [
    ("SIGABRT", "SIGABRT"), ("NSRangeException", "NSRangeException"),
    ("App Hang Fully Blocked", "App Hang Fully Blocked"),
    ("Fatal App Hang Fully Blocked", "Fatal App Hang Fully Blocked"),
    ("marzipan", "Crash"), ("NS marzipan", "Crash"),
  ]) func theKindIsTheSystems(type: String, sent: String) {
    let event = Crashes.cut(Self.crash(type: type), device: nil)
    #expect(event?.exceptions?.first?.type == sent)
    #expect(event?.user?.userId == nil && event?.user?.ipAddress == "0.0.0.0")
    #expect(event?.tags == ["app": "enviouswispr-ios"])
  }

  @Test func whatIsNoCrashStays() {
    #expect(Crashes.cut(Event(level: .error), device: nil) == nil)
    #expect(Crashes.cut(Self.crash(type: "App Hang Non Fully Blocked"), device: nil) == nil)
  }

  @Test func eachKindGoesOnceADay() throws {
    let name = "crashes-\(UUID().uuidString)"
    defer { UserDefaults().removePersistentDomain(forName: name) }
    let limit = Crashes.Limit(settings: try #require(UserDefaults(suiteName: name)))
    let day = Date(timeIntervalSince1970: 1_800_000_000)
    let first = Crashes.kind(of: Self.crash())
    // The same place, with the app loaded elsewhere.
    let again = Crashes.kind(of: Self.crash(at: 0x2_0000_4242, image: 0x2_0000_0000))
    let other = Crashes.kind(of: Self.crash(at: 0x1_0000_5000))
    #expect(limit.allows(first, on: day))
    #expect(!limit.allows(again, on: day))
    #expect(limit.allows(other, on: day))
    #expect(!limit.allows(first, on: day))
    #expect(limit.allows(first, on: day + 86_400))
  }

  @Test func nothingElseIsOn() {
    let options = Options()
    Crashes.set(options, address: "https://a@o1.ingest.us.sentry.io/2")
    #expect(options.enableCrashHandler && options.enableAppHangTracking)
    #expect(options.appHangTimeoutInterval == 5)
    #expect(!options.enableMemoryIntrospection && !options.enableLogs && !options.enableMetrics)
    #expect(!options.enableAutoSessionTracking && !options.enableSwizzling)
    #expect(options.tracesSampleRate == nil && !options.sendDefaultPii)
  }
}
