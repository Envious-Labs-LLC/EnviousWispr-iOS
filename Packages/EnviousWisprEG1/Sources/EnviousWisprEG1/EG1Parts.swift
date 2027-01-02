import Foundation

/// Cuts a long dictation into parts of whole sentences, and puts the answers back together. The
/// same cuts as the Android app's EG-1 Micro, so lengths are counted as Android counts them.
enum EG1Parts {
  /// `separator` is the text's own whitespace after the part.
  struct Part: Equatable {
    let text: String
    let separator: String
  }

  /// Text up to here is one part.
  static let whole = 500
  /// In longer text, sentences are packed up to here.
  static let target = 250
  /// A sentence is never cut below this: the model finishes a cut sentence with words of its own.
  static let most = 700
  /// A shorter part joins its neighbour where both fit.
  private static let minimum = 100

  static func split(_ text: String) -> [Part] {
    let all = text as NSString
    guard all.length > whole else { return [Part(text: text, separator: "")] }
    var parts: [Part] = []
    var start = 0
    var end = 0
    func body(to index: Int) -> String {
      trimmingEnd(all.substring(with: NSRange(location: start, length: index - start)))
    }
    func flush(at index: Int) {
      guard index != start else { return }
      let slice = all.substring(with: NSRange(location: start, length: index - start))
      let body = trimmingEnd(slice)
      parts.append(Part(text: body, separator: String(slice.dropFirst(body.count))))
      start = index
      end = index
    }
    var previousStart = 0
    for next in sentenceEnds(all) {
      let sentenceStart = end
      let sentence = all.substring(
        with: NSRange(location: sentenceStart, length: next - sentenceStart))
      let isCorrection = isCorrection(sentence)
      let staysWithPrevious =
        isCorrection || (body(to: end) as NSString).length < minimum
        || all.length - end < minimum
      if end > start, (body(to: next) as NSString).length > (staysWithPrevious ? most : target) {
        // A correction takes the sentence it corrects along when the two fit in a part.
        let keepsPair =
          isCorrection && previousStart > start
          && (trimmingEnd(
            all.substring(with: NSRange(location: previousStart, length: next - previousStart)))
            as NSString).length <= most
        flush(at: keepsPair ? previousStart : sentenceStart)
      }
      while (body(to: next) as NSString).length > most { flush(at: cut(all, from: start)) }
      end = next
      previousStart = sentenceStart
    }
    flush(at: all.length)
    return parts
  }

  /// Where an answer is nil, the part keeps its own words.
  static func join(_ parts: [Part], answers: [String?]) -> String {
    var result = ""
    for (index, part) in parts.enumerated() {
      let text = answers[index] ?? part.text
      result += text
      guard index < parts.count - 1 else { break }
      let next = answers[index + 1] ?? parts[index + 1].text
      let besideList =
        isListLine(lines(of: text).last ?? "") || isListLine(lines(of: next).first ?? "")
      result += besideList && !part.separator.contains("\n\n") ? "\n\n" : part.separator
    }
    return result
  }

  /// A part that saw "First," without the rest of a list may answer with one bullet.
  static func addsLoneListItem(_ part: String, _ answer: String) -> Bool {
    lines(of: answer).count(where: isListLine) == 1 && !lines(of: part).contains(where: isListLine)
  }

  private static func lines(of text: String) -> [String] {
    text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
  }

  private static func isListLine(_ line: String) -> Bool {
    line.range(of: #"^\s*(?:[-*•]|\d+[.)])\s"#, options: .regularExpression) != nil
  }

  private static func isCorrection(_ sentence: String) -> Bool {
    let pattern =
      #"^\s*(?:(?:um+|uh+|oh|ah|ähm?|euh|eh|ach)[,\s]+)?(?:sorry|actually|no(?!-)|wait|i\s+mean|scratch\s+that|correction|rather|make\s+that|instead|never ?mind|or\s+rather|nein|entschuldigung|eigentlich|ich\s+meine|warte|moment|non(?!-)|pardon|en\s+fait|je\s+veux\s+dire|attends|attendez|perd[oó]n|en\s+realidad|quiero\s+decir|espera|scusa|scusi|anzi|voglio\s+dire|aspetta|n[aã]o|desculpa|na\s+verdade|quer\s+dizer|nee|eigenlijk|ik\s+bedoel|wacht|nie|przepraszam|w[lł]a[sś]ciwie)\b"#
    return sentence.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
  }

  private static func trimmingEnd(_ text: String) -> String {
    var result = Substring(text)
    while result.last?.isWhitespace == true { result = result.dropLast() }
    return String(result)
  }

  private static func sentenceEnds(_ text: NSString) -> [Int] {
    var ends: [Int] = []
    text.enumerateSubstrings(
      in: NSRange(location: 0, length: text.length), options: [.bySentences, .substringNotRequired]
    ) { _, _, enclosing, _ in
      let end = NSMaxRange(enclosing)
      if end > (ends.last ?? 0) { ends.append(end) }
    }
    if ends.last != text.length { ends.append(text.length) }
    return ends
  }

  /// Where to cut a sentence that is too long: after a space, else between words, else between
  /// characters.
  private static func cut(_ text: NSString, from start: Int) -> Int {
    let limit = start + most
    let space = text.rangeOfCharacter(
      from: .whitespacesAndNewlines, options: .backwards,
      range: NSRange(location: start + 1, length: limit - start - 1))
    if space.location != NSNotFound { return NSMaxRange(space) }
    var word = start
    text.enumerateSubstrings(
      in: NSRange(location: start, length: min(text.length, limit + 20) - start),
      options: [.byWords, .substringNotRequired]
    ) { _, range, _, _ in
      for boundary in [range.location, NSMaxRange(range)] where boundary <= limit {
        word = max(word, boundary)
      }
    }
    if word > start { return word }
    return text.rangeOfComposedCharacterSequence(at: limit).location
  }
}
