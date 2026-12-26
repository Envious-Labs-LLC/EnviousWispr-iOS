import AVFAudio
import Foundation

/// Where a new person is in the pages that lead to their first words. Saved, so that a stop on the
/// way to Settings comes back to the same page.
enum FirstRun: String {
  /// Not set up yet.
  case pending
  /// Open Settings was tapped on the keyboard page, so the next thing is to open our keyboard.
  case practising
  /// Done, or put off with "Not now".
  case finished

  static let key = "firstRun"

  /// The saved value. The first time, it is decided here, so that someone who was set up before
  /// these pages existed never sees them.
  static func decided() -> FirstRun {
    #if targetEnvironment(simulator)
      _ = beginAgain
    #endif
    let saved = UserDefaults.standard
    if let value = saved.string(forKey: key).flatMap(FirstRun.init) { return value }
    let isSetUp = AVAudioApplication.shared.recordPermission == .granted && KeyboardSetup.isDone
    let value: FirstRun = isSetUp ? .finished : .pending
    saved.set(value.rawValue, forKey: key)
    return value
  }

  #if targetEnvironment(simulator)
    /// For a UI test, once per start: `-simulatorFirstRun pending` is an iPhone that has not been
    /// through these pages, `practising` one that is back from Settings.
    private static let beginAgain: Void = {
      let asked = UserDefaults.standard.string(forKey: "simulatorFirstRun")
      guard let value = asked.flatMap(FirstRun.init) else { return }
      if value == .pending { KeyboardSetup.clear() }
      UserDefaults.standard.set(value.rawValue, forKey: key)
    }()
  #endif
}
