import Foundation

/// The one place that decides how dictated words join the text already at the cursor: a capital
/// that would stand in the middle of a sentence, a word said twice at the joint, two full stops
/// touching. Spacing is `InsertionSpacing`'s and names are `NearbyWriting`'s.
///
/// The rules and their order are the Mac's (`CursorInsertionRepair.swift`); the Android app's word
/// list and model stand in for Apple's spell checker and name detector. Every doubt leaves the
/// words as dictated.
public enum CursorJoint {
  /// From which keep-probability on the capital stays. Much stricter than Android's, which also
  /// has a list that says which words are names as well; chosen on made-up sentences.
  static let keepCapitalFrom = 0.02

  private static let marksThatGoOn: Set<Character> = [",", ";", ":", "-", "\u{2013}", "\u{2014}"]
  private static let dashes: Set<Character> = ["-", "\u{2013}", "\u{2014}"]
  private static let joiners: Set<Character> = [
    "'", "\u{2019}", "-", "\u{2010}", "\u{2011}", "_",
  ]

  /// `before` is nil where iOS did not report it, and then nothing changes. `spellings` are the
  /// words written the person's way, which keep their capital. `language` is the one dictated,
  /// as "en"; capitals are only decided for English. `keepStart` and `keepEnd` protect the edges
  /// of a saved snippet from lowercasing, first-word deduplication, and touching-full-stop removal.
  public static func text(
    _ words: String, before: String?, after: String, spellings: [String], language: String?,
    keepStart: Bool = false, keepEnd: Bool = false
  ) -> String {
    guard let before, let anchor = anchor(of: before), !isInsideWord(before, after) else {
      return words
    }
    var words = words
    if !keepStart {
      if language == "en", continues(before, anchor: anchor),
        mayLower(words, before: before, spellings: spellings), let first = words.first
      {
        words = first.lowercased() + words.dropFirst()
      }
      if let left = completeLastWord(of: before), let shorter = dropping(left, from: words) {
        words = shorter
      }
    }
    // Only where ours would touch a full stop that is already there.
    if !keepEnd, after.first == ".", words.last == "." { words.removeLast() }
    return words
  }

  // MARK: - The text before the cursor

  /// The last character before the cursor on its line that is not a space.
  private static func anchor(of before: String) -> Character? {
    guard let last = before.last(where: { !$0.isWhitespace || $0.isNewline }), !last.isNewline
    else { return nil }
    return last
  }

  /// Whether the sentence is still open where the cursor stands.
  private static func continues(_ before: String, anchor: Character) -> Bool {
    guard anchor.isLetter || anchor.isNumber || marksThatGoOn.contains(anchor) else {
      return false
    }
    // A dash that starts its line opens a list item, as "- " does.
    guard dashes.contains(anchor), let dash = before.lastIndex(of: anchor) else { return true }
    let opening = before[..<dash].last { $0 != " " && $0 != "\t" }
    return !(opening?.isNewline ?? true)
  }

  /// The cursor is inside a word, where any change would be a guess.
  private static func isInsideWord(_ before: String, _ after: String) -> Bool {
    func joins(_ character: Character?, _ beyond: Character?) -> Bool {
      guard let character else { return false }
      if character.isLetter || character.isNumber { return true }
      guard joiners.contains(character), let beyond else { return false }
      return beyond.isLetter || beyond.isNumber
    }
    return joins(before.last, before.dropLast().last) && joins(after.first, after.dropFirst().first)
  }

  // MARK: - The capital

  private static func mayLower(_ words: String, before: String, spellings: [String]) -> Bool {
    let first = words.prefix { !$0.isWhitespace }
    let bare = first.trimmingCharacters(in: CharacterSet(charactersIn: ".!?,;:"))
    // GitHub, USA, iPhone, V2.
    guard bare.first?.isUppercase == true, !bare.dropFirst().contains(where: \.isUppercase),
      !bare.contains(where: \.isNumber),
      !spellings.contains(where: { starts(words, withWhole: $0) })
    else { return false }
    let word = bare.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
    let parts = word.split { $0 == "'" || $0 == "-" }.map(String.init)
    // "I", "I'm", days and months.
    guard let head = parts.first, head != "i",
      !TextCleanup.englishCalendarWords.contains(word),
      !TextCleanup.englishCalendarWords.contains(head),
      // A name, a foreign word: whatever is not an ordinary word in small letters.
      let ordinary = OrdinaryEnglishWords.shared,
      ordinary.contains(word)
        || (parts.count > 1 && parts.allSatisfy { $0.count == 1 || ordinary.contains($0) }),
      // A word that is also a name is told by the words around it.
      let model = CapitalModel.shared
    else { return false }
    return model.keepProbability(left: before, words: words) < keepCapitalFrom
  }

  /// "The Who are" starts with "The Who"; "Storefront" does not start with "Store".
  private static func starts(_ words: String, withWhole spelling: String) -> Bool {
    guard !spelling.isEmpty, words.hasPrefix(spelling) else { return false }
    let next = words.dropFirst(spelling.count).first
    return next.map { !$0.isLetter && !$0.isNumber } ?? true
  }

  // MARK: - A word said twice

  /// The word just before the cursor, on the same line, when all of it is in `before`: iOS reports
  /// only a window, and the end of a longer word must not be taken for a word.
  private static func completeLastWord(of before: String) -> String? {
    let trimmed = before.reversed().drop { $0.isWhitespace && !$0.isNewline }
    let word = trimmed.prefix { $0.isLetter || $0.isNumber || joiners.contains($0) }
    guard word.count < trimmed.count else { return nil }
    let text = String(word.reversed())
    return isWhole(text) ? text : nil
  }

  /// Joining marks belong inside a word only.
  private static func isWhole(_ word: String) -> Bool {
    guard let first = word.first, let last = word.last else { return false }
    return (first.isLetter || first.isNumber) && (last.isLetter || last.isNumber)
  }

  /// `words` without their first word where it is `left` again and more follows on the same line.
  private static func dropping(_ left: String, from words: String) -> String? {
    let first = String(
      words.prefix { $0.isLetter || $0.isNumber || joiners.contains($0) })
    func plain(_ word: String) -> String {
      word.replacingOccurrences(of: "\u{2019}", with: "'").lowercased()
    }
    guard isWhole(first), plain(first) == plain(left) else { return nil }
    var rest = words.dropFirst(first.count)
    guard let space = rest.first, space.isWhitespace, !space.isNewline else { return nil }
    rest = rest.drop { $0.isWhitespace && !$0.isNewline }
    guard rest.first?.isNewline == false,
      rest.contains(where: { $0.isLetter || $0.isNumber })
    else { return nil }
    return String(rest)
  }
}
