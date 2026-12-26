import EnviousWisprEG1
import UIKit

/// The polish model on this iPhone. Only the app links it: the keyboard has no memory for it.
/// Nothing of it loads at launch. Downloading it comes later: until then only a debug build has a
/// model, from the folder that `EG1_MODEL_DIR` names.
@MainActor enum OnDevicePolish {
  static let model: EG1Polish? = make()

  /// Called as the app launches.
  static func start() {
    guard let model else { return }
    let center = NotificationCenter.default
    let warned = center.notifications(named: UIApplication.didReceiveMemoryWarningNotification)
      .map { _ in }
    let shown = center.notifications(named: UIApplication.didBecomeActiveNotification)
      .map { _ in }
    Task {
      for await _ in warned { model.stop() }
    }
    Task {
      for await _ in shown { await prepare(model) }
    }
  }

  /// Only now, with the app on screen: making the model ready takes the most memory of all.
  private static func prepare(_ model: EG1Polish) async {
    guard !model.isReady else { return }
    // It takes seconds, and going to another app must not cut it off.
    let time = BackgroundTime()
    await model.prepare()
    time.end()
  }

  private static func make() -> EG1Polish? {
    #if DEBUG
      // Remembered, so that the Action button, which launches the app with no environment, finds it.
      let defaults = UserDefaults(suiteName: appGroup)
      if let named = ProcessInfo.processInfo.environment["EG1_MODEL_DIR"] {
        defaults?.set(named.isEmpty ? nil : named, forKey: "debugEG1ModelFolder")
      }
      guard let folder = defaults?.string(forKey: "debugEG1ModelFolder") else { return nil }
      let model = EG1Polish(
        cacheRoot: .applicationSupportDirectory.appending(
          path: "Models/eg1-micro", directoryHint: .isDirectory))
      model.use(modelAt: URL(filePath: folder, directoryHint: .isDirectory))
      return model
    #else
      return nil
    #endif
  }
}
