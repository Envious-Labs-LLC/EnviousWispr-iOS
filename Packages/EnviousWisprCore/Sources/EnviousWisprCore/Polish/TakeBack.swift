import Foundation

/// A dictation that takes words back ("lunch there, never mind, tacos") comes out far shorter when
/// it is edited right, so the checks on short answers would throw a good one away. This says when a
/// short answer is that edit, and not one that was cut off or made up.
public enum TakeBack {
  /// Longer dictations keep most of their words when edited, so a short answer is not trusted.
  private static let longest = 40

  private static let numbers: Set<String> = [
    "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
    "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen",
    "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
    "hundred", "thousand", "million", "billion", "first", "second", "third", "fourth", "fifth",
    "sixth", "seventh", "eighth", "ninth", "tenth", "eleventh", "twelfth",
  ]

  public static func explains(_ answer: String, of dictation: String) -> Bool {
    // A finished answer ends its sentence. One that was cut off does not.
    let closers = CharacterSet(charactersIn: "\"'”’)]").union(.whitespacesAndNewlines)
    guard let end = answer.trimmingCharacters(in: closers).last, ".!?。！？".contains(end),
      words(in: dictation).count <= longest,
      let cue = dictation.ranges(
        of: #/(?i)\b(?:never ?mind|scratch that|no,? wait|wait,? no|make (?:that|it)|forget (?:that|it)|or rather|actually|i mean|sorry)\b|[,.;] no\b/#
      ).last
    else { return false }
    let said = Set(words(in: dictation))
    let answered = words(in: answer)
    let inDigits = answered.contains(where: hasDigit)
    let saidNumber = said.contains { numbers.contains($0) || hasDigit($0) }
    // Nothing made up: every word was said, but for an article or a number now in digits.
    let articles: Set = ["a", "an", "the"]
    guard
      answered.allSatisfy({
        said.contains($0) || articles.contains($0) || (saidNumber && hasDigit($0))
      })
    else { return false }
    // What replaced the words taken back is still there, to its last word.
    let after = words(in: String(dictation[cue.upperBound...])).filter { $0 != "um" && $0 != "uh" }
    let kept = Set(answered)
    func isKept(_ word: String) -> Bool {
      kept.contains(word) || (inDigits && numbers.contains(word))
    }
    guard let last = after.last, isKept(last) else { return false }
    return after.count(where: isKept) * 4 >= after.count * 3
  }

  private static func hasDigit(_ word: String) -> Bool { word.contains(where: \.isNumber) }

  private static func words(in text: String) -> [String] {
    text.lowercased()
      .replacingOccurrences(of: "’", with: "'")
      .matches(of: #/[\p{L}\p{M}\p{N}]+(?:'[\p{L}\p{M}\p{N}]+)*/#)
      .map { String($0.output) }
  }
}
