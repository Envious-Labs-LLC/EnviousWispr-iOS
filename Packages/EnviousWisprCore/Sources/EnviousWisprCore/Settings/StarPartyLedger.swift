import Foundation

/// Tracks dictation usage for the GitHub star card milestone and whether the card has already
/// been answered. The outcome has its own UserDefaults key so writing progress never erases it.
@MainActor
public struct StarPartyLedger {
  /// Any value under this key means the card had its one showing.
  nonisolated public static let outcomeKey = "starPartyOutcome"
  nonisolated public static let progressKey = "starPartyProgress"

  nonisolated public static let dictationsNeeded = 10
  nonisolated public static let daysNeeded = 4
  /// A person who returns after this long is not in the middle of a rapid run of dictations.
  nonisolated public static let breakSeconds: TimeInterval = 5 * 60
  nonisolated public static let wordsPerPage = 250
  nonisolated public static let gitHubURL = URL(
    string: "https://github.com/Envious-Labs-LLC/EnviousWispr-iOS")!

  public enum Outcome: String, CaseIterable, Sendable {
    case shown
    case star
    case noThanks = "no_thanks"
  }

  public struct Progress: Codable, Equatable, Sendable {
    /// Setup was already complete when a version with the card first started on this iPhone.
    /// Decided once: finishing setup later does not turn a new user into a current one.
    public let isCurrentUser: Bool
    public var dictations: Int
    /// Words in those dictations: kept even if History is deleted.
    public var words: Int
    public var countedDays: Set<Date>
    public var countingTimeZoneIdentifier: String?
    public var countingTimeZoneSecondsFromGMT: Int?
    public var lastCompletedAt: Date?
    public var seenIDs: Set<UUID>
    public var isEligible: Bool

    public var days: Int { countedDays.count }

    public init(
      isCurrentUser: Bool,
      dictations: Int = 0,
      words: Int = 0,
      countedDays: Set<Date> = [],
      countingTimeZoneIdentifier: String? = nil,
      countingTimeZoneSecondsFromGMT: Int? = nil,
      lastCompletedAt: Date? = nil,
      seenIDs: Set<UUID> = [],
      isEligible: Bool = false
    ) {
      self.isCurrentUser = isCurrentUser
      self.dictations = dictations
      self.words = words
      self.countedDays = countedDays
      self.countingTimeZoneIdentifier = countingTimeZoneIdentifier
      self.countingTimeZoneSecondsFromGMT = countingTimeZoneSecondsFromGMT
      self.lastCompletedAt = lastCompletedAt
      self.seenIDs = seenIDs
      self.isEligible = isEligible
    }

    private enum CodingKeys: String, CodingKey {
      case isCurrentUser
      case dictations
      case words
      case countedDays
      case countingTimeZoneIdentifier
      case countingTimeZoneSecondsFromGMT
      case lastCompletedAt
      case seenIDs
      case isEligible
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      isCurrentUser = try container.decode(Bool.self, forKey: .isCurrentUser)
      dictations = try container.decodeIfPresent(Int.self, forKey: .dictations) ?? 0
      words = try container.decodeIfPresent(Int.self, forKey: .words) ?? 0
      countedDays = try container.decodeIfPresent(Set<Date>.self, forKey: .countedDays) ?? []
      countingTimeZoneIdentifier = try container.decodeIfPresent(
        String.self, forKey: .countingTimeZoneIdentifier)
      countingTimeZoneSecondsFromGMT = try container.decodeIfPresent(
        Int.self, forKey: .countingTimeZoneSecondsFromGMT)
      lastCompletedAt = try container.decodeIfPresent(Date.self, forKey: .lastCompletedAt)
      seenIDs = try container.decodeIfPresent(Set<UUID>.self, forKey: .seenIDs) ?? []
      isEligible = try container.decodeIfPresent(Bool.self, forKey: .isEligible) ?? false
    }
  }

  private let defaults: UserDefaults
  private let calendar: Calendar
  private let currentTimeZone: @Sendable () -> TimeZone

  public init(
    defaults: UserDefaults = .standard,
    calendar: Calendar = .current,
    timeZone: @escaping @Sendable () -> TimeZone = { .current }
  ) {
    self.defaults = defaults
    self.calendar = calendar
    self.currentTimeZone = timeZone
  }

  /// True once the card used its showing. A value this version does not know counts too.
  public var hasShown: Bool { defaults.object(forKey: Self.outcomeKey) != nil }

  public var storedOutcome: Outcome? {
    guard hasShown else { return nil }
    let raw = defaults.string(forKey: Self.outcomeKey)
    return raw.flatMap(Outcome.init(rawValue:)) ?? .shown
  }

  public var progress: Progress? {
    defaults.data(forKey: Self.progressKey)
      .flatMap { try? JSONDecoder().decode(Progress.self, from: $0) }
  }

  /// First start with this feature: remember which kind of user this is.
  public func beginIfNeeded(isSetupComplete: Bool) {
    guard !hasShown, progress == nil else { return }
    save(Progress(isCurrentUser: isSetupComplete))
  }

  /// Syncs delivered history items idempotently after History has finished loading.
  @discardableResult
  public func sync(
    delivered: [(id: UUID, startedAt: Date, completedAt: Date?, wordCount: Int)],
    isSetupComplete: Bool
  ) -> Bool {
    guard !hasShown else { return false }
    beginIfNeeded(isSetupComplete: isSetupComplete)
    guard var progress else { return false }

    var changed = false
    let countingTimeZone: TimeZone
    if let identifier = progress.countingTimeZoneIdentifier,
      let resolved = TimeZone(identifier: identifier)
    {
      countingTimeZone = resolved
    } else if let seconds = progress.countingTimeZoneSecondsFromGMT,
      let resolved = TimeZone(secondsFromGMT: seconds)
    {
      countingTimeZone = resolved
    } else {
      let resolved = currentTimeZone()
      progress.countingTimeZoneIdentifier = resolved.identifier
      progress.countingTimeZoneSecondsFromGMT = resolved.secondsFromGMT()
      countingTimeZone = resolved
      changed = true
    }

    var countingCalendar = calendar
    countingCalendar.timeZone = countingTimeZone

    let sorted = delivered.sorted {
      if $0.startedAt != $1.startedAt { return $0.startedAt < $1.startedAt }
      let lhsCompleted = $0.completedAt ?? $0.startedAt
      let rhsCompleted = $1.completedAt ?? $1.startedAt
      if lhsCompleted != rhsCompleted { return lhsCompleted < rhsCompleted }
      return $0.id.uuidString < $1.id.uuidString
    }

    for item in sorted {
      guard progress.seenIDs.insert(item.id).inserted else { continue }
      changed = true
      progress.dictations += 1
      progress.words += max(0, item.wordCount)
      progress.countedDays.insert(countingCalendar.startOfDay(for: item.startedAt))

      let hadBreak: Bool
      if let previousCompletedAt = progress.lastCompletedAt {
        hadBreak = item.startedAt.timeIntervalSince(previousCompletedAt) >= Self.breakSeconds
      } else {
        hadBreak = false
      }

      if let completedAt = item.completedAt {
        if let previous = progress.lastCompletedAt {
          if completedAt > previous { progress.lastCompletedAt = completedAt }
        } else {
          progress.lastCompletedAt = completedAt
        }
      }

      if Self.meetsThreshold(progress: progress, hadBreak: hadBreak) {
        progress.isEligible = true
      }
    }

    if changed { save(progress) }
    return progress.isEligible
  }

  public func displayWords(currentDeliveredWordCount: Int) -> Int {
    max(currentDeliveredWordCount, progress?.words ?? 0)
  }

  public func record(_ outcome: Outcome) {
    defaults.set(outcome.rawValue, forKey: Self.outcomeKey)
    if var current = progress, !current.seenIDs.isEmpty {
      current.seenIDs.removeAll()
      save(current)
    }
  }

  /// Nil below half a page, where "about a page" is not true.
  nonisolated public static func pagesLine(words: Int) -> String? {
    guard words > 0 else { return nil }
    let pages = Int((Double(words) / Double(wordsPerPage)).rounded())
    guard pages > 0 else { return nil }
    if pages == 1 {
      return String(
        localized: "That's about a page you didn't type.",
        bundle: .module,
        comment: "Star card: the person's dictated words fill about one page of text.")
    }
    return String(
      localized: "That's about \(pages) pages you didn't type.",
      bundle: .module,
      comment:
        "Star card: how many pages of text the person's dictated words fill, always two or more.")
  }

  /// Counts words using the system word boundary rules so languages without spaces count properly.
  nonisolated public static func wordCount(in text: String) -> Int {
    var words = 0
    text.enumerateSubstrings(
      in: text.startIndex..<text.endIndex, options: [.byWords, .substringNotRequired]
    ) { _, _, _, _ in words += 1 }
    return words
  }

  private static func meetsThreshold(progress: Progress, hadBreak: Bool) -> Bool {
    guard progress.dictations >= dictationsNeeded else { return false }
    if progress.isCurrentUser { return true }
    return progress.days >= daysNeeded && hadBreak
  }

  private func save(_ progress: Progress) {
    guard let data = try? JSONEncoder().encode(progress) else { return }
    defaults.set(data, forKey: Self.progressKey)
  }
}
