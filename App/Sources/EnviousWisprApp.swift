import AppIntents
import EnviousWisprCore
import EnviousWisprModels
import SwiftUI
#if targetEnvironment(simulator) && DEBUG
  import EnviousWisprDictation
#endif

@main struct EnviousWisprApp: App {
  /// Also runs when the Action button or Control Center starts the app without showing it.
  init() {
    #if targetEnvironment(simulator)
      FocusLog.watch()
      #if DEBUG
        if let shared = UserDefaults(suiteName: appGroup) {
          SimulatorSpeechScript.loadFromProcess(into: shared)
        }
      #endif
    #endif
    #if TESTER
      TesterCrashes.start()
    #else
      TesterTraces.remove()
    #endif
    AppDictation.shared.prepare()
    OnDevicePolish.start()
    AppTabs.setTitleLetters()
    Task.detached(priority: .utility) {
      _ = try? SnippetStore(appGroup: appGroup)?.loadOrSeedStarters()
    }
  }

  var body: some Scene {
    #if TESTER
      scene.backgroundTask(
        .urlSession(matching: { $0.hasPrefix(TesterReports.sessionPrefix) })
      ) { name in
        await TesterReports.handleBackgroundEvents(session: name)
      }
    #else
      scene
    #endif
  }

  private var scene: some Scene {
    WindowGroup {
      // A download that an earlier run left goes on by itself, and so does a new model.
      AppView()
        .asksAboutCellularData()
        .task { await OnDevicePolish.look() }
    }
    // iOS runs this when it wakes the app for the download.
    .backgroundTask(
      .urlSession(matching: { $0.hasPrefix(ModelDownload.Environment.defaultSessionName) })
    ) { name in
      await ModelDownload.eg1.handleBackgroundEvents(session: name)
    }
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
