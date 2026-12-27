import Foundation

/// Deterministic spoken-emoji conversion (`"thumbs up emoji"` -> `"👍"`).
///
/// Loaded lazily on first `"emoji"` / `"emoticon"` trigger match and released by `TextCleanup.rest()`
/// so idle keyboard memory stays untouched (zero ICU multi-regex heap overhead).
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

  private struct Surface: Sendable {
    let text: String
    let entry: Entry
  }

  private struct DictionaryData: Sendable {
    let canonical: [String: Surface]
    let synonyms: [String: Surface]
    let phonetic: [String: [Surface]]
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
      guard let url = Bundle.module.url(forResource: "emoji-dictionary", withExtension: "json"),
        let data = try? Data(contentsOf: url),
        let entries = try? JSONDecoder().decode([Entry].self, from: data),
        !entries.isEmpty
      else { return nil }
      let built = SpokenEmojiFormatter.buildDictionary(from: entries)
      cached = built
      return built
    }

    func forget() { lock.withLock { cached = nil } }
  }

  private static let triggerPattern = #"\b(?:emoji|emoticon)\b"#
  private static let tokenPattern = #"[\p{L}\p{N}'-]+"#
  private static let spaceSeparatorPattern = #"[\s,.!?:—–-]+"#
  private static let phoneticMaxLevenshtein = 2
  private static let phoneticMaxLookbackTokens = 4
  private static let phoneticLookbackUTF16 = 80
  private static let ambiguityMargin = 0.05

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

  package func format(_ text: String, protectedSentinels: [String] = []) -> String {
    guard
      text.range(of: "emoji", options: .caseInsensitive) != nil
        || text.range(of: "emoticon", options: .caseInsensitive) != nil
    else { return text }

    let data: DictionaryData? =
      if let customEntries {
        customEntries.isEmpty ? nil : Self.buildDictionary(from: customEntries)
      } else {
        Cache.shared.dictionary()
      }
    guard let data else { return text }

    let triggers = reMatches(Self.triggerPattern, text)
    guard !triggers.isEmpty else { return text }
    let tokens = reMatches(Self.tokenPattern, text)

    let ns = text as NSString
    let length = ns.length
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
      guard !preceding.isEmpty else { continue }

      var chosen: Surface? = nil
      var chosenStart = trigRange.location

      for pool in [data.canonical, data.synonyms] {
        let maxSpan = min(data.longest, preceding.count)
        for size in stride(from: maxSpan, through: 1, by: -1) {
          let span = preceding.suffix(size)
          guard let firstToken = span.first else { continue }
          let start = firstToken.result.range.location
          let raw = ns.substring(with: NSRange(location: start, length: trigRange.location - start))
          guard !Self.containsProtectedSentinel(raw, extra: protectedSentinels) else { continue }
          let normalized = Self.normalizePhrase(raw)
          if let hit = pool[normalized] {
            chosen = hit
            chosenStart = start
            break
          }
        }
        if chosen != nil { break }
      }

      if chosen == nil {
        let minLocation = max(cursor, trigRange.location - Self.phoneticLookbackUTF16)
        let tail = Array(
          preceding.filter { $0.result.range.location >= minLocation }
            .suffix(Self.phoneticMaxLookbackTokens))
        for size in stride(from: tail.count, through: 1, by: -1) {
          let span = tail.suffix(size)
          guard let firstToken = span.first else { continue }
          let start = firstToken.result.range.location
          let raw = ns.substring(with: NSRange(location: start, length: trigRange.location - start))
          guard !Self.containsProtectedSentinel(raw, extra: protectedSentinels) else { continue }

          let phrase = span.map { $0.whole.lowercased() }.joined(separator: " ")
          let lettersOnly = String(phrase.filter(\.isLetter))
          guard !lettersOnly.isEmpty, phrase.count >= 2 else { continue }
          let code = WordCorrector.soundexCode(lettersOnly)
          guard let candidates = data.phonetic[code], !candidates.isEmpty else { continue }

          // Group by canonical glyph phrase so synonym surfaces do not compete against themselves.
          var bestPerPhrase: [String: (surface: Surface, similarity: Double)] = [:]
          for candidate in candidates {
            let sim = WordCorrector.levenshteinSimilarity(phrase, candidate.text)
            let key = candidate.entry.phrase
            if let existing = bestPerPhrase[key], existing.similarity >= sim { continue }
            bestPerPhrase[key] = (candidate, sim)
          }

          let ranked = bestPerPhrase.values.sorted {
            $0.similarity != $1.similarity
              ? $0.similarity > $1.similarity
              : $0.surface.entry.phrase < $1.surface.entry.phrase
          }
          guard let best = ranked.first else { continue }
          let second = ranked.count > 1 ? ranked[1].similarity : 0.0
          let distance = WordCorrector.levenshteinDistance(phrase, best.surface.text)
          guard best.similarity - second >= Self.ambiguityMargin,
            distance <= Self.phoneticMaxLevenshtein
          else { continue }

          chosen = best.surface
          chosenStart = start
          break
        }
      }

      guard let selected = chosen else { continue }
      output += ns.substring(with: NSRange(location: cursor, length: chosenStart - cursor))
      if let prev = output.last, !prev.isWhitespace, !Self.noSpaceAfter.contains(prev) {
        output.append(" ")
      }
      output += selected.entry.emoji
      let triggerEnd = trigRange.location + trigRange.length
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

  private static func containsProtectedSentinel(_ text: String, extra: [String]) -> Bool {
    if text.contains("\u{E000}") || text.contains("\u{E001}") { return true }
    return extra.contains { !$0.isEmpty && text.contains($0) }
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

  private static func normalizePhrase(_ text: String) -> String {
    reSub(spaceSeparatorPattern, text.lowercased(), caseInsensitive: false) { _ in " " }
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func buildDictionary(from entries: [Entry]) -> DictionaryData {
    var canonical: [String: Surface] = [:]
    var synonyms: [String: Surface] = [:]
    var phonetic: [String: [Surface]] = [:]
    var longest = 1

    for entry in entries {
      let phraseNorm = normalizePhrase(entry.phrase)
      guard !phraseNorm.isEmpty else { continue }
      let phraseWords = phraseNorm.split(separator: " ").count
      longest = max(longest, phraseWords)
      let phraseSurface = Surface(text: phraseNorm, entry: entry)
      if canonical[phraseNorm] == nil { canonical[phraseNorm] = phraseSurface }

      for syn in entry.synonyms {
        let synNorm = normalizePhrase(syn)
        guard !synNorm.isEmpty else { continue }
        longest = max(longest, synNorm.split(separator: " ").count)
        let synSurface = Surface(text: synNorm, entry: entry)
        if synonyms[synNorm] == nil { synonyms[synNorm] = synSurface }
      }

      for rawSurface in [entry.phrase] + entry.synonyms {
        let lower = rawSurface.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lower.isEmpty else { continue }
        var forms = [lower]
        forms.append(contentsOf: lower.split(separator: " ").map(String.init))
        for form in forms {
          let letters = String(form.filter(\.isLetter))
          guard !letters.isEmpty else { continue }
          let code = WordCorrector.soundexCode(letters)
          phonetic[code, default: []].append(Surface(text: form, entry: entry))
        }
      }
    }

    return DictionaryData(
      canonical: canonical, synonyms: synonyms, phonetic: phonetic, longest: longest
    )
  }
}
