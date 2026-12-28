import EnviousWisprCrashes
import Foundation

/// Crashes and freezes of the app. The keyboard has no room for this: its reports say how often iOS
/// closed it.
enum TesterCrashes {
  static func start() {
    guard let address = Bundle.main.infoDictionary?["TesterCrashesURL"] as? String,
      !address.isEmpty, let settings = UserDefaults(suiteName: appGroup)
    else { return }
    Crashes.start(sendingTo: address, settings: settings) { DeviceID.current }
  }
}
