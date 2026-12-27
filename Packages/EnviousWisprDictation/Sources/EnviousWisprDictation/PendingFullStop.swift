import CryptoKit
import EnviousWisprCore
import Foundation

/// The period Casual mode left off the previous keyboard dictation in the same text field, held in
/// memory only without storing the words themselves.
public struct PendingFullStop: Equatable, Sendable {
  public let mark: Character
  private let field: UUID
  private let tailLength: Int
  private let tailDigest: Data

  /// Caps the digest suffix inside UIKit's `documentContextBeforeInput` window.
  private static let maxTailLength = 64

  private static let continuationBlockedLeadingMarks: Set<Character> = [
    ".", ",", "!", "?", ";", ":", "%", ")", "]", "}", "\u{2026}", "\u{3002}", "\u{3001}",
    "\u{FF0C}", "\u{FF01}", "\u{FF1F}", "\u{0964}",
  ]

  public init?(
    mark: Character, field: UUID?, before: String, words: String, after: String, separator: Bool
  ) {
    guard let field, !separator,
      after.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return nil }
    let combined = before + words
    guard let last = combined.last, !last.isWhitespace else { return nil }
    let units = Self.normalizedTailUnits(of: combined)
    guard !units.isEmpty else { return nil }
    self.mark = mark
    self.field = field
    self.tailLength = units.count
    self.tailDigest = Self.digest(units)
  }

  public func fits(_ reading: TakeBack.Reading) -> Bool {
    guard reading.field == field, !reading.hasSelection,
      reading.after.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return false }
    let units = Self.normalizedTailUnits(of: reading.before, maxCount: tailLength)
    return units.count == tailLength && Self.digest(units) == tailDigest
  }

  public func joinMark(
    for nextWords: String,
    in reading: TakeBack.Reading,
    snippets: SnippetPresence,
    casualModeOn: Bool
  ) -> Character? {
    guard casualModeOn, !snippets.atStart, fits(reading),
      let first = nextWords.first,
      !first.isWhitespace,
      !Self.continuationBlockedLeadingMarks.contains(first)
    else { return nil }
    return mark
  }

  private static func normalizedTailUnits(
    of text: String, maxCount: Int = maxTailLength
  ) -> [UInt16] {
    let units = Array(text.utf16.suffix(maxCount))
    return units.map { $0 == 0x00A0 ? 0x0020 : $0 }
  }

  private static func digest(_ units: [UInt16]) -> Data {
    let hash = SHA256.hash(data: units.withUnsafeBytes { Data($0) })
    return Data(hash)
  }
}
