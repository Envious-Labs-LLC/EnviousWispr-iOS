import EnviousWisprCore
import UIKit

/// iOS plays key clicks only for a keyboard whose root view asks for them.
final class KeyboardInputView: UIInputView, UIInputViewAudioFeedback {
  var enableInputClicksWhenVisible: Bool { true }

  /// Gives the keyboard its own platter when pinned Light or Dark, so key ink and glass fills
  /// keep legible contrast even when the host app uses the opposite system appearance.
  func applyAppearanceBackdrop(_ preference: AppearancePreference) {
    backgroundColor =
      switch preference {
      case .system: nil
      case .light: UIColor(white: 0.94, alpha: 0.92)
      case .dark: UIColor(red: 23 / 255, green: 24 / 255, blue: 26 / 255, alpha: 0.94)
      }
  }
}
