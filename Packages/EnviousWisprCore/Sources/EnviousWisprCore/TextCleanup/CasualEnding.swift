import Foundation

/// Casual mode: leaves off the full stop at the very end of a dictation.
///
/// The sole owner of which final mark Casual mode removes. What is removed: the last non-whitespace
/// character, when it is a full stop (`.`, `。`, or `।`) and none of the exceptions below holds.
/// Everything else stays: `?` and `!`, commas, full stops inside the text, and a full stop that a
/// closing quote or bracket follows (`(see above.)`), because then the full stop is not the last
/// character.
///
/// Exceptions:
/// - an ellipsis (`...`, `…`);
/// - a protected dot token (`InverseTextNormalizer.isProtectedDotToken`: dotted initialisms like
///   `a.m.` / `U.S.`, single-capital initials like `J.`, abbreviations like `Inc.` / `Dr.`, and
///   digit ordinals outside English like `am 3.`);
/// - a full stop the user dictated (`spokenFinalFullStop`);
/// - a text that would be left blank.
public enum CasualEnding {

  /// The full stops Casual mode removes: Latin, CJK ideographic, Devanagari danda.
  static let fullStops: Set<Character> = [".", "\u{3002}", "\u{0964}"]

  public static func removingFinalFullStop(
    _ text: String,
    language: String?,
    spokenFinalFullStop: Bool
  ) -> String {
    guard !spokenFinalFullStop,
      let lastIndex = text.lastIndex(where: { !$0.isWhitespace }),
      fullStops.contains(text[lastIndex])
    else { return text }

    let before = text[..<lastIndex]
    let mark = text[lastIndex]
    // An ellipsis written as dots, or a dot run ending in another script's full stop.
    if before.last == "." { return text }
    if mark == "." {
      let token =
        before.last?.isWhitespace == true
        ? ""
        : String(before.reversed().prefix { !$0.isWhitespace }.reversed())
      if InverseTextNormalizer.isProtectedDotToken(
        token,
        digitIsOrdinal: LanguageNormalizer.baseCode(language) != "en",
        language: language ?? ""
      ) {
        return text
      }
    }

    let remaining = String(before) + String(text[text.index(after: lastIndex)...])
    guard remaining.contains(where: { !$0.isWhitespace }) else { return text }
    return remaining
  }
}
