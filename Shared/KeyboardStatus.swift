import Foundation

/// What the keyboard last told the app about itself. iOS gives the app no public way to
/// ask, and a keyboard can only write here once Full Access is on.
struct KeyboardStatus {
  private static let group = "group.com.enviouswispr.ios"
  private static let key = "keyboard.fullAccessSeenAt"
  private let defaults = UserDefaults(suiteName: group)

  var fullAccessSeenAt: Date? { defaults?.object(forKey: Self.key) as? Date }

  func recordFullAccess(_ isOn: Bool, at date: Date = .now) {
    guard isOn else { return }
    defaults?.set(date, forKey: Self.key)
  }
}
