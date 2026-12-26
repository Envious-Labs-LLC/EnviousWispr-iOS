import AppIntents
import SwiftUI

@main struct EnviousWisprApp: App {
  /// Also runs when the Action button or Control Center starts the app without showing it.
  init() {
    AppDictation.shared.prepare()
    OnDevicePolish.start()
  }

  var body: some Scene {
    WindowGroup { SetupView() }
  }
}

/// Puts dictation in Shortcuts, Siri and the Action button's list without any setup.
struct EnviousWisprShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: DictateIntent(), phrases: ["Dictate with \(.applicationName)"],
      shortTitle: "Dictate", systemImageName: "mic.fill")
  }
}
