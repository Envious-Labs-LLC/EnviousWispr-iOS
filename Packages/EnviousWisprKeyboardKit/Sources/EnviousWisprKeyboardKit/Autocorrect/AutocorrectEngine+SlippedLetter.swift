import UIKit

/// A letter of the bottom row that hit the space bar just before or after the real space. The two
/// spaces read as the double-space shortcut, so "grab coffee" became "grab. Offee".
@MainActor
extension AutocorrectEngine {
  /// The word meant by `token`, typed after a space and a tap on the space bar at `space`: "offee"
  /// after "grab" is "coffee". Nil to keep the period.
  func restoringFirstLetter(to token: String, space: CGPoint, previous: String?) -> String? {
    guard let decoder, let keys = decoderKeys, let taps = decoderTaps, !isKept(token) else {
      return nil
    }
    let typed = token.lowercased()
    let isWord = knowsAsTyped(typed)
    guard
      let word = decoder.restoring(
        .first, at: space, to: typed, taps: taps, previous: previous, typedIsValid: isWord,
        keys: keys), mayOffer(word, after: previous),
      !isWord || isPair(previous, word)
    else { return nil }
    return cased(word, typed: typed)
  }

  /// Whether `word` commonly follows `previous`. A sentence can start with a word of its own
  /// ("It hurts. Ant"), so only such a pair takes the period away: "call back", "we can't". The
  /// model has no pairs with a contraction.
  private func isPair(_ previous: String?, _ word: String) -> Bool {
    guard let previous else { return false }
    return decoder?.model.hasPair(previous, word) == true
      || word.contains("'") && Self.pronouns.contains(previous)
  }

  /// The word meant by `typed` when the space after it was its last letter: "agai" is "again".
  /// Nil when `typed` is a word of its own, or reads as well without the letter.
  func restoringLastLetter(
    to typed: String, taps: [CGPoint], space: CGPoint, previous: String?
  ) -> String? {
    guard let decoder, let keys = decoderKeys, !isKept(typed), !knowsAsTyped(typed),
      let word = decoder.restoring(
        .last, at: space, to: typed, taps: taps, previous: previous, typedIsValid: false,
        keys: keys), mayOffer(word, after: previous)
    else { return nil }
    return cased(word, typed: typed)
  }

  /// A word that stays as typed: kept after a correction, shorthand, or one of yours.
  private func isKept(_ word: String) -> Bool {
    let lower = word.lowercased()
    return suppressedInSession.contains(lower) || Self.shorthandAllowlist.contains(lower)
      || lexiconTerms.contains { $0.lowercased() == lower } || vocabularyTerm(for: word) != nil
  }
}
