import UIKit

@testable import EnviousWisprKeyboardKit

/// A text field in memory, with a cursor.
@MainActor
class FixtureTextTarget: KeyboardTextTarget {
  private(set) var text: String
  private(set) var cursorIndex: Int
  let keyboardAppearance: UIKeyboardAppearance?
  var autocapitalizationType: UITextAutocapitalizationType? = .sentences
  var autocorrectionType: UITextAutocorrectionType? = .default
  var keyboardType: UIKeyboardType? = .default
  var returnKeyType: UIReturnKeyType? = .default
  var enablesReturnKeyAutomatically: Bool? = false
  var smartQuotesType: UITextSmartQuotesType?
  var smartDashesType: UITextSmartDashesType?
  var isSecureTextEntry: Bool?
  var textContentType: UITextContentType?
  /// Selected text, right after the cursor: the next insert or delete takes it.
  var selectedText: String?
  var documentIdentifier: UUID?
  /// Simulates a host whose window reports no text after the cursor.
  var hidesAfterText = false
  /// Optional per-edit callback simulating UIKit's `UIInputViewController.textDidChange`.
  var onTextDidChange: (() -> Void)?

  init(text: String = "", appearance: UIKeyboardAppearance? = nil) {
    self.text = text
    self.cursorIndex = text.count
    keyboardAppearance = appearance
  }

  var documentContextBeforeInput: String? {
    let clamped = max(0, min(text.count, cursorIndex))
    let idx = text.index(text.startIndex, offsetBy: clamped)
    return String(text[..<idx])
  }

  var documentContextAfterInput: String? {
    hidesAfterText ? nil : String(afterCursor.dropFirst(selectionLength))
  }

  private var afterCursor: Substring { text.dropFirst(max(0, min(text.count, cursorIndex))) }

  private var selectionLength: Int {
    guard let selectedText, afterCursor.hasPrefix(selectedText) else { return 0 }
    return selectedText.count
  }

  private func removeSelection() -> Bool {
    let length = selectionLength
    guard length > 0 else { return false }
    text = String(text.prefix(cursorIndex) + afterCursor.dropFirst(length))
    selectedText = nil
    return true
  }

  var hasText: Bool { !text.isEmpty }

  func insertText(_ inserted: String) {
    _ = removeSelection()
    let clamped = max(0, min(text.count, cursorIndex))
    let idx = text.index(text.startIndex, offsetBy: clamped)
    text.insert(contentsOf: inserted, at: idx)
    cursorIndex = clamped + inserted.count
    onTextDidChange?()
  }

  func deleteBackward() {
    if removeSelection() {
      onTextDidChange?()
      return
    }
    let clamped = max(0, min(text.count, cursorIndex))
    guard clamped > 0 else { return }
    let removeIdx = text.index(text.startIndex, offsetBy: clamped - 1)
    text.remove(at: removeIdx)
    cursorIndex = clamped - 1
    onTextDidChange?()
  }

  /// The app takes all the text, as Send does.
  func empty() {
    text = ""
    cursorIndex = 0
  }

  func adjustTextPosition(byCharacterOffset offset: Int) {
    cursorIndex = max(0, min(text.count, cursorIndex + offset))
  }
}
