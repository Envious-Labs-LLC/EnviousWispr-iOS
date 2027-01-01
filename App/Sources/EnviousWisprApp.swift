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
      AppRootView()
    }
    // iOS runs this when it wakes the app for the download.
    .backgroundTask(
      .urlSession(matching: { $0.hasPrefix(ModelDownload.Environment.defaultSessionName) })
    ) { name in
      await ModelDownload.eg1.handleBackgroundEvents(session: name)
    }
  }
}

private struct AppRootView: View {
  @Environment(\.scenePhase) private var scenePhase
  @State private var appearance =
    AppearanceSettingsStore(appGroup: appGroup)?.read().preference ?? .system

  var body: some View {
    // A download that an earlier run left goes on by itself, and so does a new model.
    AppView()
      .asksAboutCellularData()
      .preferredColorScheme(appearance.colorScheme)
      .onAppear { applyWindowStyle(appearance) }
      .onChange(of: appearance) { _, next in applyWindowStyle(next) }
      .onChange(of: scenePhase) { _, phase in
        if phase == .active { applyWindowStyle(appearance) }
      }
      .onReceive(NotificationCenter.default.publisher(for: UIWindow.didBecomeKeyNotification)) {
        _ in
        applyWindowStyle(appearance)
      }
      .task { await OnDevicePolish.look() }
      .task {
        appearance = AppearanceSettingsStore(appGroup: appGroup)?.read().preference ?? .system
        applyWindowStyle(appearance)
        for await _ in Announcement.appearanceChanged.posts {
          appearance = AppearanceSettingsStore(appGroup: appGroup)?.read().preference ?? .system
          applyWindowStyle(appearance)
        }
      }
  }

  @MainActor
  private func applyWindowStyle(_ preference: AppearancePreference) {
    let style = preference.userInterfaceStyle
    for scene in UIApplication.shared.connectedScenes {
      guard let windowScene = scene as? UIWindowScene else { continue }
      for window in windowScene.windows where window.overrideUserInterfaceStyle != style {
        window.overrideUserInterfaceStyle = style
      }
    }
  }
}

extension AppearancePreference {
  var colorScheme: ColorScheme? {
    switch self {
    case .system: nil
    case .light: .light
    case .dark: .dark
    }
  }

  var userInterfaceStyle: UIUserInterfaceStyle {
    switch self {
    case .system: .unspecified
    case .light: .light
    case .dark: .dark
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
