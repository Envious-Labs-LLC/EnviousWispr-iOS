import Foundation

/// American to British spelling for the English (UK) dictation choice.
///
/// Replaces whole words from a bundled table (`british-spelling.json`) generated from VarCon. The
/// table excludes every word VarCon marks as sense-dependent ("program", "check", "practice",
/// "license"...), so this type decides only which tokens in a text are prose words it may touch.
///
/// A token is left alone when it is:
/// - Title-case in mid-sentence: a name ("Kennedy Center", "Labor Day"). A Title-case word at the
///   start of a sentence or a list item converts.
/// - ALL-CAPS or mixed case ("COLOR", "iColor"): an acronym, a shout, or an identifier.
/// - Touching a digit, a letter outside ASCII, or `_ @ / \ # $ = < >`, or joined to a word by `.`
///   or `:` with no space ("color.js", "self.color", "https://center.io").
/// - One of the user's Custom Words, or inside a snippet sentinel.
///
/// Loaded lazily on first actual `en-GB` conversion inside an `autoreleasepool` and evicted by
/// `TextCleanup.rest()` so `en-US` and idle keyboard memory stay untouched.
public struct BritishSpellingConverter: Sendable {
  public enum LoadError: Error, CustomStringConvertible, Sendable {
    case missingResource(String)
    case decodeFailed(String)

    public var description: String {
      switch self {
      case .missingResource(let message):
        return "BritishSpellingConverter: resource missing: \(message)"
      case .decodeFailed(let message):
        return "BritishSpellingConverter: decode failed: \(message)"
      }
    }
  }

  public struct Result: Sendable, Equatable {
    public let text: String
    public let swaps: Int

    public init(text: String, swaps: Int) {
      self.text = text
      self.swaps = swaps
    }
  }

  private final class Cache: @unchecked Sendable {
    static let shared = Cache()
    private let lock = NSLock()
    private var cached: BritishSpellingConverter?

    var isLoaded: Bool {
      lock.withLock { cached != nil }
    }

    func converter() -> BritishSpellingConverter? {
      lock.lock()
      defer { lock.unlock() }
      if let cached { return cached }
      let built: BritishSpellingConverter? = autoreleasepool {
        try? BritishSpellingConverter.load()
      }
      cached = built
      return built
    }

    func forget() {
      lock.withLock { cached = nil }
    }
  }

  static let resourceName = "british-spelling"

  /// Lowercased American form (apostrophes as `'`) to its British form.
  private let table: [String: String]

  /// Number of American forms the table maps.
  public var entryCount: Int { table.count }

  init(table: [String: String]) {
    self.table = table
  }

  public static var isDictionaryLoaded: Bool {
    Cache.shared.isLoaded
  }

  public static func forgetCache() {
    Cache.shared.forget()
  }

  /// True only for English (UK) (`en-GB`, `en_GB`). Never matches `en-US`, `en-AU`, `en-CA`,
  /// bare `en`, or non-English locales.
  public static func isUKLocale(_ locale: String?) -> Bool {
    guard let trimmed = locale?.trimmingCharacters(in: .whitespacesAndNewlines),
      !trimmed.isEmpty
    else { return false }
    return isUKLocale(Locale(identifier: trimmed))
  }

  public static func isUKLocale(_ locale: Locale) -> Bool {
    locale.language.languageCode?.identifier.lowercased() == "en"
      && locale.language.region?.identifier.uppercased() == "GB"
  }

  /// Converts `text` using the lazily cached bundled table when `locale` is `en-GB` / `en_GB`.
  /// Returns `text` unchanged without loading the table for non-UK locales or on load failure.
  public static func convertIfUK(
    _ text: String,
    locale: String?,
    protectedWords: Set<String> = [],
    protectedSpans: [String] = []
  ) -> String {
    guard !text.isEmpty, isUKLocale(locale), let converter = Cache.shared.converter() else {
      return text
    }
    return converter.convert(
      text,
      protectedWords: protectedWords,
      protectedSpans: protectedSpans
    ).text
  }

  /// Convenience overload computing `protectedWords(from:)` only when `en-GB` is active.
  public static func convertIfUK(
    _ text: String,
    locale: String?,
    userProtectedWords: [CustomWordEntry],
    protectedSpans: [String] = []
  ) -> String {
    guard !text.isEmpty, isUKLocale(locale), let converter = Cache.shared.converter() else {
      return text
    }
    return converter.convert(
      text,
      protectedWords: protectedWords(from: userProtectedWords),
      protectedSpans: protectedSpans
    ).text
  }

  /// Lowercased words a British conversion must leave alone: the user's own Custom Words from
  /// `entries` (never pack words), including each canonical and each word inside a multi-word
  /// entry (a Custom Word "Kennedy Center" protects "center").
  public static func protectedWords(from entries: [CustomWordEntry]) -> Set<String> {
    var words: Set<String> = []
    for entry in entries {
      let canonical = entry.word
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
        .replacingOccurrences(of: "\u{2019}", with: "'")
      guard !canonical.isEmpty else { continue }
      words.insert(canonical)
      for word in canonical.split(whereSeparator: { !($0.isLetter || $0 == "'") }) {
        words.insert(String(word))
      }
    }
    return words
  }

  /// Loads the bundled table. Throws on a missing, unreadable, or empty table.
  public static func load() throws -> BritishSpellingConverter {
    try load(from: .module)
  }

  /// Loads the table from `bundle`; `load()` passes `Bundle.module`.
  public static func load(from bundle: Bundle) throws -> BritishSpellingConverter {
    guard let url = bundle.url(forResource: resourceName, withExtension: "json") else {
      throw LoadError.missingResource("\(resourceName).json not in bundle")
    }
    let data: Data
    do {
      data = try Data(contentsOf: url)
    } catch {
      throw LoadError.missingResource("read \(resourceName).json: \(error.localizedDescription)")
    }
    let table: [String: String]
    do {
      table = try JSONDecoder().decode([String: String].self, from: data)
    } catch {
      throw LoadError.decodeFailed("decode \(resourceName).json: \(error.localizedDescription)")
    }
    guard !table.isEmpty else {
      throw LoadError.decodeFailed("\(resourceName).json is empty")
    }
    return BritishSpellingConverter(table: table)
  }

  /// The `Bundle.module` URL of the bundled table, or nil if the resource bundle did not ship.
  /// Uses the same lookup as `load()`, so tests can prove the shipped resource resolves.
  public static var bundledTableURLForDiagnostics: URL? {
    Bundle.module.url(forResource: resourceName, withExtension: "json")
  }

  /// Converts every eligible American spelling in `text` to British.
  ///
  /// - Parameters:
  ///   - protectedWords: lowercased words that are never changed (the user's Custom Words).
  ///   - protectedSpans: exact substrings whose tokens are never changed (snippet sentinels).
  public func convert(
    _ text: String,
    protectedWords: Set<String> = [],
    protectedSpans: [String] = []
  ) -> Result {
    let chars = Array(text)
    guard !chars.isEmpty else { return Result(text: text, swaps: 0) }
    let literals = Array(
      Set(
        text.split(whereSeparator: \.isWhitespace).filter { chunk in
          chunk.contains("/") || chunk.contains("\\") || chunk.contains("@")
            || zip(chunk, chunk.dropFirst()).contains { pair in
              pair.0 == "." && (pair.1.isLetter || pair.1.isNumber)
            }
        }.map { String($0) }
      )
    )
    let blocked = Self.blockedMask(chars: chars, spans: protectedSpans + literals)

    var output = ""
    output.reserveCapacity(text.utf8.count)
    var swaps = 0
    var index = 0
    while index < chars.count {
      guard Self.isASCIILetter(chars[index]) else {
        output.append(chars[index])
        index += 1
        continue
      }
      var end = index + 1
      while end < chars.count {
        if Self.isASCIILetter(chars[end]) {
          end += 1
        } else if Self.isApostrophe(chars[end]), end + 1 < chars.count,
          Self.isASCIILetter(chars[end + 1])
        {
          end += 1
        } else {
          break
        }
      }
      if let british = replacement(
        start: index,
        end: end,
        chars: chars,
        blocked: blocked,
        protectedWords: protectedWords
      ) {
        output.append(british)
        swaps += 1
      } else {
        output.append(contentsOf: chars[index..<end])
      }
      index = end
    }
    return Result(text: swaps == 0 ? text : output, swaps: swaps)
  }

  // MARK: - Token decision

  private func replacement(
    start: Int,
    end: Int,
    chars: [Character],
    blocked: [Bool],
    protectedWords: Set<String>
  ) -> String? {
    if blocked[start..<end].contains(true) { return nil }
    if Self.isCodeContext(start: start, end: end, chars: chars) { return nil }

    let token = chars[start..<end]
    var key = ""
    var apostrophe: Character?
    for character in token {
      if Self.isApostrophe(character) {
        apostrophe = character
        key.append("'")
      } else {
        key.append(contentsOf: character.lowercased())
      }
    }
    let normalizedKey = key.replacingOccurrences(of: "\u{2019}", with: "'")
    if protectedWords.contains(normalizedKey)
      || ["'s", "s", "es"].contains(where: { ending in
        normalizedKey.hasSuffix(ending)
          && protectedWords.contains(String(normalizedKey.dropLast(ending.count)))
      })
    {
      return nil
    }
    guard let british = table[normalizedKey] else { return nil }

    let isLower = token.allSatisfy { !$0.isUppercase }
    let isTitle =
      token.first?.isUppercase == true && token.dropFirst().allSatisfy { !$0.isUppercase }
    if isTitle, Self.nextTokenIsTitleCase(after: end, chars: chars) {
      return nil
    }
    guard isLower || (isTitle && Self.isSentenceStart(start, chars: chars)) else { return nil }

    var result = british
    if let apostrophe, apostrophe != "'" {
      result = result.replacingOccurrences(of: "'", with: String(apostrophe))
    }
    if isTitle {
      result = result.prefix(1).uppercased() + result.dropFirst()
    }
    return result
  }

  private static func nextTokenIsTitleCase(after end: Int, chars: [Character]) -> Bool {
    guard end < chars.count, chars[end].isWhitespace, !chars[end].isNewline else { return false }
    let nextTail = chars[end...].drop(while: { $0.isWhitespace && !$0.isNewline })
    guard let first = nextTail.first, first.isUppercase else { return false }
    guard let second = nextTail.dropFirst().first else { return false }
    if second.isLowercase { return true }
    return isApostrophe(second) && nextTail.dropFirst(2).first?.isUppercase == true
  }

  /// True when the token is part of an identifier, a path, an address, or a number.
  private static func isCodeContext(start: Int, end: Int, chars: [Character]) -> Bool {
    if start > 0 {
      let previous = chars[start - 1]
      if isCodeNeighbour(previous) { return true }
      // "self.color", "https://center.io": joined to the word before by `.` or `:`.
      if previous == "." || previous == ":", start > 1, !chars[start - 2].isWhitespace {
        return true
      }
    }
    if end < chars.count {
      let next = chars[end]
      if isCodeNeighbour(next) { return true }
      // "color.js", "color:red": joined to what follows. A sentence end ("the color.") or a
      // closing quote after it is prose.
      if next == "." || next == ":", end + 1 < chars.count {
        let after = chars[end + 1]
        if !after.isWhitespace, !isClosingPunctuation(after) { return true }
      }
    }
    return false
  }

  /// Start of text, or only spaces and opening quotes/brackets back to a sentence-ending mark
  /// (excluding abbreviations like `Mr.` and `Dr.` via `InverseTextNormalizer.slashSentenceBreak`),
  /// a newline, or a line-opening list marker (`- `, `* `, `+ `, `• `, `# `, `1) `).
  private static func isSentenceStart(_ start: Int, chars: [Character]) -> Bool {
    var cursor = start - 1
    while cursor >= 0, chars[cursor] == " " || chars[cursor] == "\t" || isOpening(chars[cursor]) {
      cursor -= 1
    }
    guard cursor >= 0 else { return true }
    if chars[cursor].isNewline { return true }
    let previousToken = String(
      chars[...cursor].reversed().prefix(while: { !$0.isWhitespace }).reversed()
    )
    if firstMatch(
      "(?:\(InverseTextNormalizer.slashSentenceBreak))$",
      previousToken + " ",
      caseInsensitive: false
    ) != nil {
      return true
    }
    return isLineOpeningListMarker(endingAt: cursor, chars: chars)
  }

  /// True when `chars[end]` is a list or heading marker that is the first thing on its line.
  private static func isLineOpeningListMarker(endingAt end: Int, chars: [Character]) -> Bool {
    var markerStart = end
    switch chars[end] {
    case "-", "*", "+", "\u{2022}":
      break
    case "#":
      while markerStart > 0, chars[markerStart - 1] == "#" { markerStart -= 1 }
    case ")":
      var digit = end - 1
      while digit >= 0, chars[digit].isASCII, chars[digit].isNumber { digit -= 1 }
      guard digit < end - 1 else { return false }
      markerStart = digit + 1
    default:
      return false
    }
    var cursor = markerStart - 1
    while cursor >= 0, chars[cursor] == " " || chars[cursor] == "\t" { cursor -= 1 }
    return cursor < 0 || chars[cursor].isNewline
  }

  private static func blockedMask(chars: [Character], spans: [String]) -> [Bool] {
    var blocked = [Bool](repeating: false, count: chars.count)
    var byFirst: [Character: [[Character]]] = [:]
    for span in spans {
      let pattern = Array(span)
      guard let first = pattern.first else { continue }
      byFirst[first, default: []].append(pattern)
    }
    guard !byFirst.isEmpty else { return blocked }
    for start in chars.indices {
      guard let candidates = byFirst[chars[start]] else { continue }
      for pattern in candidates
      where start + pattern.count <= chars.count
        && chars[start..<(start + pattern.count)].elementsEqual(pattern)
      {
        for position in start..<(start + pattern.count) { blocked[position] = true }
      }
    }
    return blocked
  }

  // MARK: - Character classes

  private static func isASCIILetter(_ character: Character) -> Bool {
    guard let value = character.asciiValue else { return false }
    return (65...90).contains(value) || (97...122).contains(value)
  }

  private static func isApostrophe(_ character: Character) -> Bool {
    character == "'" || character == "\u{2019}"
  }

  private static func isOpening(_ character: Character) -> Bool {
    "\"'([\u{201C}\u{2018}".contains(character)
  }

  private static func isClosingPunctuation(_ character: Character) -> Bool {
    "\"')]\u{201D}\u{2019}".contains(character)
  }

  private static func isCodeNeighbour(_ character: Character) -> Bool {
    character.isLetter || character.isNumber || "_@/\\#$=<>".contains(character)
  }
}
