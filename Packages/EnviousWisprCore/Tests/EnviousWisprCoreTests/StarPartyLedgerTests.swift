import Foundation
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
    return (StarPartyLedger(defaults: defaults, calendar: calendar), defaults)
  }

  @Test("a current user reaches the milestone after 10 dictations, and never again once answered")
  func currentUserThresholdAndOutcomePersistence() throws {
    let (ledger, defaults) = try makeLedger()
    ledger.beginIfNeeded(isSetupComplete: true)
    let start = Date(timeIntervalSince1970: 1_790_000_000)

    for index in 0..<9 {
      let time = start.addingTimeInterval(Double(index) * 10)
      let eligible = ledger.noteDictation(words: 15, startedAt: time, completedAt: time + 2)
      #expect(eligible == false)
    }

    let tenth = start.addingTimeInterval(90)
    #expect(ledger.noteDictation(words: 15, startedAt: tenth, completedAt: tenth + 2) == true)
    #expect(ledger.progress?.dictations == 10)
    #expect(ledger.progress?.words == 150)

    ledger.record(.noThanks)
    #expect(ledger.hasShown == true)
    #expect(ledger.storedOutcome == .noThanks)

    let reloaded = StarPartyLedger(defaults: defaults)
    #expect(reloaded.hasShown == true)
    #expect(
      reloaded.noteDictation(words: 50, startedAt: tenth + 500, completedAt: tenth + 505) == false)
    #expect(
      reloaded.sync(
        delivered: [(id: UUID(), createdAt: tenth + 600, wordCount: 50)], isSetupComplete: true)
        == false)
  }

  @Test("a new user needs 4 distinct days, 10 dictations, and a 5-minute break")
  func newUserNeedsDaysCountAndBreak() throws {
    let (ledger, _) = try makeLedger()
    ledger.beginIfNeeded(isSetupComplete: false)
    let day1 = Date(timeIntervalSince1970: 1_790_000_000)

    // 10 dictations all on day 1 are not enough.
    for index in 0..<10 {
      let time = day1.addingTimeInterval(Double(index) * 10)
      #expect(ledger.noteDictation(words: 20, startedAt: time, completedAt: time + 2) == false)
    }
    #expect(ledger.progress?.dictations == 10)
    #expect(ledger.progress?.days == 1)

    // Days 2 and 3 are still not enough.
    let day2 = day1.addingTimeInterval(Self.day)
    #expect(ledger.noteDictation(words: 20, startedAt: day2, completedAt: day2 + 2) == false)
    let day3 = day1.addingTimeInterval(Self.day * 2)
    #expect(ledger.noteDictation(words: 20, startedAt: day3, completedAt: day3 + 2) == false)
    #expect(ledger.progress?.days == 3)

    // Day 4 after an overnight break crosses the threshold.
    let day4 = day1.addingTimeInterval(Self.day * 3)
    #expect(ledger.noteDictation(words: 20, startedAt: day4, completedAt: day4 + 2) == true)
    #expect(ledger.progress?.days == 4)
  }

  @Test("a new user in a rapid run of dictations waits for a 5-minute break")
  func newUserInRunWaitsForBreak() throws {
    let (ledger, _) = try makeLedger()
    ledger.beginIfNeeded(isSetupComplete: false)
    var clock = Date(timeIntervalSince1970: 1_790_000_000)

    // 4 dictations across 4 days.
    for _ in 0..<4 {
      clock = clock.addingTimeInterval(Self.day)
      #expect(ledger.noteDictation(words: 10, startedAt: clock, completedAt: clock + 5) == false)
      clock += 5
    }
    #expect(ledger.progress?.days == 4)
    #expect(ledger.progress?.dictations == 4)

    // 7 more dictations 10s apart (11 total) still have no 5-minute break.
    for _ in 0..<7 {
      clock += 10
      #expect(ledger.noteDictation(words: 10, startedAt: clock, completedAt: clock + 5) == false)
      clock += 5
    }
    #expect(ledger.progress?.dictations == 11)

    // A long 10-minute recording started 10s after the previous dictation is not a break.
    clock += 10
    #expect(ledger.noteDictation(words: 10, startedAt: clock, completedAt: clock + 600) == false)
    clock += 600

    // 299s break is still too short.
    let shortBreakStart = clock + 299
    #expect(
      ledger.noteDictation(
        words: 10, startedAt: shortBreakStart, completedAt: shortBreakStart + 5) == false)
    clock = shortBreakStart + 5

    // 300s (5-minute) break triggers eligibility.
    let fullBreakStart = clock + 300
    #expect(
      ledger.noteDictation(
        words: 10, startedAt: fullBreakStart, completedAt: fullBreakStart + 5) == true)
  }

  @Test("sync is idempotent across repeated refreshes and preserves progress across deletions")
  func syncIsIdempotentAndSurvivesHistoryDeletion() throws {
    let (ledger, _) = try makeLedger()
    let base = Date(timeIntervalSince1970: 1_790_000_000)

    let batch1 = (0..<6).map { index in
      (id: UUID(), createdAt: base.addingTimeInterval(Double(index) * 30), wordCount: 50)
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
      (id: UUID(), createdAt: base.addingTimeInterval(Double(index) * 30), wordCount: 60)
    }
    #expect(ledger.sync(delivered: batch2, isSetupComplete: true) == true)
    #expect(ledger.progress?.dictations == 10)
    #expect(ledger.progress?.words == 540)
    #expect(ledger.displayWords(currentDeliveredWordCount: 240) == 540)
  }

  @Test("sync computes new-user break and day counts deterministically regardless of input order")
  func syncNewUserBreakAndSorting() throws {
    let (ledger, _) = try makeLedger()
    let day1 = Date(timeIntervalSince1970: 1_790_000_000)
    let trailing = (0..<7).map { index in
      (UUID(), day1.addingTimeInterval(Double(index) * 10), 25)
    }
    let items: [(id: UUID, createdAt: Date, wordCount: Int)] =
      [
        (UUID(), day1.addingTimeInterval(Self.day * 3 + 300), 25),
        (UUID(), day1.addingTimeInterval(Self.day * 2), 25),
        (UUID(), day1.addingTimeInterval(Self.day), 25),
      ] + trailing

    // Passing items unsorted still sorts by createdAt and triggers on the day 4 item after a break.
    #expect(ledger.sync(delivered: items, isSetupComplete: false) == true)
    #expect(ledger.progress?.days == 4)
    #expect(ledger.progress?.dictations == 10)
    #expect(ledger.progress?.words == 250)
  }

  @Test("finishing setup later does not turn a new user into a current user")
  func setupCompletionIsDecidedOnce() throws {
    let (ledger, _) = try makeLedger()
    let base = Date(timeIntervalSince1970: 1_790_000_000)
    #expect(ledger.sync(delivered: [], isSetupComplete: false) == false)
    #expect(ledger.progress?.isCurrentUser == false)

    let items = (0..<10).map { index in
      (id: UUID(), createdAt: base.addingTimeInterval(Double(index) * 60), wordCount: 30)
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
    #expect(
      ledger.sync(
        delivered: [(UUID(), Date(timeIntervalSince1970: 1_790_000_000), 500)],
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
