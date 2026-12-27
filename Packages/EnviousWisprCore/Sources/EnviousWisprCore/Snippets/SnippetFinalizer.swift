import Foundation

public struct SnippetFinalizationResult: Sendable, Equatable {
  public let text: String
  public let polishedText: String?
  public let rejectedPolish: Bool
  public let appliedSnippets: Bool

  public var finalText: String { polishedText ?? text }

  public init(
    text: String,
    polishedText: String?,
    rejectedPolish: Bool,
    appliedSnippets: Bool = false
  ) {
    self.text = text
    self.polishedText = polishedText
    self.rejectedPolish = rejectedPolish
    self.appliedSnippets = appliedSnippets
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
        rejectedPolish: false,
        appliedSnippets: false
      )
    }

    let deterministic = substituting(records, into: deterministicText)
    guard let polished = polishedText else {
      return SnippetFinalizationResult(
        text: deterministic.text,
        polishedText: nil,
        rejectedPolish: false,
        appliedSnippets: deterministic.appliedAny
      )
    }

    let keptAllInOrder = preservesSentinelsInOrder(
      polished, records: records, allowMissing: false
    )
    let allowedTakeBackOmission =
      !keptAllInOrder
      && preservesSentinelsInOrder(polished, records: records, allowMissing: true)
      && SpokenTakeBack.explains(polished, of: deterministicText)

    guard keptAllInOrder || allowedTakeBackOmission else {
      return SnippetFinalizationResult(
        text: deterministic.text,
        polishedText: nil,
        rejectedPolish: true,
        appliedSnippets: deterministic.appliedAny
      )
    }

    let substituted = substituting(records, into: polished)
    return SnippetFinalizationResult(
      text: deterministic.text,
      polishedText: substituted.text,
      rejectedPolish: false,
      appliedSnippets: substituted.appliedAny
    )
  }

  /// Accepts polished output when every present sentinel appears strictly once AND in the exact
  /// pre-polish sequence order (`records[0].sentinel` ... `records[n-1].sentinel`). Missing
  /// sentinels are permitted only when `allowMissing` is true alongside `SpokenTakeBack.explains`.
  private static func preservesSentinelsInOrder(
    _ polished: String,
    records: [SnippetExpansionRecord],
    allowMissing: Bool
  ) -> Bool {
    var previousEnd = polished.startIndex
    for record in records {
      let needle = record.sentinel
      guard !needle.isEmpty else { return false }
      guard let first = polished.range(of: needle) else {
        if allowMissing { continue }
        return false
      }
      guard first.lowerBound >= previousEnd,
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
  ) -> (text: String, appliedAny: Bool) {
    var out = text
    var appliedAny = false
    for record in records where out.contains(record.sentinel) {
      appliedAny = true
      if record.suppressFollowingSentenceEnding {
        out = removingSentenceEndingsAfter(record.sentinel, in: out)
      }
      out = out.replacingOccurrences(of: record.sentinel, with: record.expansion)
    }
    return (out, appliedAny)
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
