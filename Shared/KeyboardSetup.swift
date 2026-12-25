import Foundation

/// iOS does not tell an app whether its keyboard is on, so the keyboard does. It can write here only
/// with Full Access, which makes one mark enough for both.
enum KeyboardSetup {
  private static let key = "keyboard.isReady"
  private static var settings: UserDefaults? { UserDefaults(suiteName: appGroup) }

  static var isDone: Bool { settings?.bool(forKey: key) ?? false }

  static func markDone() {
    guard !isDone else { return }
    settings?.set(true, forKey: key)
    Announcement.keyboardIsReady.post()
  }
}
