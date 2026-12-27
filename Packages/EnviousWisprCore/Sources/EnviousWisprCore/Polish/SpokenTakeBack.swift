import Foundation

/// A dictation that takes words back ("lunch there, never mind, tacos") comes out far shorter when
/// it is edited right, so the checks on short answers would throw a good one away. This says when a
/// short answer is that edit and nothing else: the dictation with one stretch cut out, the stretch
/// that ends at a take-back phrase. So everything said after the phrase is in the answer, to the
/// end, and nothing in the answer was made up, moved or changed.
public enum SpokenTakeBack {
  private static let values: [String: Int] = [
    "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
    "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
    "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20,
    "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7,
    "eighth": 8, "ninth": 9, "tenth": 10, "eleventh": 11, "twelfth": 12,
  ]
  private static let scales = ["hundred": 100, "thousand": 1_000, "million": 1_000_000]
  private static let signs = [
    ("%", "percent"), ("$", "dollarsign"), ("£", "poundsign"), ("€", "eurosign"),
    ("₹", "rupeesign"), ("¥", "yensign"), ("+", "plus"), ("/", "slash"),
  ]
  /// Hesitations and articles, which an edit may drop or add.
  private static let ignored: Set = ["um", "uh", "oh", "a", "an", "the"]
  private static let negations: Set = ["not", "no", "never", "nothing", "nobody", "without"]

  public static func explains(_ answer: String, of dictation: String) -> Bool {
    explanationMatch(for: answer, in: dictation) != nil
  }

  /// Removes any retracted clause before a spoken take-back cue that `answer` confirms, leaving
  /// surviving emoji outside the retracted stretch intact for `EmojiRestorer`.
  public static func removingRetractedSpan(
    from dictation: String, explainedBy answer: String
  ) -> String {
    guard let match = explanationMatch(for: answer, in: dictation) else { return dictation }
    let prefix = dictation[..<match.cutStart]
    let suffix = dictation[match.cueEnd...]
    if prefix.isEmpty {
      let trimmed = suffix.drop { $0.isWhitespace || ",.;:".contains($0) }
      return String(trimmed)
    }
    if !prefix.last!.isWhitespace, let next = suffix.first, !next.isWhitespace {
      return String(prefix) + " " + String(suffix)
    }
    return String(prefix) + String(suffix)
  }

  private static func explanationMatch(
    for answer: String, in dictation: String
  ) -> (cutStart: String.Index, cueEnd: String.Index)? {
    let cue =
      #/(?i)\b(?:never ?mind|scratch that|no,? wait|wait,? no|make (?:that|it)|forget (?:that|it)|or rather|maybe better)\b|(?:^|[.!?,;:])\s*(?:actually|i mean|sorry)\b|(?:^|[.!?,;:])\s*no(?=[,.])/#
    let sentenceBreak = #/[.!?。！？](?:\s+|$)/#
    let answered = words(in: answer)
    for found in dictation.matches(of: cue) {
      let beforeSlice = dictation[..<found.range.lowerBound]
      let after = words(in: String(dictation[found.range.upperBound...]))
      let kept = answered.count - after.count
      guard !after.isEmpty, kept >= 0, Array(answered.suffix(after.count)) == after else {
        continue
      }

      // Split `beforeSlice` into sentences while retaining each sentence's end-of-punctuation index
      // and each emitted word's end index in the original substring.
      var sentenceEntries:
        [(words: [(word: String, end: String.Index)], endWithPunctuation: String.Index)] = []
      var cursor = beforeSlice.startIndex
      let breaks = beforeSlice.matches(of: sentenceBreak)
      for sep in breaks {
        let segment = beforeSlice[cursor..<sep.range.lowerBound]
        let parsed = wordsWithEndings(in: segment)
        if !parsed.isEmpty {
          let punctEnd =
            beforeSlice[sep.range.lowerBound..<sep.range.upperBound]
            .firstIndex(where: { !$0.isWhitespace })
            .map { beforeSlice.index(after: $0) } ?? sep.range.lowerBound
          sentenceEntries.append((parsed, punctEnd))
        }
        cursor = sep.range.upperBound
      }
      if cursor < beforeSlice.endIndex {
        let segment = beforeSlice[cursor..<beforeSlice.endIndex]
        let parsed = wordsWithEndings(in: segment)
        if !parsed.isEmpty {
          sentenceEntries.append((parsed, beforeSlice.endIndex))
        }
      }

      let takenEntry = sentenceEntries.popLast()
      let earlier = sentenceEntries.flatMap(\.words)
      let taken = takenEntry?.words ?? []
      let head = earlier + taken
      guard kept >= earlier.count, kept <= head.count,
        answered.prefix(kept).elementsEqual(head.prefix(kept).map(\.word))
      else { continue }

      let keepsNegationFree =
        kept == earlier.count
        || !head.dropFirst(kept).contains {
          negations.contains($0.word) || $0.word.hasSuffix("n't")
        }
      guard keepsNegationFree else { continue }

      let cutStart: String.Index =
        if kept == 0 {
          dictation.startIndex
        } else if kept == earlier.count {
          sentenceEntries.last?.endWithPunctuation ?? head[kept - 1].end
        } else {
          head[kept - 1].end
        }
      return (cutStart, found.range.upperBound)
    }
    return nil
  }

  /// Tokenizes `segment` into whitespace chunks while folding numbers cleanly across adjacent
  /// chunks so each normalized word records the original `String.Index` right after the token
  /// that completed it. Produces the exact same word list as `words(in:)`.
  private static func wordsWithEndings(
    in segment: Substring
  ) -> [(word: String, end: String.Index)] {
    var result: [(word: String, end: String.Index)] = []
    var number = Number()
    var numberEnd: String.Index? = nil
    var index = segment.startIndex

    while index < segment.endIndex {
      if segment[index].isWhitespace {
        index = segment.index(after: index)
        continue
      }
      let start = index
      while index < segment.endIndex, !segment[index].isWhitespace {
        index = segment.index(after: index)
      }
      let chunk = segment[start..<index]
      for word in rawTokens(in: String(chunk)) where !ignored.contains(word) {
        if let value = values[word] ?? Int(word.replacing(#/(\d)(?:st|nd|rd|th)$/#) { $0.1 }) {
          number.add(value)
          numberEnd = index
        } else if let scale = scales[word], !number.isEmpty {
          number.scale(by: scale)
          numberEnd = index
        } else {
          if let digits = number.take(), let nEnd = numberEnd {
            result.append((digits, nEnd))
            numberEnd = nil
          }
          result.append((word, index))
        }
      }
    }
    if let digits = number.take(), let nEnd = numberEnd {
      result.append((digits, nEnd))
    }
    return result
  }

  /// Splits `text` cleanly into normalized raw tokens (matching `words(in:)`).
  private static func rawTokens(in text: String) -> [String] {
    var written = text.lowercased().replacingOccurrences(of: "’", with: "'")
    // Signs that change what a number means are words: "-5" is not "5", nor "1/2" "12".
    written = written.replacing(#/(^|[^\p{L}\p{N}])[-−](?=[$£€₹¥]?\.?\p{N})/#) { "\($0.1) minus " }
    written = written.replacing(#/(^|[^\p{N}])\.(\p{N})/#) { "\($0.1) 0.\($0.2)" }
    for (sign, word) in signs {
      written = written.replacingOccurrences(of: sign, with: " \(word) ")
    }
    return
      written
      .replacing(#/(\d),(\d{3})/#) { "\($0.1)\($0.2)" }
      // "1.50" is one number, not "1" and "50".
      .matches(of: #/\p{N}+\.\p{N}+|[\p{L}\p{M}\p{N}]+(?:'[\p{L}\p{M}\p{N}]+)*/#)
      .map { String($0.output) }
  }

  /// The words, lowercased, with every number in digits: "three thousand five hundred", "3,500"
  /// and "3500" read the same, and so do "eight fifty" and "8:50".
  private static func words(in text: String) -> [String] {
    let spoken = rawTokens(in: text).filter { !ignored.contains($0) }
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
