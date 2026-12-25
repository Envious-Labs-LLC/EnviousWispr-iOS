import CoreGraphics
import Foundation

/// The kind of text field, as far as the key rows care.
enum KeyboardFieldKind: Sendable {
  case text
  /// Adds `.` and `/` right of space.
  case url
  /// Adds `@` and `.` right of space, as Apple's iOS 26 email layout does.
  case email
  /// Safari's address bar: text, with Apple's `.` right of space.
  case webSearch
  case numberPad
  /// The number pad with the region's decimal separator.
  case decimalPad

  /// Fields typed in words, where autocorrect, swipe typing, suggestions, smart punctuation
  /// and emoji work as the field's traits allow. URL and email fields type addresses.
  var takesWords: Bool { self == .text || self == .webSearch }

  var isNumberPad: Bool { self == .numberPad || self == .decimalPad }

  /// The characters right of the space bar.
  var keysRightOfSpace: [String] {
    switch self {
    case .text, .numberPad, .decimalPad: []
    case .url: [".", "/"]
    case .email: ["@", "."]
    case .webSearch: ["."]
    }
  }
}
