import Foundation

/// Shared detection and minimum-length floor for scripts written without spaces between words
/// (CJK, Kana, Thai, Lao, Khmer, Myanmar, Tibetan, Yi).
public enum UnsegmentedScriptGuard {
  public static let minOriginalNonSpaceScalars = 25

  public static let unsegmentedLanguageCodes: Set<String> = [
    "ja", "zh", "yue", "cmn", "th", "lo", "my", "km", "bo",
  ]

  public static func nonWhitespaceScalarCount(in text: String) -> Int {
    text.unicodeScalars.count { !$0.properties.isWhitespace }
  }

  public static func isUnsegmentedScalar(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x0E00...0x0E7F,  // Thai
      0x0E80...0x0EFF,  // Lao
      0x0F00...0x0FFF,  // Tibetan
      0x1000...0x109F,  // Myanmar
      0x1780...0x17FF,  // Khmer
      0x19E0...0x19FF,  // Khmer Symbols
      0x3040...0x309F,  // Hiragana
      0x30A0...0x30FF,  // Katakana
      0x3100...0x312F,  // Bopomofo
      0x31F0...0x31FF,  // Katakana Phonetic Extensions
      0x3400...0x4DBF,  // CJK Unified Ideographs Extension A
      0x4E00...0x9FFF,  // CJK Unified Ideographs
      0xA000...0xA48F,  // Yi Syllables
      0xA9E0...0xA9FF,  // Myanmar Extended-B
      0xAA60...0xAA7F,  // Myanmar Extended-A
      0xF900...0xFAFF,  // CJK Compatibility Ideographs
      0xFF66...0xFF9F,  // Halfwidth Katakana
      0x20000...0x2EBEF,  // CJK Unified Ideographs Extensions B-F
      0x2F800...0x2FA1F:  // CJK Compatibility Ideographs Supplement
      return true
    default:
      return false
    }
  }

  /// Returns `true` when unsegmented-script letters account for at least half of alphabetic
  /// letters in `text`, or when `text` contains at least `minOriginalNonSpaceScalars` unsegmented
  /// scalars (so mixed Latin+CJK and spaced CJK still use the scalar-ratio shortening floor).
  public static func isPrimarilyUnsegmentedScript(_ text: String) -> Bool {
    var letterScalars = 0
    var unsegmentedScalars = 0
    for scalar in text.unicodeScalars {
      if isUnsegmentedScalar(scalar) {
        unsegmentedScalars += 1
        letterScalars += 1
      } else if scalar.properties.isAlphabetic {
        letterScalars += 1
      }
    }
    guard unsegmentedScalars > 0 else { return false }
    return unsegmentedScalars * 2 >= letterScalars
      || unsegmentedScalars >= minOriginalNonSpaceScalars
  }

  /// Returns `true` when `input` has at least `minOriginalNonSpaceScalars` non-whitespace scalars
  /// and `output` drops below 40% (`2 / 5`) of that non-whitespace scalar count.
  public static func isShortened(input: String, output: String) -> Bool {
    let inputScalars = nonWhitespaceScalarCount(in: input)
    guard inputScalars >= minOriginalNonSpaceScalars else { return false }
    return nonWhitespaceScalarCount(in: output) < (inputScalars * 2 + 4) / 5
  }
}
