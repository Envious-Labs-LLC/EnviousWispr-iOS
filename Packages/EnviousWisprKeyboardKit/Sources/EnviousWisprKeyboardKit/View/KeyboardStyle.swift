import UIKit

/// The app's colours for the keyboard. The package has none of its own: the rest of it follows
/// Apple's keyboard, light and dark.
public struct KeyboardStyle {
  /// Fills the return key when it acts (send, go, search) and the microphone key while it listens.
  public var accent: UIColor
  /// Symbols on the accent.
  public var onAccent: UIColor

  public init(accent: UIColor = .tintColor, onAccent: UIColor = .white) {
    self.accent = accent
    self.onAccent = onAccent
  }
}
