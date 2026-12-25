import Foundation

/// The person's own words, as the app hands them over (`TypingKeyboardView.ownWords`): names
/// and other words the dictionary doesn't know are kept as typed, spelled their way
/// ("github" -> "GitHub"), completed in the strip and read by Swipe typing.
@MainActor
extension AutocorrectEngine {
  /// Each term, and each word of a phrase.
  static func vocabularyWords(_ terms: [String]) -> [String] {
    terms.flatMap { term in
      [term] + (term.contains(" ") ? term.split(separator: " ").map(String.init) : [])
    }
  }

  /// The own word `token` spells, whatever its capitals; nil when it isn't one.
  func vocabularyTerm(for token: String) -> String? {
    Self.vocabularyWords(vocabulary).first { $0.caseInsensitiveCompare(token) == .orderedSame }
  }

  /// Whether `word` is one of them spelled exactly so, capitals and all: it keeps them anywhere
  /// in a sentence, as it was added.
  func isVocabularySpelling(_ word: String) -> Bool {
    Self.vocabularyWords(vocabulary).contains(word)
  }

  /// What space puts in for `token`, an own word: its spelling, with a capital typed first
  /// ("github" -> "GitHub", "Kubectl" stays); nil when that is what was typed.
  static func vocabularySpelling(of token: String, as term: String) -> String? {
    let spelled = matchCase(of: token, onto: term)
    return spelled == token ? nil : spelled
  }

  /// The first own word that starts with `token` (two letters or more) and is longer, cased as
  /// `token` starts.
  func vocabularyCompletion(for token: String) -> String? {
    guard token.count >= 2 else { return nil }
    let lower = token.lowercased()
    return vocabulary.first { $0.count > token.count && $0.lowercased().hasPrefix(lower) }
      .map { Self.matchCase(of: token, onto: $0) }
  }
}
