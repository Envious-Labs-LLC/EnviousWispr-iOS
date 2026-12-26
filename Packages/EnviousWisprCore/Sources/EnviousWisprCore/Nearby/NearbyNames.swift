import Foundation

/// The names already written around the cursor, so that dictated words spell them the same way.
/// What is read lives only as long as the call: it is never saved, logged or sent.
enum NearbyNames {
  /// The nearest ones count; a long box does not make a long list.
  private static let most = 30
  private static let shortest = 3

  private static let calendarWords: Set<String> = [
    "january", "february", "march", "april", "may", "june", "july", "august", "september",
    "october", "november", "december", "monday", "tuesday", "wednesday", "thursday", "friday",
    "saturday", "sunday",
  ]

  /// `parts` in the order of their nearness to the cursor; each is read from its end.
  static func pick(from parts: [String], ordinaryWords: OrdinaryEnglishWords?) -> [String] {
    // Without the list there is no telling a name from a word that starts a sentence.
    guard let ordinaryWords else { return [] }
    var names: [String] = []
    var seen: Set<String> = []
    for part in parts {
      for chunk in part.split(whereSeparator: \.isWhitespace).reversed() {
        // Addresses and links are not names.
        if chunk.contains("@") || chunk.contains("://") || chunk.contains("www.") { continue }
        let words = chunk.split { !($0.isLetter || $0.isNumber || "'’".contains($0)) }
        for word in words.reversed() {
          guard let name = name(String(word), ordinaryWords),
            seen.insert(name.lowercased()).inserted
          else { continue }
          names.append(name)
          if names.count == most { return names }
        }
      }
    }
    return names
  }

  private static func name(_ word: String, _ ordinaryWords: OrdinaryEnglishWords) -> String? {
    var word = word.trimmingCharacters(in: CharacterSet(charactersIn: "'’"))
    for possessive in ["'s", "’s"] where word.hasSuffix(possessive) {
      word = String(word.dropLast(possessive.count))
    }
    guard word.count >= shortest, let first = word.first, first.isLetter,
      word.contains(where: \.isLowercase), word.contains(where: \.isUppercase)
    else { return nil }
    let lower = word.lowercased()
    guard !calendarWords.contains(lower) else { return nil }
    // A capital inside the word, as in PostHog, is how its owner writes it.
    if word.dropFirst().contains(where: \.isUppercase) { return word }
    return ordinaryWords.contains(lower) ? nil : word
  }
}
