import EnviousWisprDictation
import EnviousWisprEG1
import EnviousWisprModels
import Foundation
import os

/// EG-1 for this keyboard: where the app keeps it, and how much room iOS still allows.
enum KeyboardEG1 {
  /// Nil when this keyboard may not use what it shares with the app.
  static func make() -> EG1InKeyboard? {
    guard
      let shared = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup)
    else { return nil }
    let model = Model.eg1Micro
    let root = model.root(in: shared)
    return EG1InKeyboard(
      model: root.appending(path: model.revision, directoryHint: .isDirectory), modelRoot: root,
      state: shared.appending(path: "KeyboardEG1", directoryHint: .isDirectory),
      build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
      isOn: { PolishSettings(appGroup: appGroup)?.onDevice == .on },
      room: { room }, answered: { KeyboardMemory.readNow() })
  }

  private static var room: Int {
    #if targetEnvironment(simulator)
      // The Simulator holds no keyboard to a limit, so a check states one.
      let settings = UserDefaults(suiteName: appGroup)
      let limit = settings?.integer(forKey: "simulatorKeyboardLimitMB") ?? 0
      return limit > 0 ? (limit << 20) - (KeyboardMemory.footprint ?? 0) : 0
    #else
      return Int(os_proc_available_memory())
    #endif
  }
}
