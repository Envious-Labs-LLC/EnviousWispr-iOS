import Foundation

package enum CustomVocabularyFormatter {
  private static let maxWords = 50
  private static let maxChars = 2000

  private static let fullHeader =
    "CUSTOM VOCABULARY: The following are the user's preferred spellings. "
    + "When the transcript contains similar-sounding words, use these exact spellings:"

  /// Only the words that could matter for `transcript` are written out.
  package static func render(
    _ words: [CustomWordEntry], for transcript: String, language: String?
  ) -> String? {
    var lines: [String] = []
    var charCount = fullHeader.count

    for entry in RelevantWords.pick(from: words, heardIn: transcript, language: language) {
      if lines.count >= maxWords { break }
      let cleanWord = sanitize(entry.word)
      guard !cleanWord.isEmpty else { continue }

      let cleanAliases = entry.aliases
        .map { sanitize($0) }
        .filter { !$0.isEmpty }

      let line: String
      if cleanAliases.isEmpty {
        line = "- \(cleanWord)"
      } else {
        line = "- \(cleanWord) (may be misheard as: \(cleanAliases.joined(separator: ", ")))"
      }

      // One very long entry must not keep out the ones after it.
      if charCount + 1 + line.count > maxChars { continue }
      lines.append(line)
      charCount += 1 + line.count
    }

    guard !lines.isEmpty else { return nil }
    return fullHeader + "\n" + lines.joined(separator: "\n")
  }

  package static func sanitize(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "\n", with: " ")
      .replacingOccurrences(of: "\r", with: " ")
      .replacingOccurrences(of: "`", with: "'")
      .replacingOccurrences(of: "<", with: "")
      .replacingOccurrences(of: ">", with: "")
      .replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
  }
}
