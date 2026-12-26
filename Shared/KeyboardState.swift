import Foundation

/// What our keyboard last wrote about itself where the app can read it. A message between the two can
/// come late, in another order, or not at all, so a page of the app that waits for the keyboard reads
/// this. `Announcement.keyboardChanged` only says that it is worth reading now.
enum KeyboardState {
  enum Screen: String {
    case gone
    /// On screen, and its microphone waits for a tap.
    case up
    /// On screen, and its microphone is busy, from the tap until the words are written.
    case busy
  }

  private static let screenKey = "keyboard.screen"
  private static let typedKey = "keyboard.typedDictationAt"
  private static var settings: UserDefaults? { UserDefaults(suiteName: appGroup) }

  static var screen: Screen {
    settings?.string(forKey: screenKey).flatMap(Screen.init) ?? .gone
  }

  /// The keyboard writes where it is. The app writes only `gone`, as its setup pages come up: a
  /// keyboard that iOS ended may never have written that it left.
  static func note(_ screen: Screen) {
    settings?.set(screen.rawValue, forKey: screenKey)
    Announcement.keyboardChanged.post()
  }

  /// Whether our keyboard typed dictated words a moment ago. Words typed by hand do not count.
  static var hasJustTypedDictation: Bool {
    guard let at = settings?.object(forKey: typedKey) as? Date else { return false }
    return abs(at.timeIntervalSinceNow) < 5
  }

  /// Before the words go in, so that whoever sees them arrive finds this written.
  static func noteTypingDictation() {
    settings?.set(Date(), forKey: typedKey)
  }
}
