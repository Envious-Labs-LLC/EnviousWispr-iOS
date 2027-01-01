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

  /// `leftUnfinished` asks for more: that what was taken back broke off, "call the, never mind". A
  /// finished "Is it open? Never mind, I see the sign." may take nothing back.
  public static func explains(
    _ answer: String, of dictation: String, leftUnfinished: Bool = false
  ) -> Bool {
    deletedRange(explaining: answer, of: dictation, leftUnfinished: leftUnfinished) != nil
  }

  /// Returns the validated range of `dictation` that `answer` took back, or `nil` when `answer`
  /// is not explained as a take-back cut of `dictation`.
  public static func deletedRange(
    explaining answer: String, of dictation: String, leftUnfinished: Bool = false
  ) -> Range<String.Index>? {
    let answered = words(in: answer)
    // Phrases that only take back, then words that do so after a pause: "actually" in the middle
    // of a clause is ordinary speech. No sentence ends on "the", so a "no" after it takes back too.
    // Where phrases run together, "no, wait", the longer one counts.
    let cue =
      #/(?i)\b(?:never ?mind|scratch that|no[,.]? wait|wait[,.]? no|make (?:that|it)|forget (?:that|it)|or,? (?:rather|sorry)|let me rephrase(?: that)?|let me (?:start over|say that again|try that again)(?=[.,:;!?])|maybe better)\b|(?:\b(?:the|an?|my|your|our|their)\s+|\bactually,? |(?:^|[.!?,;:])\s*)no(?![,.] wait\b)(?=[,.])|(?:^|[.!?,;:])\s*(?:actually(?!,? (?:never ?mind|no)\b)|i mean|sorry)\b/#
    for found in dictation.matches(of: cue) {
      let rawBefore = dictation[..<found.range.lowerBound]
      // "Actually, never mind": what leads into the phrase is part of it.
      let before: Substring
      if let leadIn = rawBefore.firstMatch(of: #/(?i)(?:\b(?:actually|no|wait|oh|um|uh)\W*)+$/#) {
        before = rawBefore[..<leadIn.range.lowerBound]
      } else {
        before = rawBefore
      }
      if leftUnfinished,
        before.firstMatch(of: #/(?i)\b(?:the|an?|my|your|our|their)\W*$/#) == nil,
        found.output.firstMatch(of: #/(?i)^(?:the|an?|my|your|our|their)\s/#) == nil
      {
        continue
      }
      let after = words(in: String(dictation[found.range.upperBound...]))
      let kept = answered.count - after.count
      guard !after.isEmpty, kept >= 0, Array(answered.suffix(after.count)) == after else {
        continue
      }
      // The cut reaches back no further than the sentence being taken back: every sentence
      // before it is something else the person said, and stays.
      var sentences: [(slice: Substring, words: [String])] =
        before
        .split(separator: #/[.!?。！？](?:\s+|$)/#)
        .compactMap { slice in
          let sliceWords = words(in: String(slice))
          return sliceWords.isEmpty ? nil : (slice, sliceWords)
        }
      // A cue that opens its sentence starts with the mark that ended the one it takes back.
      guard let taken = sentences.popLast() else {
        return dictation.startIndex..<found.range.upperBound
      }
      let earlier = sentences.flatMap(\.words)
      let head = earlier + taken.words
      guard kept >= earlier.count, kept <= head.count,
        answered.prefix(kept) == head.prefix(kept)
      else { continue }
      // Cutting part of a sentence must not cut its "not": that would turn it round.
      guard
        kept == earlier.count
          || !head.dropFirst(kept).contains(where: {
            negations.contains($0) || $0.hasSuffix("n't")
          })
      else { continue }
      let keptInTaken = kept - earlier.count
      let cutStart: String.Index
      if keptInTaken == 0 {
        cutStart = taken.slice.startIndex
      } else {
        cutStart = endOfKeptWords(in: taken.slice, count: keptInTaken)
      }
      return cutStart..<found.range.upperBound
    }
    return nil
  }

  private static func endOfKeptWords(in slice: Substring, count: Int) -> String.Index {
    let clausePunctuation: Set<Character> = [",", ";", ":"]
    var chunkRanges: [Range<String.Index>] = []
    var idx = slice.startIndex
    while idx < slice.endIndex {
      while idx < slice.endIndex, slice[idx].isWhitespace {
        idx = slice.index(after: idx)
      }
      guard idx < slice.endIndex else { break }
      let start = idx
      while idx < slice.endIndex, !slice[idx].isWhitespace {
        idx = slice.index(after: idx)
      }
      chunkRanges.append(start..<idx)
    }
    for (k, range) in chunkRanges.enumerated() {
      let current = words(in: String(slice[slice.startIndex..<range.upperBound]))
      if current.count >= count {
        var end = range.upperBound
        var hasClauseBoundary = slice[range].last.map(clausePunctuation.contains) == true
        var nextIndex = k + 1
        while nextIndex < chunkRanges.count {
          let nextRange = chunkRanges[nextIndex]
          let nextWords = words(in: String(slice[slice.startIndex..<nextRange.upperBound]))
          if nextWords.count == current.count, nextWords != current {
            end = nextRange.upperBound
            hasClauseBoundary = slice[nextRange].last.map(clausePunctuation.contains) == true
            nextIndex += 1
          } else if !hasClauseBoundary,
            nextWords == current,
            !slice[nextRange].contains(where: { $0.isLetter || $0.isNumber }),
            slice[nextRange].last.map(clausePunctuation.contains) == true
          {
            // Keep trailing emoji+clause-punctuation attached to the kept word (e.g. "team 🙏,"),
            // but stop once a clause boundary was already seen (e.g. "team, 👎").
            end = nextRange.upperBound
            hasClauseBoundary = true
            nextIndex += 1
          } else {
            break
          }
        }
        return end
      }
    }
    return slice.endIndex
  }

  /// The words, lowercased, with every number in digits: "three thousand five hundred", "3,500"
  /// and "3500" read the same, and so do "eight fifty" and "8:50".
  private static func words(in text: String) -> [String] {
    var written = text.lowercased().replacingOccurrences(of: "’", with: "'")
    // Signs that change what a number means are words: "-5" is not "5", nor "1/2" "12".
    written = written.replacing(#/(^|[^\p{L}\p{N}])[-−](?=[$£€₹¥]?\.?\p{N})/#) { "\($0.1) minus " }
    written = written.replacing(#/(^|[^\p{N}])\.(\p{N})/#) { "\($0.1) 0.\($0.2)" }
    for (sign, word) in signs {
      written = written.replacingOccurrences(of: sign, with: " \(word) ")
    }
    let spoken =
      written
      .replacing(#/(\d),(\d{3})/#) { "\($0.1)\($0.2)" }
      // "1.50" is one number, not "1" and "50".
      .matches(of: #/\p{N}+\.\p{N}+|[\p{L}\p{M}\p{N}]+(?:'[\p{L}\p{M}\p{N}]+)*/#)
      .map { String($0.output) }
      .filter { !ignored.contains($0) }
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
