import Foundation

/// Removes common hesitation filler words (um, uh, hmm, ...) while preserving quantity + unit
/// combinations (#2728), language-protected tokens (#2259, #2614), and newline boundaries.
package enum FillerRemoval {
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

  package static func removingFillers(
    from text: String,
    language: String?,
    englishVetoed: Bool = false
  ) -> String {
    guard let pattern = fillerPattern else { return text }
    let protected = protectedTokens(forLanguage: language, englishVetoed: englishVetoed)
    let range = NSRange(text.startIndex..., in: text)
    var result = text
    for match in pattern.matches(in: text, range: range).reversed() {
      guard let wordRange = Range(match.range(at: 1), in: text) else { continue }
      if protected.contains(text[wordRange].lowercased()) { continue }
      guard let fullRange = Range(match.range, in: text) else { continue }
      let isLineInitial =
        fullRange.lowerBound == result.startIndex
        || result[result.index(before: fullRange.lowerBound)].isNewline
      result.removeSubrange(fullRange)
      if isLineInitial {
        var spaceEnd = fullRange.lowerBound
        while spaceEnd < result.endIndex, result[spaceEnd] == " " || result[spaceEnd] == "\t" {
          spaceEnd = result.index(after: spaceEnd)
        }
        if spaceEnd > fullRange.lowerBound {
          result.removeSubrange(fullRange.lowerBound..<spaceEnd)
        }
      }
    }
    return
      result
      .replacingOccurrences(of: #"[ \t]{2,}|\t"#, with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
