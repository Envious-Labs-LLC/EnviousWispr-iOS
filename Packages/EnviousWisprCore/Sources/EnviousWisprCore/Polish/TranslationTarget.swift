import Foundation

/// Target language for Dictate & Translate mode.
///
/// Stored independently from the spoken recognition locale so ASR and source-side deterministic
/// cleanup stay anchored to the spoken language while BYOK cloud polish translates into `bcp47`.
public struct TranslationTarget: Codable, Equatable, Hashable, Sendable, Identifiable {
  public let bcp47: String
  public let shortName: String
  public let displayName: String

  public var id: String { bcp47 }

  public init(bcp47: String, shortName: String, displayName: String) {
    self.bcp47 = Self.normalizeTag(bcp47)
    self.shortName = shortName.trimmingCharacters(in: .whitespacesAndNewlines)
    self.displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// Resolves a `TranslationTarget` from a BCP-47 tag, returning `nil` for empty or malformed tags.
  public init?(bcp47: String) {
    let normalized = Self.normalizeTag(bcp47)
    guard !normalized.isEmpty else { return nil }
    if let preset = Self.commonTargets.first(where: {
      $0.bcp47.caseInsensitiveCompare(normalized) == .orderedSame
    }) {
      self = preset
      return
    }
    let parts = normalized.split(separator: "-", omittingEmptySubsequences: false)
    guard let primary = parts.first,
      (2...3).contains(primary.count),
      primary.allSatisfy({ $0.isASCII && $0.isLetter }),
      parts.dropFirst().allSatisfy({
        !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
      })
    else {
      return nil
    }
    let english = Locale(identifier: "en")
    let resolvedDisplay =
      english.localizedString(forIdentifier: normalized)
      ?? english.localizedString(forLanguageCode: String(primary))
      ?? normalized
    let resolvedShort =
      english.localizedString(forLanguageCode: String(primary))
      ?? resolvedDisplay
    self.bcp47 = normalized
    self.shortName = resolvedShort
    self.displayName = resolvedDisplay
  }

  /// Lowercased primary ISO 639 language subtag (e.g. `"en"` for `"en-GB"`, `"zh"` for `"zh-Hans"`).
  public var baseLanguageCode: String {
    Self.parseTag(bcp47).language
  }

  /// True when `language` already represents this same target language, so translation is skipped.
  ///
  /// Distinct regional or script targets (`en-US` vs `en-GB`, `zh-Hans` vs `zh-Hant`, `pt-BR` vs
  /// `pt-PT`) return `false` so explicit variant targets still adapt text. Language-only targets
  /// (such as `"es"`) match regional spoken tags (`"es-ES"`) of the same base language, and
  /// script-only targets (`"zh-Hans"`, `"zh-Hant"`) match spoken tags with the same script or
  /// default Chinese region (`zh-CN`/`zh-SG` -> `Hans`, `zh-TW`/`zh-HK`/`zh-MO` -> `Hant`),
  /// while keeping `"yue"` distinct from `"zh"` and `"nn"` distinct from `"nb"`.
  public func matchesSpokenLanguage(_ language: String?) -> Bool {
    guard let trimmed = language?.trimmingCharacters(in: .whitespacesAndNewlines),
      !trimmed.isEmpty
    else {
      return false
    }
    let target = Self.parseTag(bcp47)
    let spoken = Self.parseTag(trimmed)
    guard !target.language.isEmpty, target.language == spoken.language else {
      return false
    }
    if target.script == nil, target.region == nil {
      return true
    }
    let targetScript = target.effectiveScript
    let spokenScript = spoken.effectiveScript
    if target.region == nil {
      return targetScript == spokenScript
    }
    return targetScript == spokenScript && target.region == spoken.region
  }

  /// Common translation targets presented in the picker.
  public static let commonTargets: [TranslationTarget] = [
    TranslationTarget(bcp47: "en-US", shortName: "English (US)", displayName: "English (US)"),
    TranslationTarget(bcp47: "en-GB", shortName: "English (UK)", displayName: "English (UK)"),
    TranslationTarget(bcp47: "es", shortName: "Spanish", displayName: "Spanish"),
    TranslationTarget(bcp47: "fr", shortName: "French", displayName: "French"),
    TranslationTarget(bcp47: "de", shortName: "German", displayName: "German"),
    TranslationTarget(bcp47: "it", shortName: "Italian", displayName: "Italian"),
    TranslationTarget(
      bcp47: "pt-BR", shortName: "Portuguese (BR)", displayName: "Portuguese (Brazil)"),
    TranslationTarget(
      bcp47: "pt-PT", shortName: "Portuguese (PT)", displayName: "Portuguese (Portugal)"),
    TranslationTarget(bcp47: "ja", shortName: "Japanese", displayName: "Japanese"),
    TranslationTarget(bcp47: "ko", shortName: "Korean", displayName: "Korean"),
    TranslationTarget(
      bcp47: "zh-Hans", shortName: "Chinese (Simp.)", displayName: "Chinese (Simplified)"),
    TranslationTarget(
      bcp47: "zh-Hant", shortName: "Chinese (Trad.)", displayName: "Chinese (Traditional)"),
    TranslationTarget(bcp47: "hi", shortName: "Hindi", displayName: "Hindi"),
    TranslationTarget(bcp47: "ar", shortName: "Arabic", displayName: "Arabic"),
    TranslationTarget(bcp47: "nl", shortName: "Dutch", displayName: "Dutch"),
    TranslationTarget(bcp47: "pl", shortName: "Polish", displayName: "Polish"),
    TranslationTarget(bcp47: "ru", shortName: "Russian", displayName: "Russian"),
    TranslationTarget(bcp47: "sv", shortName: "Swedish", displayName: "Swedish"),
    TranslationTarget(bcp47: "da", shortName: "Danish", displayName: "Danish"),
    TranslationTarget(bcp47: "nb", shortName: "Norwegian", displayName: "Norwegian"),
    TranslationTarget(bcp47: "fi", shortName: "Finnish", displayName: "Finnish"),
    TranslationTarget(bcp47: "tr", shortName: "Turkish", displayName: "Turkish"),
    TranslationTarget(bcp47: "uk", shortName: "Ukrainian", displayName: "Ukrainian"),
    TranslationTarget(bcp47: "vi", shortName: "Vietnamese", displayName: "Vietnamese"),
    TranslationTarget(bcp47: "th", shortName: "Thai", displayName: "Thai"),
    TranslationTarget(bcp47: "id", shortName: "Indonesian", displayName: "Indonesian"),
    TranslationTarget(bcp47: "cs", shortName: "Czech", displayName: "Czech"),
    TranslationTarget(bcp47: "ro", shortName: "Romanian", displayName: "Romanian"),
    TranslationTarget(bcp47: "hu", shortName: "Hungarian", displayName: "Hungarian"),
    TranslationTarget(bcp47: "el", shortName: "Greek", displayName: "Greek"),
    TranslationTarget(bcp47: "he", shortName: "Hebrew", displayName: "Hebrew"),
  ]

  // MARK: - Helpers

  private static func normalizeTag(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "_", with: "-")
    guard !trimmed.isEmpty else { return "" }
    let subtags = trimmed.split(separator: "-", omittingEmptySubsequences: false)
    return subtags.enumerated().map { index, subtag in
      let str = String(subtag)
      if index == 0 {
        return str.lowercased()
      } else if str.count == 4 {
        return str.prefix(1).uppercased() + str.dropFirst().lowercased()
      } else if str.count == 2, str.allSatisfy({ $0.isASCII && $0.isLetter }) {
        return str.uppercased()
      } else {
        return str.lowercased()
      }
    }.joined(separator: "-")
  }

  private struct ParsedTag {
    let language: String
    let script: String?
    let region: String?

    var effectiveScript: String? {
      if let script { return script }
      guard language == "zh" else { return nil }
      switch region {
      case "cn", "sg": return "hans"
      case "tw", "hk", "mo": return "hant"
      default: return nil
      }
    }
  }

  private static func parseTag(_ raw: String) -> ParsedTag {
    let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "_", with: "-")
      .split(separator: "-", omittingEmptySubsequences: true)
      .map(String.init)
    guard let first = parts.first else {
      return ParsedTag(language: "", script: nil, region: nil)
    }
    var language = first.lowercased()
    if language == "iw" { language = "he" }
    if language == "in" { language = "id" }
    if language == "ji" { language = "yi" }
    if language == "no" { language = "nb" }
    var script: String?
    var region: String?
    for subtag in parts.dropFirst() {
      if subtag.count == 4, subtag.allSatisfy({ $0.isASCII && $0.isLetter }), script == nil {
        script = subtag.lowercased()
      } else if (subtag.count == 2 && subtag.allSatisfy({ $0.isASCII && $0.isLetter }))
        || (subtag.count == 3 && subtag.allSatisfy({ $0.isASCII && $0.isNumber })),
        region == nil
      {
        region = subtag.lowercased()
      }
    }
    return ParsedTag(language: language, script: script, region: region)
  }
}
