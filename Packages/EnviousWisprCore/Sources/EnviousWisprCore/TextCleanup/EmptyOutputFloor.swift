import Foundation

/// Lexical-content classification and empty-output recovery floor (`decision.macos.empty-floor-no-fillers`).
///
/// Delegates to `FillerRemoval` so there is one filler authority. Raw ASR fallback strips fillers
/// first so bare fillers ("um uh", "hmm") never paste and instead route cleanly to `.nothingHeard`.
public enum EmptyOutputFloor: Sendable {
  /// `true` only when `language` is non-empty after trimming and does not map to a known ISO base
  /// code, so `nil` / empty identifiers never accidentally enable `allLanguageProtectedTokens`.
  public static func isExplicitUnmappedLanguage(_ language: String?) -> Bool {
    guard let trimmed = language?.trimmingCharacters(in: .whitespacesAndNewlines),
      !trimmed.isEmpty
    else { return false }
    return LanguageNormalizer.baseCode(trimmed) == nil
  }

  /// `true` iff removing fillers from `text` leaves at least one alphanumeric scalar.
  public static func hasLexicalContentAfterRemovingFillers(
    _ text: String,
    language: String?,
    englishVetoed: Bool = false
  ) -> Bool {
    let stripped = FillerRemoval.removingFillers(
      from: text,
      language: language,
      englishVetoed: englishVetoed
    )
    return stripped.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
  }

  /// Recovers the first non-empty output in priority order:
  /// 1. `candidate` verbatim if it contains non-whitespace characters.
  /// 2. Trimmed `deterministicFallback` if non-empty.
  /// 3. Trimmed `rawASR` if it still has lexical content after filler removal.
  /// 4. `""` so the session routes cleanly to `.nothingHeard`.
  public static func recover(
    candidate: String,
    deterministicFallback: String,
    rawASR: String,
    language: String?,
    englishVetoed: Bool = false
  ) -> String {
    if !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return candidate
    }
    let deterministicFloor = deterministicFallback.trimmingCharacters(in: .whitespacesAndNewlines)
    if !deterministicFloor.isEmpty {
      return deterministicFloor
    }
    if hasLexicalContentAfterRemovingFillers(
      rawASR,
      language: language,
      englishVetoed: englishVetoed
    ) {
      return rawASR.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return ""
  }
}
