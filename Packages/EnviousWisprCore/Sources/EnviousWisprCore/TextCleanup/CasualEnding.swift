import Foundation

/// Casual mode: leaves off the period at the end of a dictation while keeping question marks,
/// exclamation marks, ellipses, abbreviations, non-English digit ordinals, closing quotes/brackets,
/// and any final period explicitly spoken via a punctuation command.
public enum CasualEnding {
  public struct Result: Sendable, Equatable {
    public let text: String
    public let leftOffMark: Character?

    public init(text: String, leftOffMark: Character?) {
      self.text = text
      self.leftOffMark = leftOffMark
    }
  }

  static let fullStops: Set<Character> = [".", "\u{3002}", "\u{0964}"]

  private static let dottedAbbreviation = try! NSRegularExpression(
    pattern: #"^(?:\p{L}{1,2}\.){2,}$"#)

  private static let leadingOpeners: Set<Character> = ["(", "[", "\"", "'", "\u{201C}", "\u{2018}"]

  public static func applying(
    _ text: String, language: String?, spokenFinalFullStop: Bool, isOn: Bool = true
  ) -> Result {
    guard isOn, !spokenFinalFullStop,
      let lastIndex = text.lastIndex(where: { !$0.isWhitespace }),
      fullStops.contains(text[lastIndex])
    else { return Result(text: text, leftOffMark: nil) }

    let before = text[..<lastIndex]
    let mark = text[lastIndex]
    if before.last == "." { return Result(text: text, leftOffMark: nil) }
    if mark == "." {
      if let previous = before.last, previous.isNumber,
        LanguageNormalizer.baseCode(language) != "en"
      {
        return Result(text: text, leftOffMark: nil)
      }
      if isDottedAbbreviation(finalWord(of: text[...lastIndex])) {
        return Result(text: text, leftOffMark: nil)
      }
    }

    let remaining = String(before) + String(text[text.index(after: lastIndex)...])
    guard remaining.contains(where: { !$0.isWhitespace }) else {
      return Result(text: text, leftOffMark: nil)
    }
    return Result(text: remaining, leftOffMark: mark)
  }

  public static func removingFinalFullStop(
    _ text: String, language: String?, spokenFinalFullStop: Bool
  ) -> String {
    applying(text, language: language, spokenFinalFullStop: spokenFinalFullStop).text
  }

  private static func finalWord(of text: Substring) -> Substring {
    let start =
      text.lastIndex(where: \.isWhitespace).map { text.index(after: $0) } ?? text.startIndex
    var word = text[start...]
    while let first = word.first, leadingOpeners.contains(first) { word = word.dropFirst() }
    return word
  }

  private static func isDottedAbbreviation(_ word: Substring) -> Bool {
    let candidate = String(word)
    let range = NSRange(candidate.startIndex..., in: candidate)
    return dottedAbbreviation.firstMatch(in: candidate, range: range) != nil
  }
}

/// What Casual mode left off the end of one dictation (`nil` when Casual mode is off;
/// `leftOffMark == nil` when Casual was on but kept/had no trailing period).
public struct CasualDelivery: Sendable, Equatable {
  public let leftOffMark: Character?

  public init(leftOffMark: Character?) {
    self.leftOffMark = leftOffMark
  }
}
