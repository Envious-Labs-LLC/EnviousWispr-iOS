import Foundation

/// Removes common hesitation filler words (um, uh, hmm, ...) while preserving numeric units (#2728),
/// language-protected tokens (#2259, #2614), and user custom dictionary words.
package enum FillerRemoval {
  /// Eight onomatopoeic fillers are removed everywhere; `mm` and `ah` refuse removal after digits
  /// (`(?<![0-9])(?<![0-9] )(?<![0-9]-)`) so "5 mm" and "10 ah" stay intact (#2728).
  package static let fillerPattern: NSRegularExpression? = {
    try? NSRegularExpression(
      pattern:
        #"(?:^|\s*)((?:\b(?:um|umm|uh|uhh|hmm|mhm|mmm|er)\b)|(?:(?<![0-9])(?<![0-9] )(?<![0-9]-)\b(?:mm|ah)\b))[-.,!?…:;—]*(?=\s|$)"#,
      options: .caseInsensitive
    )
  }()

  private static let languageProtectedTokens: [String: Set<String>] = [
    "de": ["er", "um"],
    "nl": ["er"],
    "da": ["er"],
    "no": ["er"],
    "pt": ["um"],
    "sv": ["er"],
    "sl": ["um"],
    "hr": ["um"],
    "is": ["er", "um"],
  ]

  private static let allLanguageProtectedTokens: Set<String> =
    languageProtectedTokens.values.reduce(into: []) { $0.formUnion($1) }

  private static func protectedTokens(
    forLanguage language: String?,
    englishVetoed: Bool,
    extraProtectedTokens: Set<String>
  ) -> Set<String> {
    var protected = extraProtectedTokens
    if englishVetoed {
      protected.formUnion(allLanguageProtectedTokens)
      return protected
    }
    if let base = LanguageNormalizer.baseCode(language),
      let tokens = languageProtectedTokens[base]
    {
      protected.formUnion(tokens)
    }
    return protected
  }

  package static func removingFillers(
    from text: String,
    language: String?,
    englishVetoed: Bool = false,
    extraProtectedTokens: Set<String> = []
  ) -> String {
    guard let pattern = fillerPattern else { return text }
    let protected = protectedTokens(
      forLanguage: language,
      englishVetoed: englishVetoed,
      extraProtectedTokens: extraProtectedTokens
    )
    let range = NSRange(text.startIndex..., in: text)
    var result = text
    for match in pattern.matches(in: text, range: range).reversed() {
      guard let wordRange = Range(match.range(at: 1), in: text) else { continue }
      if protected.contains(text[wordRange].lowercased()) { continue }
      guard let fullRange = Range(match.range, in: text) else { continue }
      result.removeSubrange(fullRange)
    }
    return
      result
      .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
