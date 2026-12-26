import Foundation

/// Whether the person has allowed the microphone, for the keyboard: when iOS refuses it there, that
/// says what can help. Only the app can be sure, so it writes this down.
enum MicrophonePermission {
  private static let key = "microphone.isAllowed"
  private static var settings: UserDefaults? { UserDefaults(suiteName: appGroup) }

  static var isAllowed: Bool { settings?.bool(forKey: key) ?? false }

  static func note(_ isAllowed: Bool) { settings?.set(isAllowed, forKey: key) }
}
