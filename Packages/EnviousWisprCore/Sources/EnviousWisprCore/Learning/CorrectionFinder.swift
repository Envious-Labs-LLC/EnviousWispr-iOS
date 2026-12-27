import Foundation

/// A word the person changed after dictating it: what was typed, and what they made of it.
public struct Correction: Hashable, Sendable {
  public let heard: String
  public let right: String

  public init(heard: String, right: String) {
    self.heard = heard
    self.right = right
  }
}

/// Finds, in the text a field holds now, the dictated words the person has put right. Only fixes
/// of names and name-like words count: what sounds alike, and is no ordinary or calendar word.
public struct CorrectionFinder: Sendable {
  public struct Finding: Sendable {
    /// False when none of the dictation is in the text, which then says nothing about it.
    public let seesDictation: Bool
    public let corrections: [Correction]
  }

  private static let mostDictated = 150
  private static let mostRead = 250
  private static let mostInOneFix = 4

  private let dictated: [String]
  private let wordBefore: String?
  private let wordAfter: String?

  /// `before` and `after` are what stood around the dictation as it was typed.
  public init(dictated: String, before: String, after: String) {
    self.dictated = Array(Self.words(dictated).prefix(Self.mostDictated))
    wordBefore = Self.words(before).last
    wordAfter = Self.words(after).first
  }

  public func find(in reading: String) -> Finding {
    let written = Self.sentences(reading)
    let read = Array(written.flatMap { $0 }.suffix(Self.mostRead))
    guard !dictated.isEmpty, !read.isEmpty else {
      return Finding(seesDictation: false, corrections: [])
    }
    // Each side gets an end mark, so that a fixed first or last word has something on both sides.
    // A word that stood beside the dictation serves as the mark where it is still there.
    let start = wordBefore.flatMap { read.contains($0) ? $0 : nil }
    let end = wordAfter.flatMap { read.contains($0) ? $0 : nil }
    let ours = [start ?? ""] + dictated + [end ?? ""]
    let theirs = (start == nil ? [""] : []) + read + (end == nil ? [""] : [])
    let matches = Self.matches(ours, theirs)
    // Where each sentence starts in `theirs`: a fix never runs on into the next one.
    var starts: Set<Int> = []
    var place = (start == nil ? 1 : 0) + read.count - written.reduce(0) { $0 + $1.count }
    for sentence in written {
      starts.insert(place)
      place += sentence.count
    }
    var corrections: [Correction] = []
    for (left, right) in zip(matches, matches.dropFirst()) {
      let old = ours[(left.0 + 1)..<right.0]
      var new = theirs[(left.1 + 1)..<right.1]
      if let next = new.indices.dropFirst().first(where: starts.contains) { new = new[..<next] }
      guard (1...Self.mostInOneFix).contains(old.count),
        (1...Self.mostInOneFix).contains(new.count),
        // With nothing of the dictation left on either side, only all of it can be a fix.
        left.0 > 0 || right.0 < ours.count - 1 || old.count == dictated.count
      else { continue }
      corrections.append(
        Correction(heard: old.joined(separator: " "), right: new.joined(separator: " ")))
    }
    // The same word in another casing, as posthog made PostHog.
    for (ourIndex, theirIndex) in matches {
      let old = ours[ourIndex]
      let new = theirs[theirIndex]
      if old != new, new.dropFirst().contains(where: \.isUppercase) {
        corrections.append(Correction(heard: old, right: new))
      }
    }
    let seen = matches.contains { $0.0 > 0 && $0.0 < ours.count - 1 }
    return Finding(
      seesDictation: seen || !corrections.isEmpty,
      corrections: corrections.filter(Self.isWorthLearning))
  }

  /// The longest run of words both have, as pairs of places, the case aside.
  private static func matches(_ ours: [String], _ theirs: [String]) -> [(Int, Int)] {
    let a = ours.map { $0.lowercased() }
    let b = theirs.map { $0.lowercased() }
    let width = b.count + 1
    var length = [UInt16](repeating: 0, count: (a.count + 1) * width)
    for i in stride(from: a.count - 1, through: 0, by: -1) {
      for j in stride(from: b.count - 1, through: 0, by: -1) {
        length[i * width + j] =
          a[i] == b[j]
          ? length[(i + 1) * width + j + 1] + 1
          : max(length[(i + 1) * width + j], length[i * width + j + 1])
      }
    }
    var pairs: [(Int, Int)] = []
    var i = 0
    var j = 0
    while i < a.count, j < b.count {
      if a[i] == b[j] {
        pairs.append((i, j))
        i += 1
        j += 1
      } else if length[(i + 1) * width + j] >= length[i * width + j + 1] {
        i += 1
      } else {
        j += 1
      }
    }
    return pairs
  }

  /// The words of each sentence. A stop between two digits, as in 4.8, ends none.
  private static func sentences(_ text: String) -> [[String]] {
    var sentences: [String] = [""]
    var previous: Character?
    for character in text {
      if character.isWhitespace, let previous, character.isNewline || ".!?…".contains(previous) {
        sentences.append("")
      }
      sentences[sentences.count - 1].append(character)
      previous = character
    }
    return sentences.map(words).filter { !$0.isEmpty }
  }

  static func words(_ text: String) -> [String] {
    text.split { !($0.isLetter || $0.isNumber || "'’".contains($0)) }.compactMap { piece in
      var word = piece.trimmingCharacters(in: CharacterSet(charactersIn: "'’"))
      for possessive in ["'s", "’s"] where word.hasSuffix(possessive) {
        word = String(word.dropLast(possessive.count))
      }
      return word.isEmpty ? nil : word
    }
  }

  // MARK: - What is worth a place in the dictionary

  private static func isWorthLearning(_ correction: Correction) -> Bool {
    guard let ordinary = OrdinaryEnglishWords.shared else { return false }
    let heard = correction.heard.lowercased().split(separator: " ").map(String.init)
    let right = correction.right.split(separator: " ").map(String.init)
    let calendar = TextCleanup.englishCalendarWords
    guard !heard.contains(where: calendar.contains),
      // Every word of a longer name has its capital: "Priyanka too" is the sentence going on.
      right.count == 1 || right.allSatisfy({ $0.first?.isUppercase == true }),
      !right.contains(where: { calendar.contains($0.lowercased()) }),
      // A name: a capital inside, or a capital on a first name or a word that is not ordinary.
      right.contains(where: { word in
        word.dropFirst().contains(where: \.isUppercase)
          || (word.first?.isUppercase == true && word.count > 2
            && (!ordinary.contains(word)
              || InverseTextNormalizer.firstNames.contains(word.lowercased())))
      })
    else { return false }
    return !isDeletionOnly(correction.heard.lowercased(), correction.right.lowercased())
      && similarity(correction.heard, correction.right) >= 0.5
  }

  /// Two or more letters taken out and nothing put in: the person is deleting, not correcting.
  private static func isDeletionOnly(_ old: String, _ new: String) -> Bool {
    let old = old.filter(\.isLetter)
    let new = new.filter(\.isLetter)
    guard old.count - new.count >= 2 else { return false }
    var rest = new[...]
    for letter in old where letter == rest.first { rest = rest.dropFirst() }
    return rest.isEmpty
  }

  /// How alike two spellings are, by their letters or by how they sound.
  static func similarity(_ first: String, _ second: String) -> Double {
    func plain(_ text: String) -> String {
      text.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        .filter { $0.isLetter || $0.isNumber }
    }
    func sound(_ text: String) -> String {
      var text = plain(text)
      for (from, to) in [
        ("ph", "f"), ("ck", "k"), ("c", "k"), ("q", "k"), ("z", "s"), ("j", "g"), ("y", "i"),
        ("h", ""),
      ] {
        text = text.replacingOccurrences(of: from, with: to)
      }
      var out = ""
      for (place, letter) in text.enumerated() where place == 0 || !"aeiou".contains(letter) {
        if out.last != letter { out.append(letter) }
      }
      return out
    }
    func ratio(_ x: String, _ y: String) -> Double {
      let x = Array(x)
      let y = Array(y)
      guard !x.isEmpty, !y.isEmpty else { return 0 }
      var row = Array(0...y.count)
      for i in 1...x.count {
        var diagonal = row[0]
        row[0] = i
        for j in 1...y.count {
          let above = row[j]
          row[j] = min(row[j] + 1, row[j - 1] + 1, diagonal + (x[i - 1] == y[j - 1] ? 0 : 1))
          diagonal = above
        }
      }
      return 1 - Double(row[y.count]) / Double(max(x.count, y.count))
    }
    let spelled = ratio(plain(first), plain(second))
    let (heard, meant) = (sound(first), sound(second))
    // Two letters of sound are too few to tell names apart: Priya is not Sarah.
    return min(heard.count, meant.count) < 3 ? spelled : max(spelled, ratio(heard, meant))
  }

  /// Whether a word being typed by hand looks like the person's own spelling of a dictated one,
  /// which autocorrect must then leave alone.
  public func isRetype(_ word: String) -> Bool {
    guard word.count > 2, word.first?.isUppercase == true,
      !dictated.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }),
      OrdinaryEnglishWords.shared?.contains(word) == false
    else { return false }
    let heard = dictated + zip(dictated, dictated.dropFirst()).map { "\($0) \($1)" }
    return heard.contains { Self.similarity($0, word) >= 0.5 }
  }
}
