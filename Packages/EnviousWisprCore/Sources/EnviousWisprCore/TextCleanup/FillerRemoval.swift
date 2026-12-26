import Foundation

/// Removes common hesitation filler words (um, uh, hmm, ...) while preserving quantity + unit
/// combinations (#2728), language-protected tokens (#2259, #2614), and newline boundaries.
package enum FillerRemoval {
  /// Marks that open what follows, so no space may stay behind them when a filler goes.
  private static let openingMarks: Set<Character> = [
    "\"", "'", "\u{201C}", "\u{2018}", "\u{201E}", "\u{201A}", "«", "‹", "(", "[", "{", "¡", "¿",
  ]

  /// Quantity + `mm`/`ah` matches branch 1 (no capture group 1, so kept verbatim); standalone
  /// fillers match branch 2 (captured in group 1 and removed unless language-protected).
  package static let fillerPattern: NSRegularExpression? = {
    let quantity = #"(?:\p{Nd}|\b(?:"# + InverseTextNormalizer.numwordNoAndAlt + #"))"#
    let unit = #"\b(?:mm|ah)\b"#
    let filler = #"\h*(\b(?:um|umm|uh|uhh|hmm|mhm|mmm|er|mm|ah)\b)[-.,!?…:;—]*(?=\s|$)"#
    let pattern = quantity + #"\h*-?\h*"# + unit + "|" + filler
    return try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
  }()

  private static let languageProtectedTokens: [String: Set<String>] = [
    "de": ["er", "um"],
    "nl": ["er"],
    "da": ["er"],
    "no": ["er"],
    "pt": ["um"],
    "sv": ["er"],
    "tr": ["er"],
    "sl": ["um"],
    "hr": ["um"],
    "is": ["er", "um"],
  ]

  private static let allLanguageProtectedTokens: Set<String> =
    languageProtectedTokens.values.reduce(into: []) { $0.formUnion($1) }

  private static func protectedTokens(
    forLanguage language: String?,
    englishVetoed: Bool
  ) -> Set<String> {
    if englishVetoed {
      return allLanguageProtectedTokens
    }
    guard let base = LanguageNormalizer.baseCode(language) else {
      return []
    }
    return languageProtectedTokens[base] ?? []
  }

  /// `handsOnCapital`: a filler that began a sentence gives its capital to the next word.
  package static func removingFillers(
    from text: String,
    language: String?,
    englishVetoed: Bool = false,
    handsOnCapital: Bool = true
  ) -> String {
    guard let pattern = fillerPattern else { return text }
    let protected = protectedTokens(forLanguage: language, englishVetoed: englishVetoed)
    let range = NSRange(text.startIndex..., in: text)
    var result = text
    for match in pattern.matches(in: text, range: range).reversed() {
      guard let wordRange = Range(match.range(at: 1), in: text) else { continue }
      let word = text[wordRange]
      if protected.contains(word.lowercased()) { continue }
      // A hesitation is written "Um" or "um". All capitals is a name: the ER, UM, 20 AH.
      if word.allSatisfy(\.isUppercase) { continue }
      guard let fullRange = Range(match.range, in: text) else { continue }
      let before =
        fullRange.lowerBound == result.startIndex
        ? nil : result[result.index(before: fullRange.lowerBound)]
      // The match takes the spaces before the filler, so a mark here touches the word itself.
      let followsOpeningMark =
        fullRange.lowerBound == wordRange.lowerBound && before.map(openingMarks.contains) == true
      let endsSentence = before.map { ".!?…".contains($0) } == true
      result.removeSubrange(fullRange)
      if before == nil || before?.isNewline == true || followsOpeningMark {
        var spaceEnd = fullRange.lowerBound
        while spaceEnd < result.endIndex, result[spaceEnd] == " " || result[spaceEnd] == "\t" {
          spaceEnd = result.index(after: spaceEnd)
        }
        if spaceEnd > fullRange.lowerBound {
          result.removeSubrange(fullRange.lowerBound..<spaceEnd)
        }
      }
      if handsOnCapital, word.first?.isUppercase == true, followsOpeningMark || endsSentence {
        result =
          String(result[..<fullRange.lowerBound])
          + TextCleanup.capitalizingFirstWord(in: String(result[fullRange.lowerBound...]))
      }
    }
    return
      result
      .replacingOccurrences(of: #"[ \t]{2,}|\t"#, with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
