import Foundation

/// Words the keyboard never suggests or corrects to (`never-suggest.tsv`, from LDNOOBW), as
/// Apple's keyboard never offers them. Checked when a suggestion is looked up, not removed from
/// the word model, so autocorrect still knows they're words and a word typed in full stays as
/// typed.
nonisolated struct OffensiveWords: Equatable, Sendable {
  /// Lowercased spellings and two-word expressions (one space between), accents kept.
  private(set) var entries: Set<String> = []

  init(entries: Set<String> = []) {
    self.entries = entries
  }

  /// Reads `en|*<TAB>slur|swear<TAB>spelling` lines; `#` starts a comment.
  init(tsv: String) {
    var entries: Set<String> = []
    for line in tsv.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
      let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
      guard fields.count == 3, fields[0] == "*" || fields[0] == "en" else { continue }
      guard fields[1] == "slur" || fields[1] == "swear" else { continue }
      let spelling = fields[2].lowercased().split(separator: " ").joined(separator: " ")
      if !spelling.isEmpty { entries.insert(spelling) }
    }
    self.init(entries: entries)
  }

  var isEmpty: Bool { entries.isEmpty }

  /// Whether `candidate` (a word, or words split by spaces or hyphens) may not be offered:
  /// it, one of its words, or an expression it makes (with `previous`, the word before it),
  /// is in the list. An expression's words alone are fine ("blow", "job").
  func blocks(_ candidate: String, after previous: String? = nil) -> Bool {
    func blocked(_ text: String) -> Bool { entries.contains(text.lowercased()) }
    let parts = candidate.split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init)
    guard let first = parts.first else { return false }
    if parts.contains(where: blocked) { return true }
    if let previous, blocked(previous + " " + first) { return true }
    return zip(parts, parts.dropFirst()).contains { blocked($0 + " " + $1) }
  }

  /// The list from the package's resources, read once per process.
  @MainActor static let bundled: OffensiveWords = {
    let tsv = Bundle.module.url(forResource: "never-suggest", withExtension: "tsv")
      .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    return OffensiveWords(tsv: tsv ?? "")
  }()
}
