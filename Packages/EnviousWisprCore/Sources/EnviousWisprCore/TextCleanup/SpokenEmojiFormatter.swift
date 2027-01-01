import Foundation

/// Deterministic spoken-emoji conversion (`"thumbs up emoji"` -> `"👍"`).
///
/// Loaded lazily on first `"emoji"` / `"emoticon"` trigger match inside an autoreleasepool and
/// released by `TextCleanup.rest()` so idle keyboard memory stays untouched.
package struct SpokenEmojiFormatter: Sendable {
  package struct Entry: Decodable, Equatable, Sendable {
    package let phrase: String
    package let emoji: String
    package let synonyms: [String]

    package init(phrase: String, emoji: String, synonyms: [String] = []) {
      self.phrase = phrase
      self.emoji = emoji
      self.synonyms = synonyms
    }
  }

  private struct DictionaryData: Sendable {
    let table: [String: String]
    let longest: Int
  }

  private final class Cache: @unchecked Sendable {
    static let shared = Cache()
    private let lock = NSLock()
    private var cached: DictionaryData?

    var isLoaded: Bool { lock.withLock { cached != nil } }

    func dictionary() -> DictionaryData? {
      lock.lock()
      defer { lock.unlock() }
      if let cached { return cached }
      let built: DictionaryData? = autoreleasepool {
        guard
          let url = Bundle.module.url(forResource: "emoji-dictionary", withExtension: "json"),
          let data = try? Data(contentsOf: url),
          let entries = try? JSONDecoder().decode([Entry].self, from: data),
          !entries.isEmpty
        else { return nil }
        return SpokenEmojiFormatter.buildDictionary(from: entries)
      }
      cached = built
      return built
    }

    func forget() { lock.withLock { cached = nil } }
  }

  private static let triggerPattern =
    "(?<![\\p{L}\\p{N}]['\u{2019}-])\\b(?:emoji|emoticon)\\b"
    + "(?!['\u{2019}-][\\p{L}\\p{N}])"
  private static let tokenPattern = "[\\p{L}\\p{N}]+(?:['\u{2019}-][\\p{L}\\p{N}]+)*"
  private static let horizontalSeparatorPattern = #"[ \t-]+"#
  private static let dictionaryPunctuationPattern = "[:.,!()\"]"
  private static let leadingCommaPattern = #"\bcomma,?[ \t]+$"#

  /// Literal-discussion nouns after `"emoji"`/`"emoticon"` that suppress glyph conversion.
  private static let discussionNouns: Set<String> = [
    "category", "categories", "feature", "features",
    "name", "names", "symbol", "symbols", "word", "words",
    "button", "buttons", "glyph", "glyphs", "icon", "icons",
    "character", "characters",
    "version", "format", "library", "set", "picker", "keyboard",
    "meaning", "description", "usage", "shortcode", "unicode", "code",
  ]

  private static let noSpaceAfter: Set<Character> = [
    "(", "[", "{", "\"", "\u{201C}", "\u{2018}",
  ]
  private static let noSpaceBefore: Set<Character> = [
    ".", "!", "?", ",", ";", ":", ")", "]", "}", "\"", "\u{201D}", "\u{2019}", "\u{2014}",
    "\u{2013}",
  ]

  private let customEntries: [Entry]?

  package init() { self.customEntries = nil }

  package init(entries: [Entry]) { self.customEntries = entries }

  package static var isDictionaryLoaded: Bool { Cache.shared.isLoaded }

  package static func forgetCache() { Cache.shared.forget() }

  package func format(
    _ text: String,
    spokenPunctuation: Bool = false,
    protectedSentinels: [String] = []
  ) -> String {
    let triggers = reMatches(Self.triggerPattern, text)
    guard !triggers.isEmpty else { return text }

    let data: DictionaryData? =
      if let customEntries {
        customEntries.isEmpty ? nil : Self.buildDictionary(from: customEntries)
      } else {
        Cache.shared.dictionary()
      }
    guard let data else { return text }

    let tokens = reMatches(Self.tokenPattern, text)

    let ns = text as NSString
    let length = ns.length
    let protectedRanges = Self.collectProtectedRanges(in: ns, extra: protectedSentinels)
    var cursor = 0
    var tokenCursor = 0
    var output = ""

    for trigger in triggers {
      let trigRange = trigger.result.range
      if trigRange.location < cursor { continue }

      if Self.hasDiscussionNounFollow(ns: ns, after: trigRange.location + trigRange.length) {
        continue
      }

      while tokenCursor < tokens.count,
        tokens[tokenCursor].result.range.location + tokens[tokenCursor].result.range.length
          <= trigRange.location
      {
        tokenCursor += 1
      }

      let windowStart = max(0, tokenCursor - data.longest)
      let preceding = tokens[windowStart..<tokenCursor].filter {
        $0.result.range.location >= cursor
      }
      guard let lastToken = preceding.last else { continue }

      let lastEnd = lastToken.result.range.location + lastToken.result.range.length
      let gap = ns.substring(with: NSRange(location: lastEnd, length: trigRange.location - lastEnd))
      guard Self.isAllowedTriggerGap(gap) else { continue }

      let triggerEnd = trigRange.location + trigRange.length
      var chosenEmoji: String? = nil
      var chosenStart = trigRange.location

      let maxSpan = min(data.longest, preceding.count)
      for size in stride(from: maxSpan, through: 1, by: -1) {
        let span = preceding.suffix(size)
        guard let firstToken = span.first else { continue }
        let start = firstToken.result.range.location
        let candidateRange = NSRange(location: start, length: triggerEnd - start)
        guard !Self.overlapsProtectedRange(candidateRange, protectedRanges: protectedRanges) else {
          continue
        }
        let raw = ns.substring(with: NSRange(location: start, length: lastEnd - start))
        guard !raw.contains("\n"), !raw.contains("\r") else { continue }
        let normalized = Self.normalizeLookupKey(raw)
        if let emoji = data.table[normalized] {
          chosenEmoji = emoji
          chosenStart = start
          break
        }
      }

      guard let emoji = chosenEmoji else { continue }
      if spokenPunctuation, chosenStart > cursor {
        let prefix = ns.substring(with: NSRange(location: cursor, length: chosenStart - cursor))
        if let commaMatch = reMatches(Self.leadingCommaPattern, prefix).first {
          let adjustedStart = cursor + commaMatch.result.range.location
          let extendedRange = NSRange(location: adjustedStart, length: triggerEnd - adjustedStart)
          if !Self.overlapsProtectedRange(extendedRange, protectedRanges: protectedRanges) {
            chosenStart = adjustedStart
          }
        }
      }

      output += ns.substring(with: NSRange(location: cursor, length: chosenStart - cursor))
      if let prev = output.last, !prev.isWhitespace, !Self.noSpaceAfter.contains(prev) {
        output.append(" ")
      }
      output += emoji
      if triggerEnd < length {
        let rest = ns.substring(
          with: NSRange(location: triggerEnd, length: min(2, length - triggerEnd)))
        if let next = rest.first, !next.isWhitespace, !Self.noSpaceBefore.contains(next) {
          output.append(" ")
        }
      }
      cursor = triggerEnd
    }

    if cursor == 0 { return text }
    output += ns.substring(with: NSRange(location: cursor, length: length - cursor))
    return output
  }

  private static func isAllowedTriggerGap(_ gap: String) -> Bool {
    guard !gap.isEmpty else { return false }
    var sawPunct = false
    for s in gap.unicodeScalars {
      if s == " " || s == "\t" { continue }
      if !sawPunct, s == "," || s == "-" || s == "\u{2013}" || s == "\u{2014}" {
        sawPunct = true
        continue
      }
      return false
    }
    return true
  }

  private static func collectProtectedRanges(in ns: NSString, extra: [String]) -> [NSRange] {
    var ranges: [NSRange] = []
    let length = ns.length
    var pos = 0
    while pos < length {
      let start = ns.range(
        of: "\u{E000}", options: [], range: NSRange(location: pos, length: length - pos))
      if start.location == NSNotFound { break }
      let afterStart = start.location + start.length
      let end = ns.range(
        of: "\u{E001}",
        options: [],
        range: NSRange(location: afterStart, length: length - afterStart)
      )
      if end.location != NSNotFound {
        ranges.append(
          NSRange(location: start.location, length: (end.location + end.length) - start.location))
        pos = end.location + end.length
      } else {
        ranges.append(start)
        pos = afterStart
      }
    }
    for sentinel in extra + ["\u{E001}"] where !sentinel.isEmpty {
      var searchPos = 0
      while searchPos < length {
        let found = ns.range(
          of: sentinel,
          options: [],
          range: NSRange(location: searchPos, length: length - searchPos)
        )
        if found.location == NSNotFound { break }
        ranges.append(found)
        searchPos = found.location + found.length
      }
    }
    return ranges
  }

  private static func overlapsProtectedRange(_ range: NSRange, protectedRanges: [NSRange]) -> Bool {
    protectedRanges.contains { NSIntersectionRange(range, $0).length > 0 }
  }

  private static func hasDiscussionNounFollow(ns: NSString, after index: Int) -> Bool {
    let length = ns.length
    var cursor = index
    while cursor < length {
      guard let scalar = Unicode.Scalar(ns.character(at: cursor)) else { break }
      if !CharacterSet.whitespacesAndNewlines.contains(scalar) { break }
      cursor += 1
    }
    guard cursor < length else { return false }
    let tail = ns.substring(from: cursor)
    guard let match = reMatches("^" + Self.tokenPattern, tail).first else { return false }
    return discussionNouns.contains(match.whole.lowercased())
  }

  private static func normalizeLookupKey(_ text: String) -> String {
    let standardized = text.lowercased()
      .replacingOccurrences(of: "\u{2019}", with: "'")
      .replacingOccurrences(of: "\u{2018}", with: "'")
      .replacingOccurrences(of: "\u{201C}", with: "\"")
      .replacingOccurrences(of: "\u{201D}", with: "\"")
    return reSub(horizontalSeparatorPattern, standardized, caseInsensitive: false) { _ in " " }
      .trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
  }

  private static func relaxedLookupKey(_ text: String) -> String {
    let withoutPunct = reSub(
      dictionaryPunctuationPattern, normalizeLookupKey(text), caseInsensitive: false
    ) { _ in " " }
    return normalizeLookupKey(withoutPunct)
  }

  private static func buildDictionary(from entries: [Entry]) -> DictionaryData {
    var table: [String: String] = [:]
    var longest = 1

    func insert(_ raw: String, emoji: String) {
      let tokenCount = reMatches(tokenPattern, raw).count
      longest = max(longest, tokenCount)
      let exactKey = normalizeLookupKey(raw)
      if !exactKey.isEmpty, table[exactKey] == nil {
        table[exactKey] = emoji
      }
      let relaxedKey = relaxedLookupKey(raw)
      if !relaxedKey.isEmpty, relaxedKey != exactKey, table[relaxedKey] == nil {
        table[relaxedKey] = emoji
      }
    }

    // Insert all canonical names before synonyms so canonical wins on equal-span collisions while
    // longest-to-shortest span scanning still lets multi-word synonyms beat shorter canonicals.
    for entry in entries {
      insert(entry.phrase, emoji: entry.emoji)
    }
    for entry in entries {
      for syn in entry.synonyms {
        insert(syn, emoji: entry.emoji)
      }
    }

    return DictionaryData(table: table, longest: longest)
  }
}
