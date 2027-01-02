import UIKit

extension UIDevice {
  /// The model's own name, such as "iPhone18,3". The Simulator says which iPhone it plays, and a
  /// UI test can ask for another with `-simulatorModel iPhone14,6`.
  private static let model: String = {
    #if targetEnvironment(simulator)
      return UserDefaults.standard.string(forKey: "simulatorModel")
        ?? ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? ""
    #else
      var system = utsname()
      uname(&system)
      return withUnsafeBytes(of: &system.machine) { raw in
        String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
      }
    #endif
  }()

  static var modelIdentifier: String { model }

  /// The Action button came with the iPhone 15 Pro, which calls itself "iPhone16,1", and every
  /// iPhone since has it but the iPhone Duo, "iPhone19,4". A newer unknown one counts as having it.
  static let hasActionButton: Bool = {
    guard model.hasPrefix("iPhone"),
      let generation = Int(model.dropFirst("iPhone".count).prefix { $0 != "," })
    else { return false }
    return generation >= 16 && model != "iPhone19,4"
  }()

  /// An iPhone SE, which opens Control Center from the bottom of the screen.
  static let hasHomeButton = ["iPhone12,8", "iPhone14,6"].contains(model)
}
