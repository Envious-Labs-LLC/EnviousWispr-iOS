import Foundation
import Security

/// This iPhone's name for itself in its reports: made up once, and the same in the app and the
/// keyboard. It never leaves for another device, and says nothing about whose it is.
enum DeviceID {
  private static var item: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: TesterTraces.deviceService,
      kSecAttrAccount as String: "id",
      kSecAttrAccessGroup as String: appGroup,
    ]
  }

  /// Nil when the Keychain does not answer. Then no other one is made up.
  static var current: String? {
    if let saved = read() { return saved }
    var new = item
    // As the server and PostHog write it.
    new[kSecValueData as String] = Data(UUID().uuidString.lowercased().utf8)
    new[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    // The app or the keyboard may have made one meanwhile, so what is there counts.
    SecItemAdd(new as CFDictionary, nil)
    return read()
  }

  /// What a tester reads out to us.
  static var code: String? { current.map { String($0.prefix(6)).uppercased() } }

  private static func read() -> String? {
    var query = item
    query[kSecReturnData as String] = true
    var found: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
      let data = found as? Data
    else { return nil }
    return UUID(uuidString: String(decoding: data, as: UTF8.self))?.uuidString.lowercased()
  }
}
