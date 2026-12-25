import UIKit

@testable import EnviousWisprKeyboardKit

extension TypingKeyboardView {
  /// A keyboard typing into `target`, held upright: a test process has no app, and its traits are a
  /// turned phone's.
  static func upright(
    _ target: FixtureTextTarget, hasFullAccess: Bool = false,
    style: KeyboardStyle = KeyboardStyle()
  ) -> TypingKeyboardView {
    let view = TypingKeyboardView(target: target, style: style, hasFullAccess: { hasFullAccess })
    view.traitOverrides.verticalSizeClass = .regular
    return view
  }

  /// Opens the emoji panel, and with `query` its search with that typed, as the keys do.
  func openEmoji(search query: String? = nil) {
    if emojiPanel == nil { openEmojiPanel() }
    if let query {
      beginEmojiSearch()
      frame.size.height = preferredHeight
      engine.insert(query, literally: true)
    }
    layoutIfNeeded()
  }
}
