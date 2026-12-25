import Foundation

/// The dictionary words that could matter for one dictation: those that sound or look like
/// something in it. Only these go to the AI company.
///
/// Closeness is the text cleanup's own score (`WordCorrector.score`). The bar is lower than the
/// one at which the cleanup replaces a word by itself, because this only decides what the AI is
/// told about. The AI decides what to change.
enum RelevantWords {
  /// A heard word that is not ordinary English may well be a misheard name.
  private static let closeEnough = 0.55
  /// Ordinary words have to be closer, or "send" would bring in a saved "Resend".
  private static let closeEnoughForOrdinaryWords = 0.70
  /// The most neighbouring heard words tried as one, as in "cube netes".
  private static let longestPiece = 6
  private static let endings = ["'s", "'re", "'ve", "'ll", "'d", "'m", "n't"]

  /// One or several neighbouring heard words, joined.
  private struct Piece {
    var isOrdinary: Bool
    var isOneWord: Bool
  }

  /// Closest first, then in dictionary order.
  static func pick(
    from words: [CustomWordEntry], heardIn transcript: String, language: String?
  ) -> [CustomWordEntry] {
    let heard = tokens(in: transcript).flatMap(runs)
    guard !heard.isEmpty, !words.isEmpty else { return [] }
    let isEnglish = LanguageNormalizer.baseCode(language).map { $0 == "en" } ?? true
    let ordinaryWords = isEnglish ? OrdinaryEnglishWords.shared : nil
    func isOrdinary(_ word: String) -> Bool { ordinaryWords?.contains(word) ?? false }

    // Each entry's spellings: the word, what it is heard as, and each part of a longer name.
    var longestSpelling = 1
    let spellings = words.map { entry -> [WordCorrector.ScoringSurface] in
      var texts: Set<String> = []
      for spelling in [entry.word] + entry.aliases {
        let parts = tokens(in: spelling)
        longestSpelling = max(longestSpelling, parts.count)
        texts.insert(parts.joined())
      }
      let name = tokens(in: entry.word)
      if name.count > 1 {
        texts.formUnion(name.filter { $0.count >= 3 && !isOrdinary($0) })
      }
      texts.remove("")
      return texts.map(WordCorrector.ScoringSurface.init)
    }

    let ordinary = heard.map(isOrdinary)
    var pieces: [String: Piece] = [:]
    let window = min(longestPiece, max(3, longestSpelling + 1))
    for start in heard.indices {
      for end in start..<min(start + window, heard.count) {
        let text = heard[start...end].joined()
        var piece = pieces[text] ?? Piece(isOrdinary: true, isOneWord: false)
        piece.isOrdinary = piece.isOrdinary && ordinary[start...end].allSatisfy { $0 }
        piece.isOneWord = piece.isOneWord || start == end
        pieces[text] = piece
      }
    }

    var closeness = [Double](repeating: 0, count: words.count)
    var scratch = WordCorrector.LevenshteinScratch()
    for (text, piece) in pieces {
      let said = WordCorrector.ScoringSurface(text)
      let bar = piece.isOrdinary ? closeEnoughForOrdinaryWords : closeEnough
      // "shawn" and "Sean" look little alike and sound the same. The sound code skips digits, so
      // it says nothing about a part number such as "A1234".
      let bySound = isEnglish && piece.isOneWord && !piece.isOrdinary && text.allSatisfy(\.isLetter)
      for index in words.indices where closeness[index] < 1 {
        for saved in spellings[index] {
          closeness[index] = max(
            closeness[index],
            score(said, against: saved, bar: bar, bySound: bySound, scratch: &scratch))
        }
      }
    }

    // A script that joins words hides a name inside a longer run of letters.
    let everything = heard.joined()
    for index in words.indices
    where spellings[index].contains(where: {
      joinsWords($0.text) && everything.contains($0.text)
    }) {
      closeness[index] = 1
    }

    return words.indices
      .filter { closeness[$0] > 0 }
      .sorted { closeness[$0] != closeness[$1] ? closeness[$0] > closeness[$1] : $0 < $1 }
      .map { words[$0] }
  }

  /// Zero when the heard piece is nothing like the saved spelling.
  private static func score(
    _ said: WordCorrector.ScoringSurface, against saved: WordCorrector.ScoringSurface,
    bar: Double, bySound: Bool, scratch: inout WordCorrector.LevenshteinScratch
  ) -> Double {
    if said.text == saved.text { return 1 }
    let shorter = min(said.characters.count, saved.characters.count)
    let longer = max(said.characters.count, saved.characters.count)
    // Short words are near each other by chance. The half length limit is the cleanup's own.
    guard shorter > 3, shorter * 2 >= longer else { return 0 }
    let score = WordCorrector.score(said, saved, scratch: &scratch)
    if score >= bar { return score }
    let soundsTheSame =
      bySound && said.soundex == saved.soundex && saved.text.allSatisfy(\.isLetter)
    return soundsTheSame ? closeEnough : 0
  }

  /// The words of a text as they are compared: lower case, no accents, no punctuation and no
  /// endings like "'s" or "n't".
  private static func tokens(in text: String) -> [String] {
    text.folding(options: .diacriticInsensitive, locale: nil)
      .lowercased()
      .replacingOccurrences(of: "\u{2019}", with: "'")
      .split { !($0.isLetter || $0.isNumber || $0 == "'") }
      .compactMap { word in
        var word = word
        if let ending = endings.first(where: { word.hasSuffix($0) }) {
          word = word.dropLast(ending.count)
        }
        let bare = word.filter { $0 != "'" }
        return bare.isEmpty ? nil : String(bare)
      }
  }

  /// A heard word cut where such a script meets another, so "posthog" in "posthogの画面" is a word
  /// of its own and "mark" is not found inside "marketing".
  private static func runs(in word: String) -> [String] {
    guard joinsWords(word) else { return [word] }
    return word.reduce(into: []) { runs, letter in
      if let last = runs.last?.last, joinsWords(String(last)) == joinsWords(String(letter)) {
        runs[runs.count - 1].append(letter)
      } else {
        runs.append(String(letter))
      }
    }
  }

  /// Chinese, Japanese, Korean, Thai, Lao, Khmer and Burmese letters.
  private static func joinsWords(_ text: String) -> Bool {
    text.unicodeScalars.contains { scalar in
      switch scalar.value {
      case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1100...0x11FF, 0x1780...0x17FF,
        0x3005...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF:
        true
      default: false
      }
    }
  }
}
