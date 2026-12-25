import Foundation

/// Normalizes language identifiers (ISO 639-1 or BCP-47) to lowercased base codes.
package enum LanguageNormalizer {
  package static func baseCode(_ raw: String?) -> String? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
      !trimmed.isEmpty
    else { return nil }
    let lower = trimmed.lowercased()
    if lower == "und" { return nil }
    if lower.hasPrefix("zh") || lower.hasPrefix("cmn") || lower.hasPrefix("yue") {
      return "zh"
    }
    if lower.hasPrefix("nb") || lower.hasPrefix("nn") {
      return "no"
    }
    let separator = lower.firstIndex(where: { $0 == "-" || $0 == "_" })
    let prefix = separator.map { String(lower[..<$0]) } ?? lower
    return (prefix.count == 2 || prefix.count == 3) ? prefix : nil
  }
}

package enum LanguageScriptGuardrail {
  static let nonLatinScriptLanguages: Set<String> = [
    "ar", "bg", "bn", "el", "gu", "he", "hi", "ja", "ka", "km", "kn",
    "ko", "lo", "ml", "mr", "my", "ne", "pa", "ru", "sa", "si", "sr",
    "ta", "te", "th", "uk", "ur", "yi", "yue", "zh",
  ]

  static func isNonLatinScript(_ lang: String) -> Bool {
    nonLatinScriptLanguages.contains(lang.lowercased())
  }

  static let unsegmentedScriptLanguages: Set<String> = [
    "ja", "zh", "yue", "th", "lo", "my", "km",
  ]

  static func isUnsegmentedScript(_ lang: String) -> Bool {
    unsegmentedScriptLanguages.contains(lang.lowercased())
  }
}
