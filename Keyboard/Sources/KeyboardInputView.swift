import UIKit

/// iOS plays key clicks only for a keyboard whose root view asks for them.
final class KeyboardInputView: UIInputView, UIInputViewAudioFeedback {
  var enableInputClicksWhenVisible: Bool { true }
}
