import UIKit

/// Narrow seam over `UITextChecker` so unit tests can run deterministically or against UIKit's
/// dictionary.
@MainActor
protocol TextChecking: AnyObject {
  func isWordValid(_ word: String) -> Bool
  func guesses(for word: String) -> [String]
  func completions(for prefix: String) -> [String]
}

@MainActor
final class SystemTextChecker: TextChecking {
  private static let maxCachedWords = 2_048
  private var checker: UITextChecker?
  private let language: String
  private var validityCache: [String: Bool] = [:]

  /// The phone's English dictionary, whichever English it has.
  init(language: String? = nil) {
    self.language =
      language ?? ["en_US", "en"].first { UITextChecker.availableLanguages.contains($0) } ?? "en_US"
  }

  /// Words the package brings itself, added to `UITextChecker`'s, which keeps its say on what
  /// is a name.
  var bundledWords: BundledWords? {
    didSet {
      validityCache.removeAll(keepingCapacity: true)
    }
  }

  /// Warms `UITextChecker` after the keyboard's first frame commits so cold open stays < 12 ms.
  func warmUp() {
    guard checker == nil else { return }
    let instance = UITextChecker()
    _ = instance.rangeOfMisspelledWord(
      in: "hello",
      range: NSRange(location: 0, length: 5),
      startingAt: 0,
      wrap: false,
      language: language
    )
    checker = instance
  }

  private var activeChecker: UITextChecker {
    if let checker { return checker }
    let instance = UITextChecker()
    checker = instance
    return instance
  }

  func isWordValid(_ word: String) -> Bool {
    guard word.utf8.count <= 64 else { return computeWordValidity(word) }
    if let cached = validityCache[word] { return cached }
    let result = computeWordValidity(word)
    if validityCache.count >= Self.maxCachedWords {
      validityCache.removeAll(keepingCapacity: true)
    }
    validityCache[word] = result
    return result
  }

  private func computeWordValidity(_ word: String) -> Bool {
    guard let bundledWords else { return systemKnows(word) }
    guard bundledWords.knows(word) else { return systemIsSound && systemKnows(word) }
    // A word typed in lowercase that the phone's dictionary knows only capitalised is a name.
    guard word.count >= 2, !word.contains(where: \.isUppercase), systemIsSound,
      let first = word.first
    else {
      return true
    }
    return !(systemKnows(first.uppercased() + word.dropFirst()) && !systemKnows(word))
  }

  /// Whether `UITextChecker` tells words from other letters: without a dictionary it takes any
  /// letters for a word.
  private lazy var systemIsSound = !systemKnows("qzxjvkq")

  private func systemKnows(_ word: String) -> Bool {
    let ns = word as NSString
    let range = NSRange(location: 0, length: ns.length)
    guard range.length > 0 else { return true }
    let misspelled = activeChecker.rangeOfMisspelledWord(
      in: word,
      range: range,
      startingAt: 0,
      wrap: false,
      language: language
    )
    return misspelled.location == NSNotFound
  }

  func guesses(for word: String) -> [String] {
    let ns = word as NSString
    let range = NSRange(location: 0, length: ns.length)
    guard range.length > 0 else { return [] }
    return activeChecker.guesses(forWordRange: range, in: word, language: language) ?? []
  }

  func completions(for prefix: String) -> [String] {
    let ns = prefix as NSString
    let range = NSRange(location: 0, length: ns.length)
    guard range.length > 0 else { return [] }
    return activeChecker.completions(forPartialWordRange: range, in: prefix, language: language)
      ?? []
  }
}
