import Foundation

/// iOS does not tell an app whether its keyboard is on, so the keyboard does. It can write here only
/// with Full Access, which makes one mark enough for both.
enum KeyboardSetup {
  private static let key = "keyboard.isReady"
  private static var settings: UserDefaults? { UserDefaults(suiteName: appGroup) }

  static var isDone: Bool { settings?.bool(forKey: key) ?? false }

  /// Said each time the keyboard comes up: the first run waits to hear that it is on screen.
  static func markDone() {
    if !isDone { settings?.set(true, forKey: key) }
    Announcement.keyboardIsReady.post()
  }

  /// The person says the keyboard is not in the list, so the mark no longer holds.
  static func clear() {
    settings?.removeObject(forKey: key)
  }
}
