import Foundation

/// Which words of what was heard are not in what was written, so that a page can strike them
/// through.
public enum HeardWords {
  /// The stretches of `heard` that did not make it into `written`, as whole words with neighbours
  /// joined. Capitals and punctuation are no change. Nothing when more than half of the words are
  /// gone: after such a rewrite a page struck nearly all through only looks like a fault.
  public static func dropped(from heard: String, written: String) -> [Range<String.Index>] {
    let before = words(in: heard)
    // Counted, not matched in order: a word that the writing only moved is still there.
    var left: [String: Int] = [:]
    for word in words(in: written) { left[word.plain, default: 0] += 1 }
    var gone: [Int] = []
    for (index, word) in before.enumerated() {
      if left[word.plain, default: 0] > 0 {
        left[word.plain, default: 0] -= 1
      } else {
        gone.append(index)
      }
    }
    guard gone.count * 2 <= before.count else { return [] }
    var stretches: [Range<String.Index>] = []
    var previous: Int?
    for index in gone {
      let word = before[index].range
      // Through the space between two words that both went.
      if previous == index - 1, let last = stretches.popLast() {
        stretches.append(last.lowerBound..<word.upperBound)
      } else {
        stretches.append(word)
      }
      previous = index
    }
    return stretches
  }

  /// By the rules of each language, so also where no spaces stand between words.
  private static func words(in text: String) -> [(range: Range<String.Index>, plain: String)] {
    var words: [(range: Range<String.Index>, plain: String)] = []
    text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, range, _, _ in
      guard let word else { return }
      words.append((range, word.lowercased().replacingOccurrences(of: "’", with: "'")))
    }
    return words
  }
}
