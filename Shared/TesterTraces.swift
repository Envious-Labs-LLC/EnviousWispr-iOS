import Foundation
import Security

/// What a tester build leaves on an iPhone, by name, so that an App Store build installed over it
/// takes it away.
enum TesterTraces {
  static let folderName = "TesterReports"
  static let deviceService = "com.enviouswispr.ios.tester"

  static func remove() {
    let shared = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroup)
    if let folder = shared?.appending(path: folderName) {
      try? FileManager.default.removeItem(at: folder)
    }
    // Crashes that were not sent yet.
    try? FileManager.default.removeItem(at: .cachesDirectory.appending(path: "io.sentry"))
    let item: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: deviceService,
      kSecAttrAccessGroup as String: appGroup,
    ]
    SecItemDelete(item as CFDictionary)
  }
}
