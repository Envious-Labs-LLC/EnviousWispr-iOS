import Foundation
import Synchronization
import Testing

@testable import EnviousWisprCore

@MainActor
@Suite("StarPartyLedger")
struct StarPartyLedgerTests {
  private static let day: TimeInterval = 24 * 60 * 60

  private func makeLedger() throws -> (ledger: StarPartyLedger, defaults: UserDefaults) {
    let suiteName = "star-party-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defaults.removePersistentDomain(forName: suiteName)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return (
      StarPartyLedger(defaults: defaults, calendar: calendar, timeZone: { .gmt }),
      defaults
    )
  }

  @Test("a current user reaches the milestone after 10 dictations, and never again once answered")
  func currentUserThresholdAndOutcomePersistence() throws {
    let (ledger, defaults) = try makeLedger()
    let start = Date(timeIntervalSince1970: 1_790_000_000)

    let firstNine = (0..<9).map { index in
      let time = start.addingTimeInterval(Double(index) * 10)
      return (id: UUID(), startedAt: time, completedAt: time + 2 as Date?, wordCount: 15)
    }
    #expect(ledger.sync(delivered: firstNine, isSetupComplete: true) == false)

    let tenthTime = start.addingTimeInterval(90)
    let tenth = (
      id: UUID(), startedAt: tenthTime, completedAt: tenthTime + 2 as Date?, wordCount: 15
    )
    #expect(ledger.sync(delivered: firstNine + [tenth], isSetupComplete: true) == true)
    #expect(ledger.progress?.dictations == 10)
    #expect(ledger.progress?.words == 150)

    ledger.record(.noThanks)
    #expect(ledger.hasShown == true)
    #expect(ledger.storedOutcome == .noThanks)
    #expect(ledger.progress?.seenIDs.isEmpty == true)

    let reloaded = StarPartyLedger(defaults: defaults)
    #expect(reloaded.hasShown == true)
    #expect(
      reloaded.sync(
        delivered: [
          (id: UUID(), startedAt: tenthTime + 600, completedAt: tenthTime + 605, wordCount: 50)
        ],
        isSetupComplete: true) == false)
  }

  @Test("a new user needs 4 distinct days, 10 dictations, and a 5-minute break")
  func newUserNeedsDaysCountAndBreak() throws {
    let (ledger, _) = try makeLedger()
    let day1 = Date(timeIntervalSince1970: 1_790_000_000)

    // 10 dictations all on day 1 are not enough.
    let day1Batch = (0..<10).map { index in
      let time = day1.addingTimeInterval(Double(index) * 10)
      return (id: UUID(), startedAt: time, completedAt: time + 2 as Date?, wordCount: 20)
    }
    #expect(ledger.sync(delivered: day1Batch, isSetupComplete: false) == false)
    #expect(ledger.progress?.dictations == 10)
    #expect(ledger.progress?.days == 1)

    // Days 2 and 3 are still not enough.
    let day2 = day1.addingTimeInterval(Self.day)
    let day3 = day1.addingTimeInterval(Self.day * 2)
    #expect(
      ledger.sync(
        delivered: [(id: UUID(), startedAt: day2, completedAt: day2 + 2, wordCount: 20)],
        isSetupComplete: false) == false)
    #expect(
      ledger.sync(
        delivered: [(id: UUID(), startedAt: day3, completedAt: day3 + 2, wordCount: 20)],
        isSetupComplete: false) == false)
    #expect(ledger.progress?.days == 3)

    // Day 4 after an overnight break crosses the threshold.
    let day4 = day1.addingTimeInterval(Self.day * 3)
    #expect(
      ledger.sync(
        delivered: [(id: UUID(), startedAt: day4, completedAt: day4 + 2, wordCount: 20)],
        isSetupComplete: false) == true)
    #expect(ledger.progress?.days == 4)
  }

  @Test("a new user in a rapid run of dictations waits for a 5-minute break")
  func newUserInRunWaitsForBreak() throws {
    let (ledger, _) = try makeLedger()
    var clock = Date(timeIntervalSince1970: 1_790_000_000)

    // 4 dictations across 4 days.
    for _ in 0..<4 {
      clock = clock.addingTimeInterval(Self.day)
      #expect(
        ledger.sync(
          delivered: [(id: UUID(), startedAt: clock, completedAt: clock + 5, wordCount: 10)],
          isSetupComplete: false) == false)
      clock += 5
    }
    #expect(ledger.progress?.days == 4)
    #expect(ledger.progress?.dictations == 4)

    // 7 more dictations 10s apart (11 total) still have no 5-minute break.
    for _ in 0..<7 {
      clock += 10
      #expect(
        ledger.sync(
          delivered: [(id: UUID(), startedAt: clock, completedAt: clock + 5, wordCount: 10)],
          isSetupComplete: false) == false)
      clock += 5
    }
    #expect(ledger.progress?.dictations == 11)

    // A long 10-minute recording started 10s after the previous dictation is not a break.
    clock += 10
    #expect(
      ledger.sync(
        delivered: [(id: UUID(), startedAt: clock, completedAt: clock + 600, wordCount: 10)],
        isSetupComplete: false) == false)
    clock += 600

    // 299s break is still too short.
    let shortBreakStart = clock + 299
    #expect(
      ledger.sync(
        delivered: [
          (id: UUID(), startedAt: shortBreakStart, completedAt: shortBreakStart + 5, wordCount: 10)
        ],
        isSetupComplete: false) == false)
    clock = shortBreakStart + 5

    // 300s (5-minute) break triggers eligibility.
    let fullBreakStart = clock + 300
    #expect(
      ledger.sync(
        delivered: [
          (id: UUID(), startedAt: fullBreakStart, completedAt: fullBreakStart + 5, wordCount: 10)
        ],
        isSetupComplete: false) == true)
  }

  @Test("sync is idempotent across repeated refreshes and preserves progress across deletions")
  func syncIsIdempotentAndSurvivesHistoryDeletion() throws {
    let (ledger, _) = try makeLedger()
    let base = Date(timeIntervalSince1970: 1_790_000_000)

    let batch1 = (0..<6).map { index in
      let time = base.addingTimeInterval(Double(index) * 30)
      return (id: UUID(), startedAt: time, completedAt: time + 2 as Date?, wordCount: 50)
    }
    #expect(ledger.sync(delivered: batch1, isSetupComplete: true) == false)
    #expect(ledger.progress?.dictations == 6)
    #expect(ledger.progress?.words == 300)

    // Repeated refresh with the same items changes nothing.
    #expect(ledger.sync(delivered: batch1, isSetupComplete: true) == false)
    #expect(ledger.progress?.dictations == 6)
    #expect(ledger.progress?.words == 300)

    // User deletes all history items before adding 4 more.
    #expect(ledger.sync(delivered: [], isSetupComplete: true) == false)
    #expect(ledger.progress?.dictations == 6)
    #expect(ledger.progress?.words == 300)

    let batch2 = (6..<10).map { index in
      let time = base.addingTimeInterval(Double(index) * 30)
      return (id: UUID(), startedAt: time, completedAt: time + 2 as Date?, wordCount: 60)
    }
    #expect(ledger.sync(delivered: batch2, isSetupComplete: true) == true)
    #expect(ledger.progress?.dictations == 10)
    #expect(ledger.progress?.words == 540)
    #expect(ledger.displayWords(currentDeliveredWordCount: 240) == 540)
  }

  @Test("syncing more than 4096 items twice remains strictly idempotent")
  func syncOver4096ItemsIsIdempotent() throws {
    let (ledger, _) = try makeLedger()
    let base = Date(timeIntervalSince1970: 1_790_000_000)
    let items = (0..<4097).map { index in
      let time = base.addingTimeInterval(Double(index) * 5)
      return (id: UUID(), startedAt: time, completedAt: time + 1 as Date?, wordCount: 3)
    }

    // All on Day 1 as a new user -> not eligible yet, so seenIDs remains populated across refreshes.
    #expect(ledger.sync(delivered: items, isSetupComplete: false) == false)
    #expect(ledger.progress?.dictations == 4097)
    #expect(ledger.progress?.words == 4097 * 3)
    #expect(ledger.progress?.seenIDs.count == 4097)

    #expect(ledger.sync(delivered: items, isSetupComplete: false) == false)
    #expect(ledger.progress?.dictations == 4097)
    #expect(ledger.progress?.words == 4097 * 3)
  }

  @Test("out-of-order and retried dictations never count the same calendar day twice")
  func outOfOrderDaysNeverDoubleCount() throws {
    let (ledger, _) = try makeLedger()
    let day1 = Date(timeIntervalSince1970: 1_790_000_000)
    let day2 = day1.addingTimeInterval(Self.day)
    let day3 = day1.addingTimeInterval(Self.day * 2)

    // Day 2 arrives before Day 1.
    #expect(
      ledger.sync(
        delivered: [(id: UUID(), startedAt: day2, completedAt: day2 + 3, wordCount: 20)],
        isSetupComplete: false) == false)
    #expect(ledger.progress?.days == 1)

    // Retried Day 1 recording (created on Day 1, completed on Day 3) adds Day 1 once.
    #expect(
      ledger.sync(
        delivered: [(id: UUID(), startedAt: day1, completedAt: day3, wordCount: 20)],
        isSetupComplete: false) == false)
    #expect(ledger.progress?.days == 2)

    // Another item on Day 1 does not bump days to 3.
    #expect(
      ledger.sync(
        delivered: [(id: UUID(), startedAt: day1 + 60, completedAt: day1 + 65, wordCount: 20)],
        isSetupComplete: false) == false)
    #expect(ledger.progress?.days == 2)
  }

  @Test("crossing time zones does not count the same calendar day twice")
  func crossingTimeZonesUsesOriginalCountingTimeZone() throws {
    let suiteName = "star-party-tz-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defaults.removePersistentDomain(forName: suiteName)

    let newYork = try #require(TimeZone(identifier: "America/New_York"))
    let losAngeles = try #require(TimeZone(identifier: "America/Los_Angeles"))
    let activeTimeZone = Mutex(newYork)

    var nyCalendar = Calendar(identifier: .gregorian)
    nyCalendar.timeZone = newYork
    var laCalendar = Calendar(identifier: .gregorian)
    laCalendar.timeZone = losAngeles

    func date(
      in calendar: Calendar, year: Int, month: Int, day: Int, hour: Int
    ) throws -> Date {
      try #require(
        calendar.date(
          from: DateComponents(year: year, month: month, day: day, hour: hour, minute: 0)))
    }

    let ledger = StarPartyLedger(
      defaults: defaults,
      calendar: Calendar(identifier: .gregorian),
      timeZone: { activeTimeZone.withLock { $0 } })

    // Monday 9am in New York captures America/New_York as the counting time zone.
    let monday9amNY = try date(in: nyCalendar, year: 2027, month: 1, day: 4, hour: 9)
    #expect(
      ledger.sync(
        delivered: [
          (id: UUID(), startedAt: monday9amNY, completedAt: monday9amNY + 3, wordCount: 20)
        ],
        isSetupComplete: false) == false)
    #expect(ledger.progress?.countingTimeZoneIdentifier == "America/New_York")
    #expect(ledger.progress?.countedDays.count == 1)

    // Travel to Los Angeles and dictate Monday 1pm, Tuesday, and Wednesday.
    activeTimeZone.withLock { $0 = losAngeles }
    let monday1pmLA = try date(in: laCalendar, year: 2027, month: 1, day: 4, hour: 13)
    let tuesday10amLA = try date(in: laCalendar, year: 2027, month: 1, day: 5, hour: 10)
    let wednesdayRunLA = try (0..<7).map { index in
      let time = try date(in: laCalendar, year: 2027, month: 1, day: 6, hour: 10)
        .addingTimeInterval(Double(index) * 600)
      return (id: UUID(), startedAt: time, completedAt: time + 3 as Date?, wordCount: 20)
    }

    let postTravel =
      [
        (id: UUID(), startedAt: monday1pmLA, completedAt: monday1pmLA + 3 as Date?, wordCount: 20),
        (
          id: UUID(), startedAt: tuesday10amLA, completedAt: tuesday10amLA + 3 as Date?,
          wordCount: 20
        ),
      ] + wednesdayRunLA

    #expect(ledger.sync(delivered: postTravel, isSetupComplete: false) == false)
    #expect(ledger.progress?.dictations == 10)
    #expect(ledger.progress?.countedDays.count == 3)

    // Reloading in Los Angeles still resolves the persisted New York counting time zone.
    let reloaded = StarPartyLedger(
      defaults: defaults,
      calendar: Calendar(identifier: .gregorian),
      timeZone: { losAngeles })
    let wednesdayAfternoonLA = try date(in: laCalendar, year: 2027, month: 1, day: 6, hour: 15)
    #expect(
      reloaded.sync(
        delivered: [
          (
            id: UUID(),
            startedAt: wednesdayAfternoonLA,
            completedAt: wednesdayAfternoonLA + 3,
            wordCount: 20
          )
        ],
        isSetupComplete: false) == false)
    #expect(reloaded.progress?.countedDays.count == 3)
  }

  @Test("legacy records without completedAt count toward usage without fabricating a break")
  func legacyRecordsWithoutCompletedAtDoNotSynthesizeBreak() throws {
    let (ledger, _) = try makeLedger()
    let day1 = Date(timeIntervalSince1970: 1_790_000_000)
    let legacyItems =
      (0..<4).map { index in
        let time = day1.addingTimeInterval(Double(index) * Self.day)
        return (id: UUID(), startedAt: time, completedAt: nil as Date?, wordCount: 10)
      }
      + (0..<6).map { index in
        let time = day1.addingTimeInterval(Self.day * 3 + Double(index + 1) * 600)
        return (id: UUID(), startedAt: time, completedAt: nil as Date?, wordCount: 10)
      }

    // 10 dictations across 4 days, but nil completedAt means no break can be established.
    #expect(ledger.sync(delivered: legacyItems, isSetupComplete: false) == false)
    #expect(ledger.progress?.dictations == 10)
    #expect(ledger.progress?.days == 4)
    #expect(ledger.progress?.words == 100)

    // First modern dictation records completedAt; still no prior completedAt to form a break.
    let modern1 = day1.addingTimeInterval(Self.day * 4)
    #expect(
      ledger.sync(
        delivered: [(id: UUID(), startedAt: modern1, completedAt: modern1 + 3, wordCount: 10)],
        isSetupComplete: false) == false)

    // Next dictation >= 5 min after modern1's completedAt establishes the qualifying break.
    let modern2 = modern1 + 3 + 300
    #expect(
      ledger.sync(
        delivered: [(id: UUID(), startedAt: modern2, completedAt: modern2 + 3, wordCount: 10)],
        isSetupComplete: false) == true)
  }

  @Test("sync computes new-user break and day counts deterministically regardless of input order")
  func syncNewUserBreakAndSorting() throws {
    let (ledger, _) = try makeLedger()
    let day1 = Date(timeIntervalSince1970: 1_790_000_000)
    let day1Run = (0..<7).map { index in
      let time = day1.addingTimeInterval(Double(index) * 10)
      return (id: UUID(), startedAt: time, completedAt: time + 2 as Date?, wordCount: 25)
    }
    let items: [(id: UUID, startedAt: Date, completedAt: Date?, wordCount: Int)] =
      [
        (
          UUID(), day1.addingTimeInterval(Self.day * 3 + 300),
          day1.addingTimeInterval(Self.day * 3 + 302), 25
        ),
        (
          UUID(), day1.addingTimeInterval(Self.day * 2), day1.addingTimeInterval(Self.day * 2 + 2),
          25
        ),
        (UUID(), day1.addingTimeInterval(Self.day), day1.addingTimeInterval(Self.day + 2), 25),
      ] + day1Run

    #expect(ledger.sync(delivered: items, isSetupComplete: false) == true)
    #expect(ledger.progress?.days == 4)
    #expect(ledger.progress?.dictations == 10)
    #expect(ledger.progress?.words == 250)
  }

  @Test(
    "DictationStore writes completedAt once on ready or delivered and preserves it on updateFinalText"
  )
  func dictationStoreCompletedAtIsWriteOnce() throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("star-party-store-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let currentNow = Mutex(Date(timeIntervalSince1970: 1_790_000_000))
    let store = DictationStore(rootURL: folder, now: { currentNow.withLock { $0 } })
    let owner = DictationOwner(kind: .keyboard)
    let claim = try store.begin(owner: owner, language: "en-US")
    #expect(try store.record(id: claim.recordID)?.completedAt == nil)

    try store.finishCapture(claim: claim)
    let expectedReadyTime = currentNow.withLock {
      $0 = $0.addingTimeInterval(15)
      return $0
    }
    try store.saveText(raw: "hello", final: "Hello.", claim: claim)
    let readyCompletedAt = try #require(try store.record(id: claim.recordID)?.completedAt)
    #expect(readyCompletedAt == expectedReadyTime)

    // Delivering later and rewriting via updateFinalText never overwrites completedAt.
    currentNow.withLock { $0 = $0.addingTimeInterval(120) }
    let deliveryClaim = try store.claim(id: claim.recordID, owner: owner)
    try store.beginDelivery(claim: deliveryClaim)
    try store.finishDelivery(claim: deliveryClaim)
    #expect(try store.record(id: claim.recordID)?.completedAt == readyCompletedAt)

    currentNow.withLock { $0 = $0.addingTimeInterval(300) }
    let rewriteClaim = try store.claim(id: claim.recordID, owner: DictationOwner(kind: .app))
    try store.updateFinalText("Hello again.", claim: rewriteClaim)
    #expect(try store.record(id: claim.recordID)?.completedAt == readyCompletedAt)

    // Direct finishDelivery without prior saveText sets completedAt once.
    currentNow.withLock { $0 = $0.addingTimeInterval(60) }
    let directClaim = try store.begin(owner: DictationOwner(kind: .app), language: "en-US")
    try store.finishCapture(claim: directClaim)
    let expectedDirectTime = currentNow.withLock {
      $0 = $0.addingTimeInterval(10)
      return $0
    }
    try store.finishDelivery(claim: directClaim, raw: "hi", final: "Hi.")
    #expect(try store.record(id: directClaim.recordID)?.completedAt == expectedDirectTime)
  }

  @Test("finishing setup later does not turn a new user into a current user")
  func setupCompletionIsDecidedOnce() throws {
    let (ledger, _) = try makeLedger()
    let base = Date(timeIntervalSince1970: 1_790_000_000)
    #expect(ledger.sync(delivered: [], isSetupComplete: false) == false)
    #expect(ledger.progress?.isCurrentUser == false)

    let items = (0..<10).map { index in
      let time = base.addingTimeInterval(Double(index) * 60)
      return (id: UUID(), startedAt: time, completedAt: time + 2 as Date?, wordCount: 30)
    }
    #expect(ledger.sync(delivered: items, isSetupComplete: true) == false)
    #expect(ledger.progress?.isCurrentUser == false)
  }

  @Test("unknown stored outcome counts as shown and blocks future showings")
  func unknownOutcomeCountsAsShown() throws {
    let (ledger, defaults) = try makeLedger()
    defaults.set("future_outcome", forKey: StarPartyLedger.outcomeKey)
    #expect(ledger.hasShown == true)
    #expect(ledger.storedOutcome == .shown)
    let time = Date(timeIntervalSince1970: 1_790_000_000)
    #expect(
      ledger.sync(
        delivered: [(UUID(), time, time + 2, 500)],
        isSetupComplete: true) == false)
  }

  @Test("pagesLine rounds pages and handles singular and below-half-page counts")
  func pagesLineGrammar() {
    #expect(StarPartyLedger.pagesLine(words: 0) == nil)
    #expect(StarPartyLedger.pagesLine(words: 124) == nil)
    #expect(StarPartyLedger.pagesLine(words: 125) == "That's about a page you didn't type.")
    #expect(StarPartyLedger.pagesLine(words: 250) == "That's about a page you didn't type.")
    #expect(StarPartyLedger.pagesLine(words: 374) == "That's about a page you didn't type.")
    #expect(StarPartyLedger.pagesLine(words: 375) == "That's about 2 pages you didn't type.")
    #expect(StarPartyLedger.pagesLine(words: 500) == "That's about 2 pages you didn't type.")
    #expect(StarPartyLedger.pagesLine(words: 1240) == "That's about 5 pages you didn't type.")
  }

  @Test("wordCount counts words in spaced and non-spaced languages")
  func wordCountAcrossLanguages() {
    #expect(StarPartyLedger.wordCount(in: "") == 0)
    #expect(StarPartyLedger.wordCount(in: "   ") == 0)
    #expect(StarPartyLedger.wordCount(in: "Four words are here.") == 4)
    #expect(StarPartyLedger.wordCount(in: "今日は天気がいいですね") > 1)
  }
}
