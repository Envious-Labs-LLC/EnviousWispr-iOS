import Foundation

/// Which edges of an expansion still belong to a saved snippet so cursor-joint rules leave them untouched.
public struct SnippetPresence: Codable, Sendable, Equatable, Hashable {
  public let any: Bool
  public let atStart: Bool
  public let atEnd: Bool

  public static let none = SnippetPresence(any: false, atStart: false, atEnd: false)

  public init(any: Bool, atStart: Bool = false, atEnd: Bool = false) {
    self.any = any
    self.atStart = any && atStart
    self.atEnd = any && atEnd
  }
}

public struct SnippetFinalizationResult: Sendable, Equatable {
  public let text: String
  public let polishedText: String?
  public let rejectedPolish: Bool
  public let snippets: SnippetPresence

  public var finalText: String { polishedText ?? text }

  public init(
    text: String,
    polishedText: String?,
    rejectedPolish: Bool,
    snippets: SnippetPresence = .none
  ) {
    self.text = text
    self.polishedText = polishedText
    self.rejectedPolish = rejectedPolish
    self.snippets = snippets
  }
}

/// Validates and restores snippet sentinels after cleanup and optional AI polish.
public enum SnippetFinalizer {
  public static func resolve(
    deterministicText: String,
    polishedText: String?,
    records: [SnippetExpansionRecord],
    preservedFollowingMarksBySentinel: [String: Set<Character>] = [:],
    restoringEmoji: ((_ strippedMaskedPolish: String) -> String)? = nil
  ) -> SnippetFinalizationResult {
    guard !records.isEmpty else {
      return SnippetFinalizationResult(
        text: deterministicText,
        polishedText: polishedText,
        rejectedPolish: false,
        snippets: .none
      )
    }

    let deterministic = substituting(
      records,
      preservingBySentinel: preservedFollowingMarksBySentinel,
      into: deterministicText
    )
    guard let polished = polishedText else {
      return SnippetFinalizationResult(
        text: deterministic.text,
        polishedText: nil,
        rejectedPolish: false,
        snippets: deterministic.snippets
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
        snippets: deterministic.snippets
      )
    }

    let stripped = strippingSuppressedEndings(
      records,
      preservingBySentinel: preservedFollowingMarksBySentinel,
      in: polished
    )
    let restored = restoringEmoji?(stripped) ?? stripped
    let substituted = substituting(
      records,
      preservingBySentinel: preservedFollowingMarksBySentinel,
      into: restored
    )
    return SnippetFinalizationResult(
      text: deterministic.text,
      polishedText: substituted.text,
      rejectedPolish: false,
      snippets: substituted.snippets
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

  private static func strippingSuppressedEndings(
    _ records: [SnippetExpansionRecord],
    preservingBySentinel: [String: Set<Character>],
    in text: String
  ) -> String {
    var out = text
    for record in records
    where record.suppressFollowingSentenceEnding && !record.sentinel.isEmpty
      && out.contains(record.sentinel)
    {
      out = removingSentenceEndingsAfter(
        record.sentinel,
        preserving: preservingBySentinel[record.sentinel] ?? [],
        in: out
      )
    }
    return out
  }

  private static func substituting(
    _ records: [SnippetExpansionRecord],
    preservingBySentinel: [String: Set<Character>],
    into text: String
  ) -> (text: String, snippets: SnippetPresence) {
    var out = text
    let present = records.filter { !$0.sentinel.isEmpty && out.contains($0.sentinel) }
    guard !present.isEmpty else { return (out, .none) }

    // Strip any suppressed sentence stop right after each sentinel before checking whether the
    // final text starts or ends directly on a snippet edge.
    out = strippingSuppressedEndings(present, preservingBySentinel: preservingBySentinel, in: out)
    let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
    let atStart = present.contains { trimmed.hasPrefix($0.sentinel) }
    let atEnd = present.contains { trimmed.hasSuffix($0.sentinel) }

    for record in present {
      out = out.replacingOccurrences(of: record.sentinel, with: record.expansion)
    }
    return (out, SnippetPresence(any: true, atStart: atStart, atEnd: atEnd))
  }

  private static func removingSentenceEndingsAfter(
    _ sentinel: String,
    preserving preserved: Set<Character>,
    in text: String
  ) -> String {
    var out = ""
    var rest = Substring(text)
    while let found = rest.range(of: sentinel) {
      out += rest[rest.startIndex..<found.upperBound]
      let after = rest[found.upperBound...]
      let run = SnippetText.punctuationRunPrefix(of: after)
      out += String(
        run.filter { !SnippetText.sentenceEnding.contains($0) || preserved.contains($0) }
      )
      rest = after[run.endIndex...]
    }
    return out + rest
  }
}
