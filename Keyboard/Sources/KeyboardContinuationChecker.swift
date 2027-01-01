import EnviousWisprCore
import UIKit

/// Checks whether a lowercased word belongs to the system dictionary for a supported language.
/// Runs strictly on `@MainActor` around `UITextChecker` and fails closed when the language has no
/// dictionary or fails the nonsense-word soundness probe.
@MainActor
final class KeyboardContinuationChecker {
  private static let maxCachedWords = 512
  private static let soundnessProbe = "qzxjvkq"

  private var checker: UITextChecker?
  private var resolvedLanguageByBase: [String: String?] = [:]
  private var wordCache: [String: Bool] = [:]

  func isOrdinaryLowercaseWord(_ word: String, language: String) -> Bool {
    guard let baseCode = ContinuationCasing.normalizeLanguage(language) else { return false }
    let normalizedWord = word.lowercased(with: Locale(identifier: baseCode))
    guard !normalizedWord.isEmpty else { return false }

    let cacheKey = "\(baseCode)\u{1}\(normalizedWord)"
    if normalizedWord.utf8.count <= 64, let cached = wordCache[cacheKey] {
      return cached
    }

    let result: Bool
    if let resolved = resolveLanguage(baseCode) {
      result = systemKnows(normalizedWord, language: resolved)
    } else {
      result = false
    }

    if normalizedWord.utf8.count <= 64 {
      if wordCache.count >= Self.maxCachedWords {
        wordCache.removeAll(keepingCapacity: true)
      }
      wordCache[cacheKey] = result
    }
    return result
  }

  func clearCache() {
    wordCache.removeAll(keepingCapacity: false)
    resolvedLanguageByBase.removeAll(keepingCapacity: false)
  }

  private var activeChecker: UITextChecker {
    if let checker { return checker }
    let instance = UITextChecker()
    checker = instance
    return instance
  }

  private func resolveLanguage(_ baseCode: String) -> String? {
    if let cached = resolvedLanguageByBase[baseCode] {
      return cached
    }
    let candidates = UITextChecker.availableLanguages
      .filter { identifier in
        identifier
          .replacingOccurrences(of: "_", with: "-")
          .split(separator: "-", maxSplits: 1)
          .first?
          .lowercased() == baseCode
      }
      .sorted()
    for candidate in candidates where !systemKnows(Self.soundnessProbe, language: candidate) {
      resolvedLanguageByBase[baseCode] = candidate
      return candidate
    }
    resolvedLanguageByBase[baseCode] = .some(nil)
    return nil
  }

  private func systemKnows(_ word: String, language: String) -> Bool {
    let ns = word as NSString
    let range = NSRange(location: 0, length: ns.length)
    guard range.length > 0 else { return false }
    let misspelled = activeChecker.rangeOfMisspelledWord(
      in: word,
      range: range,
      startingAt: 0,
      wrap: false,
      language: language
    )
    return misspelled.location == NSNotFound
  }
}
