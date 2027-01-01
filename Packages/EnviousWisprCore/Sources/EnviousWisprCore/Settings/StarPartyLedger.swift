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

  private static let maxSeenIDs = 4096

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
    public var days: Int
    public var lastCompletedAt: Date?
    public var seenIDs: [UUID]
    public var isEligible: Bool

    public init(
      isCurrentUser: Bool,
      dictations: Int = 0,
      words: Int = 0,
      days: Int = 0,
      lastCompletedAt: Date? = nil,
      seenIDs: [UUID] = [],
      isEligible: Bool = false
    ) {
      self.isCurrentUser = isCurrentUser
      self.dictations = dictations
      self.words = words
      self.days = days
      self.lastCompletedAt = lastCompletedAt
      self.seenIDs = seenIDs
      self.isEligible = isEligible
    }

    private enum CodingKeys: String, CodingKey {
      case isCurrentUser
      case dictations
      case words
      case days
      case lastCompletedAt
      case seenIDs
      case isEligible
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      isCurrentUser = try container.decode(Bool.self, forKey: .isCurrentUser)
      dictations = try container.decodeIfPresent(Int.self, forKey: .dictations) ?? 0
      words = try container.decodeIfPresent(Int.self, forKey: .words) ?? 0
      days = try container.decodeIfPresent(Int.self, forKey: .days) ?? 0
      lastCompletedAt = try container.decodeIfPresent(Date.self, forKey: .lastCompletedAt)
      seenIDs = try container.decodeIfPresent([UUID].self, forKey: .seenIDs) ?? []
      isEligible = try container.decodeIfPresent(Bool.self, forKey: .isEligible) ?? false
    }
  }

  private let defaults: UserDefaults
  private let calendar: Calendar

  public init(defaults: UserDefaults = .standard, calendar: Calendar = .current) {
    self.defaults = defaults
    self.calendar = calendar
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

  /// Counts one completed dictation. True when the card may show after this one.
  @discardableResult
  public func noteDictation(words: Int, startedAt: Date, completedAt: Date) -> Bool {
    guard !hasShown, var progress else { return false }
    let last = progress.lastCompletedAt
    progress.dictations += 1
    progress.words += max(0, words)
    if last.map({ calendar.isDate($0, inSameDayAs: completedAt) }) != true { progress.days += 1 }
    if let last {
      if completedAt > last { progress.lastCompletedAt = completedAt }
    } else {
      progress.lastCompletedAt = completedAt
    }

    let hadBreak = last.map { startedAt.timeIntervalSince($0) >= Self.breakSeconds } ?? true
    if Self.meetsThreshold(progress: progress, hadBreak: hadBreak) {
      progress.isEligible = true
    }
    save(progress)
    return progress.isEligible
  }

  /// Syncs delivered history items idempotently after History has finished loading.
  @discardableResult
  public func sync(
    delivered: [(id: UUID, createdAt: Date, wordCount: Int)],
    isSetupComplete: Bool
  ) -> Bool {
    guard !hasShown else { return false }
    beginIfNeeded(isSetupComplete: isSetupComplete)
    guard var progress else { return false }

    var seenSet = Set(progress.seenIDs)
    let sorted = delivered.sorted {
      if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
      return $0.id.uuidString < $1.id.uuidString
    }

    var changed = false
    for item in sorted {
      guard seenSet.insert(item.id).inserted else { continue }
      changed = true
      let last = progress.lastCompletedAt
      progress.dictations += 1
      progress.words += max(0, item.wordCount)
      if last.map({ calendar.isDate($0, inSameDayAs: item.createdAt) }) != true {
        progress.days += 1
      }
      let hadBreak = last.map { item.createdAt.timeIntervalSince($0) >= Self.breakSeconds } ?? true
      if let last {
        if item.createdAt > last { progress.lastCompletedAt = item.createdAt }
      } else {
        progress.lastCompletedAt = item.createdAt
      }
      progress.seenIDs.append(item.id)
      if Self.meetsThreshold(progress: progress, hadBreak: hadBreak) {
        progress.isEligible = true
      }
    }

    if progress.seenIDs.count > Self.maxSeenIDs {
      progress.seenIDs.removeFirst(progress.seenIDs.count - Self.maxSeenIDs)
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
      current.seenIDs = []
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
        comment: "Star card: the person's dictated words fill about one page of text.")
    }
    return String(
      localized: "That's about \(pages) pages you didn't type.",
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
