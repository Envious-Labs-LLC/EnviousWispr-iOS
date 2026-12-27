import Foundation

public struct SnippetFinalizationResult: Sendable, Equatable {
  public let text: String
  public let polishedText: String?
  public let rejectedPolish: Bool

  public var finalText: String { polishedText ?? text }

  public init(text: String, polishedText: String?, rejectedPolish: Bool) {
    self.text = text
    self.polishedText = polishedText
    self.rejectedPolish = rejectedPolish
  }
}

/// Validates and restores snippet sentinels after cleanup and optional AI polish.
public enum SnippetFinalizer {
  public static func resolve(
    deterministicText: String,
    polishedText: String?,
    records: [SnippetExpansionRecord]
  ) -> SnippetFinalizationResult {
    guard !records.isEmpty else {
      return SnippetFinalizationResult(
        text: deterministicText,
        polishedText: polishedText,
        rejectedPolish: false
      )
    }

    let deterministic = substituting(records, into: deterministicText)
    guard let polished = polishedText else {
      return SnippetFinalizationResult(
        text: deterministic,
        polishedText: nil,
        rejectedPolish: false
      )
    }

    guard preservesSentinelsInOrder(polished, records: records) else {
      return SnippetFinalizationResult(
        text: deterministic,
        polishedText: nil,
        rejectedPolish: true
      )
    }

    return SnippetFinalizationResult(
      text: deterministic,
      polishedText: substituting(records, into: polished),
      rejectedPolish: false
    )
  }

  /// Accepts polished output only when every issued sentinel appears strictly once AND in the exact
  /// pre-polish order (`records[0].sentinel` ... `records[n-1].sentinel`).
  private static func preservesSentinelsInOrder(
    _ polished: String,
    records: [SnippetExpansionRecord]
  ) -> Bool {
    var previousEnd = polished.startIndex
    for record in records {
      let needle = record.sentinel
      guard !needle.isEmpty,
        let first = polished.range(of: needle),
        first.lowerBound >= previousEnd,
        polished.range(of: needle, range: first.upperBound..<polished.endIndex) == nil
      else {
        return false
      }
      previousEnd = first.upperBound
    }
    return true
  }

  private static func substituting(
    _ records: [SnippetExpansionRecord],
    into text: String
  ) -> String {
    var out = text
    for record in records {
      if record.suppressFollowingSentenceEnding {
        out = removingSentenceEndingsAfter(record.sentinel, in: out)
      }
      out = out.replacingOccurrences(of: record.sentinel, with: record.expansion)
    }
    return out
  }

  private static func removingSentenceEndingsAfter(
    _ sentinel: String,
    in text: String
  ) -> String {
    var out = ""
    var rest = Substring(text)
    while let found = rest.range(of: sentinel) {
      out += rest[rest.startIndex..<found.upperBound]
      let after = rest[found.upperBound...]
      let run = SnippetText.punctuationRunPrefix(of: after)
      out += SnippetText.droppingSentenceEndings(from: run)
      rest = after[run.endIndex...]
    }
    return out + rest
  }
}
