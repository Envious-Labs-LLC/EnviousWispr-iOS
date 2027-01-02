import UIKit

/// Two fixes the taps alone can't decide, each kept to cases with nothing to weigh against it:
/// a misspelling typed as it was meant, which only the dictionary can name, and the word
/// before a "/", where what looks like a slip may as well be a path or a name in code.
@MainActor
extension AutocorrectEngine {
  /// The rarest word (-ln P in the typing model) a spelling fix may put in: about the
  /// 30,000 commonest, and for a word of five or six letters about the 10,000 commonest.
  static let spellingFixCost = 14.0
  static let shortSpellingFixCost = 12.0
  /// The most a reading's taps may cost (nats above each tap's own key) for "/" to take it:
  /// taps that landed near enough the keys of the fix to have meant them.
  static let slashTapCost = 3.0

  /// A misspelling the fingers typed as it was meant ("independant", "speach", "restaraunt"),
  /// which the taps can't tell: the letter meant is nowhere near the one typed.
  /// `ownReplacement` asks when the decoder puts nothing in. One of the dictionary's guesses
  /// is taken when it starts as the word typed does, is a common word of the typing model too,
  /// and is either spelled with the same consonants (`misspelled`) or, from eight letters on,
  /// the first guess, with one letter changed or two swapped. Only a word nothing knows, standing
  /// by itself (after a space, a new line or an opening mark), and not one given a capital by
  /// hand: shorter words and names have too many such neighbours ("Fadil" and "fail").
  func spellingFix(for token: String) -> String? {
    let lower = token.lowercased()
    guard token.count >= 5, !token.contains("'"), let model = decoder?.model,
      model.index(of: lower) == nil, !knowsAsTyped(token),
      properNoun(for: token) == nil
    else { return nil }
    let before = beforeInput ?? ""
    guard before.hasSuffix(token),
      before.dropLast(token.count).last.map({ $0.isWhitespace || "([{\"'".contains($0) }) ?? true
    else { return nil }
    if token.first?.isUppercase == true, !Self.startsSentence(before: before, token: token) {
      return nil
    }
    let guesses = checker.guesses(for: token)
    spellingGuesses = (token, guesses)
    let previous = Self.previousWord(before, token: token)
    func cost(_ guess: String) -> Double {
      guard guess.first?.lowercased() == lower.first.map(String.init),
        let index = model.index(of: guess.lowercased()), mayOffer(guess, after: previous)
      else { return .infinity }
      return model.unigramCost(index)
    }
    let words = guesses.prefix(6).compactMap { usableGuess($0, typed: token, among: guesses) }
      .filter { !$0.contains(" ") }
    if let spelled = Self.misspelled(lower, among: words.map { ($0, cost($0)) }) {
      return cased(spelled, typed: token)
    }
    guard token.count >= 8, let first = guesses.first,
      let raw = usableGuess(first, typed: token, among: guesses), !raw.contains(" "),
      !raw.lowercased().hasPrefix(lower), cost(raw) <= Self.spellingFixCost,
      Self.singleEditKeyboardCost(from: lower, to: raw.lowercased()) != nil
    else { return nil }
    return cased(raw, typed: token)
  }

  /// The word of `words` (each with its cost) that `typed` misspells: people get vowels and
  /// doubled letters wrong and keep the consonants ("vaccum", "basicly"), so the same consonants,
  /// two edits away at most, and the nearest first. A word of five or six letters has more
  /// neighbours, and may be a longer one half typed ("monda"): one edit, the same last letter,
  /// a commoner word, and no other as near.
  static func misspelled(_ typed: String, among words: [(text: String, cost: Double)]) -> String? {
    let consonants = Self.consonants(of: typed)
    let near = words.filter { $0.cost <= spellingFixCost }
      .map { (text: $0.text, cost: $0.cost, edits: edits(from: typed, to: $0.text.lowercased())) }
    func isSpelledAlike(_ word: String) -> Bool {
      Self.consonants(of: word.lowercased()) == consonants
    }
    guard typed.count >= 7 else {
      let one = near.filter { $0.edits == 1 && isSpelledAlike($0.text) }
      guard one.count == 1, let word = one.first, word.cost <= shortSpellingFixCost,
        word.text.lowercased().last == typed.last
      else { return nil }
      return word.text
    }
    return near.filter {
      $0.edits <= 2 && $0.text.count >= typed.count - 1 && isSpelledAlike($0.text)
    }
    .min { $0.edits < $1.edits }?.text
  }

  /// The consonants of `word` as they sound, a repeated one once: "ph" as "f", "rh" as "r", and
  /// "c", "k", "q", "s", "x" and "z" as one, because they are written for each other ("lisence").
  static func consonants(of word: String) -> [Character] {
    var out: [Character] = []
    let spoken = word.replacingOccurrences(of: "ph", with: "f")
      .replacingOccurrences(of: "rh", with: "r")
    for letter in spoken where !"aeiouyw".contains(letter) {
      let sound: Character = "ckqsxz".contains(letter) ? "s" : letter
      if out.last != sound { out.append(sound) }
    }
    return out
  }

  /// How many letters were added, dropped, changed or swapped with the next one to make
  /// `target` of `source` (Damerau-Levenshtein, no letter edited twice).
  static func edits(from source: String, to target: String) -> Int {
    let s = Array(source)
    let t = Array(target)
    var before = [Int]()
    var row = Array(0...t.count)
    for i in s.indices {
      var next = [i + 1]
      for j in t.indices {
        var least = min(row[j] + (s[i] == t[j] ? 0 : 1), row[j + 1] + 1, next[j] + 1)
        if i > 0, j > 0, s[i] == t[j - 1], s[i - 1] == t[j] {
          least = min(least, before[j - 1] + 1)
        }
        next.append(least)
      }
      before = row
      row = next
    }
    return row[t.count]
  }

  /// What "/" puts in place of the word before it, if anything ("teh/the" becomes "the/the"). A
  /// slash joins alternatives ("and/or") but also paths, repositories and names in code, whose
  /// parts are not words and must stay as typed ("src/main", "octocat/hello"), so only a sure fix
  /// of a word nothing knows, standing by itself:
  /// - in a plain text field (never a URL, email or search field);
  /// - a word `currentToken` reads (none after a dot, a slash, a digit, "@", "#", "_", "-" or ":"),
  ///   that begins its run of text: after a space, a new line or an opening mark;
  /// - no word of the dictionary, the model, yours, or shorthand, and one you never kept;
  /// - the fix is one word, and either differs only in capitals, accents or an apostrophe ("dont"
  ///   -> "don't"), is one of the unambiguous ones ("teh" -> "the"), or is a reading whose taps
  ///   landed near enough its letters to have meant them (`slashTapCost`): never a missed space, a
  ///   letter added, dropped or swapped, or a letter squarely on another key.
  func replacementBeforeSlash(
    beforeInput: String?, field: KeyboardFieldKind, autocorrectionType: UITextAutocorrectionType?
  ) -> (original: String, replacement: String)? {
    guard field == .text, autocorrectionType != .no, let before = beforeInput,
      let token = Self.wordAtCursor(in: before), token.count >= 2
    else { return nil }
    let lead = before.dropLast(token.count).last
    guard lead.map({ $0.isWhitespace || "([{\"'".contains($0) }) ?? true else { return nil }
    let lower = token.lowercased()
    guard !suppressedInSession.contains(lower), !Self.shorthandAllowlist.contains(lower),
      !knowsAsTyped(token), properNoun(for: token) == nil
    else { return nil }
    if let model = contextModel ?? decoder?.model, model.index(of: lower) != nil { return nil }
    self.beforeInput = before
    guard let fix = cautiousReplacement(for: token), !fix.contains(" "),
      isSureBeforeSlash(fix, for: token)
    else { return nil }
    return (token, fix)
  }

  private func isSureBeforeSlash(_ fix: String, for token: String) -> Bool {
    let lower = token.lowercased()
    let fixed = fix.lowercased()
    func bare(_ text: String) -> String {
      TypingDecoder.withoutAccents(text.replacingOccurrences(of: "'", with: ""))
    }
    if bare(fixed) == bare(lower) { return true }
    if Self.unambiguousFixes[lower]?.lowercased() == fixed { return true }
    // The decoder's reading of the taps, when they landed that near its letters.
    guard let decoder, let decision = decoderDecision(for: token),
      decision.replacement?.lowercased() == fixed,
      let reading = decision.readings.first(where: { $0.text.lowercased() == fixed })
    else { return false }
    let previous = Self.previousWord(beforeInput ?? "", token: token)
    let prior = decoder.model.cost(of: fixed, after: previous) ?? decoder.parameters.userWordCost
    return reading.cost - decoder.parameters.lmWeight * prior <= Self.slashTapCost
  }
}
