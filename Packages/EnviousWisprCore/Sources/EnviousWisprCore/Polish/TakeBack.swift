import Foundation

/// A dictation that takes words back ("lunch there, never mind, tacos") comes out far shorter when
/// it is edited right, so the checks on short answers would throw a good one away. This says when a
/// short answer is that edit, and not one that was cut off or made up.
public enum TakeBack {
  /// Longer dictations keep most of their words when edited, so a short answer is not trusted.
  private static let longest = 40

  private static let values: [String: Int] = [
    "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
    "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
    "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20,
    "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7,
    "eighth": 8, "ninth": 9, "tenth": 10, "eleventh": 11, "twelfth": 12,
  ]
  private static let scales = ["hundred": 100, "thousand": 1_000, "million": 1_000_000]
  /// Hesitations, which an edit drops.
  private static let fillers: Set = ["um", "uh", "oh", "no", "wait"]

  public static func explains(_ answer: String, of dictation: String) -> Bool {
    // A finished answer ends its sentence. One that was cut off does not.
    let closers = CharacterSet(charactersIn: "\"'”’)]").union(.whitespacesAndNewlines)
    guard let end = answer.trimmingCharacters(in: closers).last, ".!?。！？".contains(end),
      words(in: dictation).count <= longest
    else { return false }
    let sentences = dictation.matches(of: #/[^.!?。！？]+(?:[.!?。！？](?!\s|$)[^.!?。！？]*)*/#)
      .map { String($0.output) }
    let cue =
      #/(?i)\b(?:never ?mind|scratch that|no,? wait|wait,? no|make (?:that|it)|forget (?:that|it)|or rather|maybe better|actually|i mean|sorry)\b|[,;] no(?:,? wait)?\b|^no(?:,? wait)?\b/#
    guard let index = sentences.lastIndex(where: { $0.contains(cue) }),
      let found = sentences[index].ranges(of: cue).last
    else { return false }
    let answered = words(in: answer)
    let answeredSet = Set(answered)
    // Nothing made up: every word was said, but for an article.
    let said = Set(words(in: dictation))
    let articles: Set = ["a", "an", "the"]
    guard answered.allSatisfy({ said.contains($0) || articles.contains($0) }) else { return false }
    // A cue that opens its sentence takes back the sentence before it. Every earlier sentence is
    // something else the person said, and stays.
    let opens = words(in: String(sentences[index][..<found.lowerBound]))
      .allSatisfy(fillers.contains)
    let earlier = sentences.prefix(max(opens ? index - 1 : index, 0))
    guard earlier.allSatisfy({ words(in: $0).allSatisfy(answeredSet.contains) }) else {
      return false
    }
    // What replaced the words taken back is all still there, in its order: a lost "not" or a
    // number that changed is not this edit.
    var after = words(in: String(sentences[index][found.upperBound...]))
    for sentence in sentences.dropFirst(index + 1) { after += words(in: sentence) }
    after.removeAll(where: fillers.contains)
    guard !after.isEmpty else { return false }
    var rest = answered[...]
    return after.allSatisfy { word in
      guard let at = rest.firstIndex(of: word) else { return false }
      rest = rest[(at + 1)...]
      return true
    }
  }

  /// The words, lowercased, with every number in digits: "three thousand five hundred", "3,500"
  /// and "3500" read the same, and so do "eight fifty" and "8:50".
  private static func words(in text: String) -> [String] {
    let spoken = text.lowercased()
      .replacingOccurrences(of: "’", with: "'")
      .replacing(#/(\d),(\d{3})/#) { "\($0.1)\($0.2)" }
      .matches(of: #/[\p{L}\p{M}\p{N}]+(?:'[\p{L}\p{M}\p{N}]+)*/#)
      .map { String($0.output) }
    var words: [String] = []
    var number = Number()
    for word in spoken {
      if let value = values[word] ?? Int(word.replacing(#/(\d)(?:st|nd|rd|th)$/#) { $0.1 }) {
        number.add(value)
      } else if let scale = scales[word], !number.isEmpty {
        number.scale(by: scale)
      } else {
        if let digits = number.take() { words.append(digits) }
        words.append(word)
      }
    }
    if let digits = number.take() { words.append(digits) }
    return words
  }

  /// A number as it is being said. Without "hundred" or "thousand", its parts stand side by side,
  /// as in a code or a time.
  private struct Number {
    private var parts: [Int] = []
    private var total = 0
    private var isScaled = false

    var isEmpty: Bool { parts.isEmpty && !isScaled }

    mutating func add(_ value: Int) {
      // "twenty" and then "one" are one part.
      if value > 0, value < 10, let last = parts.last, last >= 20, last % 10 == 0 {
        parts[parts.count - 1] = last + value
      } else {
        parts.append(value)
      }
    }

    mutating func scale(by scale: Int) {
      let said = parts.reduce(0, +)
      parts = []
      isScaled = true
      if scale == 100 {
        parts = [said * scale]
      } else {
        total += max(said, 1) * scale
      }
    }

    mutating func take() -> String? {
      defer { self = Number() }
      if isEmpty { return nil }
      if isScaled { return String(total + parts.reduce(0, +)) }
      return parts.map(String.init).joined()
    }
  }
}
