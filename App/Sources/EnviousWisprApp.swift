import AppIntents
import EnviousWisprCore
import EnviousWisprModels
import SwiftUI
import UIKit
import UniformTypeIdentifiers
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
    DictationCommands.copyLastDictation = {
      let text = try await Task.detached(priority: .userInitiated) {
        try DictationHistory(appGroup: appGroup)?
          .latestDelivered(includingClipboardReady: true)?
          .displayText
      }.value
      guard let text else { return false }
      UIPasteboard.general.setItems(
        [[UTType.plainText.identifier: text]],
        options: [.localOnly: true]
      )
      return true
    }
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

struct AppearanceControl {
  var preference: AppearancePreference
  var problem: String?
  var select: @MainActor (AppearancePreference) -> Void
}

private struct AppearanceControlKey: EnvironmentKey {
  static let defaultValue = AppearanceControl(preference: .system, problem: nil) { _ in }
}

extension EnvironmentValues {
  var appearanceControl: AppearanceControl {
    get { self[AppearanceControlKey.self] }
    set { self[AppearanceControlKey.self] = newValue }
  }
}

private struct AppRootView: View {
  @Environment(\.scenePhase) private var scenePhase
  private let store = AppearanceSettingsStore(appGroup: appGroup)
  private let incoming = IncomingAudioFile.shared
  @State private var appearance =
    AppearanceSettingsStore(appGroup: appGroup)?.read().preference ?? .system
  @State private var appearanceProblem: String?

  private var isShowingIncomingError: Binding<Bool> {
    Binding(
      get: { incoming.errorMessage != nil },
      set: { if !$0 { incoming.clearError() } }
    )
  }

  var body: some View {
    // A download that an earlier run left goes on by itself, and so does a new model.
    AppView()
      .asksAboutCellularData()
      .environment(
        \.appearanceControl,
        AppearanceControl(
          preference: appearance, problem: appearanceProblem, select: selectAppearance)
      )
      .preferredColorScheme(appearance.colorScheme)
      .onOpenURL { url in
        incoming.handle(url)
      }
      .onAppear {
        applyWindowStyle(appearance)
        #if targetEnvironment(simulator)
          incoming.triggerSimulatorOpenAudioIfRequested(requireActiveRecording: false)
        #endif
      }
      .onChange(of: scenePhase) { _, phase in
        if phase == .active { applyWindowStyle(appearance) }
      }
      #if targetEnvironment(simulator)
        .onChange(of: AppDictation.shared.session.isRecording) { _, isRecording in
          if isRecording {
            incoming.triggerSimulatorOpenAudioIfRequested(requireActiveRecording: true)
          }
        }
      #endif
      .onReceive(NotificationCenter.default.publisher(for: UIWindow.didBecomeKeyNotification)) {
        _ in
        applyWindowStyle(appearance)
      }
      .closesForDictation(isShowingIncomingError)
      .alert("Could not open file", isPresented: isShowingIncomingError) {
        Button("OK", role: .cancel) {
          incoming.clearError()
        }
      } message: {
        if let errorMessage = incoming.errorMessage {
          Text(errorMessage)
        }
      }
      .task { await OnDevicePolish.look() }
      .task {
        try? await Task.sleep(for: .seconds(2))
        if !Task.isCancelled {
          incoming.sweepOrphansOnLaunch()
        }
      }
  }

  @MainActor
  private func selectAppearance(_ next: AppearancePreference) {
    guard next != appearance else { return }
    do {
      guard let store else { throw CocoaError(.fileNoSuchFile) }
      try store.write(AppearanceSettings(preference: next))
      appearance = next
      appearanceProblem = nil
      applyWindowStyle(next)
      Announcement.appearanceChanged.post()
    } catch {
      appearanceProblem = String(localized: "Could not save. Try again.")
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
}

/// Puts dictation in Shortcuts, Siri and the Action button's list without any setup.
struct EnviousWisprShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: DictateIntent(), phrases: ["Dictate with \(.applicationName)"],
      shortTitle: "Dictate", systemImageName: "mic.fill")
    AppShortcut(
      intent: DictateWithoutPolishIntent(),
      phrases: ["Dictate without AI polish with \(.applicationName)"],
      shortTitle: "Dictate without AI polish", systemImageName: "mic")
    AppShortcut(
      intent: CopyLastDictationIntent(),
      phrases: [
        "Copy last dictation with \(.applicationName)",
        "Copy my last dictation from \(.applicationName)",
      ],
      shortTitle: "Copy last dictation", systemImageName: "doc.on.doc")
  }
}
