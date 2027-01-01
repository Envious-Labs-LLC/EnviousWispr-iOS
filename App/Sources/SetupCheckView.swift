import AVFAudio
import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

/// Live checklist of microphone, keyboard, speech language, and AI polish readiness.
struct SetupCheckView: View {
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.openURL) private var openURL
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.accessibilityReduceMotion) private var reducesMotion

  @State private var microphone = AVAudioApplication.shared.recordPermission
  @State private var isKeyboardReady = KeyboardSetup.isDone
  @State private var practice = ""
  @State private var polishState: PolishCardState?
  @State private var isRefreshing = false

  private let languages = LanguageList.app
  private let eg1 = OnDevicePolish.choice

  #if targetEnvironment(simulator)
    private static let resetKeyboardIfAsked: Void = {
      if UserDefaults.standard.bool(forKey: "simulatorResetKeyboardSetup") {
        KeyboardSetup.clear()
      }
    }()
  #endif

  init() {
    #if targetEnvironment(simulator)
      _ = Self.resetKeyboardIfAsked
    #endif
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        microphoneCard
        keyboardCard
        languageCard
        polishCard
      }
      .padding(16)
    }
    .scrollDismissesKeyboard(.interactively)
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationTitle("Check setup")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          Task { await refresh() }
        } label: {
          Label("Refresh", systemImage: "arrow.clockwise")
        }
        .disabled(isRefreshing)
        .accessibilityLabel("Refresh")
        .accessibilityIdentifier("setup.refresh")
      }
    }
    .task { await refresh() }
    .task {
      for await _ in Announcement.keyboardChanged.posts {
        refreshMicrophoneAndKeyboard()
      }
    }
    .task {
      let changes = NotificationCenter.default.notifications(
        named: PolishSetup.didChangeNotification)
      for await _ in changes {
        await refreshPolish()
      }
    }
    .onChange(of: scenePhase) { _, phase in
      guard phase == .active else { return }
      Task { await refresh() }
    }
    .onChange(of: eg1.choice) { _, _ in
      Task { await refreshPolish() }
    }
    .onChange(of: eg1.isReady) { _, _ in
      Task { await refreshPolish() }
    }
  }

  // MARK: - Cards

  private var microphoneCard: some View {
    let status = microphoneStatus
    return checkCard(
      symbol: "mic.fill",
      title: "Microphone",
      tone: status.tone,
      status: status.text,
      statusIdentifier: "setup.microphone.status"
    ) {
      switch microphone {
      case .granted:
        EmptyView()
      case .undetermined:
        actionButton("Allow", identifier: "setup.microphone.allow") {
          Task {
            _ = await AVAudioApplication.requestRecordPermission()
            refreshMicrophoneAndKeyboard()
          }
        }
      case .denied:
        actionButton("Open Settings", identifier: "setup.microphone.settings") {
          openAppSettings()
        }
      @unknown default:
        actionButton("Open Settings", identifier: "setup.microphone.settings") {
          openAppSettings()
        }
      }
    }
  }

  private var keyboardCard: some View {
    checkCard(
      symbol: "keyboard",
      title: "Keyboard",
      tone: isKeyboardReady ? .ready : .attention,
      status: isKeyboardReady
        ? String(localized: "Ready") : String(localized: "Not used yet"),
      statusIdentifier: "setup.keyboard.status"
    ) {
      if !isKeyboardReady {
        actionButton("Open Settings", identifier: "setup.keyboard.settings") {
          openAppSettings()
        }
      }
      PracticeField(text: $practice, prompt: "Try keyboard")
        .foregroundStyle(Color(Palette.text))
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(Palette.field), in: .rect(cornerRadius: 14, style: .continuous))
    }
  }

  private var languageCard: some View {
    let status = languageStatus
    return checkCard(
      symbol: "character.bubble",
      title: "Speech language",
      tone: status.tone,
      status: status.text,
      statusIdentifier: "setup.language.status"
    ) {
      if languages.hasRead {
        switch languages.need {
        case .nothing, .downloading:
          EmptyView()
        case .download, .failed:
          actionButton("Download", identifier: "setup.language.download") {
            Task {
              await languages.download(languages.current)
              await languages.refresh()
            }
          }
        case .unsupported:
          actionLink("Choose language", identifier: "setup.language.choose") {
            LanguageView()
          }
        }
      }
    }
  }

  private var polishCard: some View {
    let status = polishDisplay
    return checkCard(
      symbol: "sparkles",
      title: "AI polish",
      tone: status.tone,
      status: status.text,
      statusIdentifier: "setup.polish.status"
    ) {
      switch polishState {
      case .unreadable:
        actionButton("Refresh", identifier: "setup.polish.refresh") {
          Task { await refresh() }
        }
      case .incomplete:
        actionLink("Open AI polish", identifier: "setup.polish.open") {
          PolishView()
        }
      case .eg1Trouble:
        actionLink("Open AI polish", identifier: "setup.polish.open") {
          PolishView()
        }
      case .checking, .eg1Ready, .eg1Preparing, .cloudReady, .offNoKey, .offKeySaved, nil:
        EmptyView()
      }
    }
  }

  // MARK: - Card Layout

  private func checkCard<Action: View>(
    symbol: String,
    title: LocalizedStringKey,
    tone: StatusTone,
    status: String,
    statusIdentifier: String,
    @ViewBuilder action: () -> Action
  ) -> some View {
    Card(spacing: 12) {
      HStack(alignment: .top, spacing: CardSymbol.gap) {
        if CardSymbol.inset(in: textSize) > 0 {
          CardSymbol(name: symbol)
        }
        VStack(alignment: .leading, spacing: 4) {
          Text(title)
            .font(.headline)
            .foregroundStyle(Color(Palette.text))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
          statusRow(tone: tone, text: status, identifier: statusIdentifier)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      action()
    }
  }

  private func statusRow(tone: StatusTone, text: String, identifier: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      switch tone {
      case .checking:
        ProgressView()
          .controlSize(.small)
      case .ready:
        Image(systemName: "checkmark.circle.fill")
          .foregroundStyle(Color(Palette.on))
          .accessibilityHidden(true)
      case .attention:
        Image(systemName: "exclamationmark.circle.fill")
          .foregroundStyle(Color(Palette.accent))
          .accessibilityHidden(true)
      case .problem:
        Image(systemName: "exclamationmark.triangle.fill")
          .foregroundStyle(Color(Palette.problem))
          .accessibilityHidden(true)
      case .neutral:
        Image(systemName: "minus.circle")
          .foregroundStyle(Color(Palette.secondaryText))
          .accessibilityHidden(true)
      }
      Text(verbatim: text)
        .font(.subheadline)
        .foregroundStyle(tone == .problem ? Color(Palette.problem) : Color(Palette.secondaryText))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier(identifier)
    }
  }

  private func actionButton(
    _ title: LocalizedStringKey, identifier: String, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      actionLabel(title)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(identifier)
  }

  private func actionLink<Destination: View>(
    _ title: LocalizedStringKey, identifier: String,
    @ViewBuilder destination: () -> Destination
  ) -> some View {
    NavigationLink {
      destination()
    } label: {
      actionLabel(title)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(identifier)
  }

  private func actionLabel(_ title: LocalizedStringKey) -> some View {
    Text(title)
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(Color(Palette.onButton))
      .multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 18)
      .padding(.vertical, 10)
      .frame(minHeight: 44)
      .background(Color(Palette.button), in: .capsule)
      .contentShape(.capsule)
  }

  // MARK: - Status Computation

  private enum StatusTone: Equatable {
    case checking
    case ready
    case attention
    case problem
    case neutral
  }

  private enum PolishCardState: Equatable {
    case checking
    case eg1Ready
    case eg1Preparing
    case eg1Trouble
    case cloudReady(CloudPolishProvider)
    case incomplete(PolishSetup.IncompleteReason)
    case unreadable
    case offNoKey
    case offKeySaved
  }

  private var microphoneStatus: (tone: StatusTone, text: String) {
    switch microphone {
    case .granted:
      (.ready, String(localized: "Allowed"))
    case .undetermined:
      (.attention, String(localized: "Not asked"))
    case .denied:
      (.problem, String(localized: "Turned off"))
    @unknown default:
      (.problem, String(localized: "Turned off"))
    }
  }

  private var languageStatus: (tone: StatusTone, text: String) {
    guard languages.hasRead else {
      return (.checking, String(localized: "Checking..."))
    }
    let name = languages.current.nameInApp
    switch languages.need {
    case .nothing:
      return (.ready, String(localized: "Ready (\(name))"))
    case .downloading:
      return (.checking, String(localized: "Downloading..."))
    case .download:
      return (.attention, String(localized: "Needs download (\(name))"))
    case .failed(let problem):
      return (.problem, problem.explanation)
    case .unsupported:
      return (.problem, String(localized: "Not available for \(name)"))
    }
  }

  private var polishDisplay: (tone: StatusTone, text: String) {
    switch polishState {
    case .checking, nil:
      (.checking, String(localized: "Checking..."))
    case .eg1Ready:
      (.ready, String(localized: "Ready (On-device EG-1)"))
    case .eg1Preparing:
      (.checking, String(localized: "Preparing on-device EG-1"))
    case .eg1Trouble:
      (.problem, EG1Words.couldNotStart)
    case .cloudReady(let provider):
      (.ready, String(localized: "Ready (\(provider.name))"))
    case .incomplete(let reason):
      switch reason {
      case .missingKey:
        (.problem, String(localized: "Needs API key"))
      case .missingModel:
        (.attention, String(localized: "Choose a model"))
      case .missingConsent:
        (.attention, String(localized: "Needs permission to send text"))
      }
    case .unreadable:
      (.problem, String(localized: "Keychain unavailable. Unlock iPhone and refresh."))
    case .offNoKey:
      (.neutral, String(localized: "Off (using on-device cleanup)"))
    case .offKeySaved:
      (.neutral, String(localized: "Off (key saved)"))
    }
  }

  // MARK: - Refresh

  private func refresh() async {
    isRefreshing = true
    defer { isRefreshing = false }
    refreshMicrophoneAndKeyboard()
    await languages.refresh()
    await refreshPolish()
  }

  private func refreshMicrophoneAndKeyboard() {
    let mic = AVAudioApplication.shared.recordPermission
    let keyboard = KeyboardSetup.isDone
    withAnimation(reducesMotion ? nil : .snappy) {
      microphone = mic
      isKeyboardReady = keyboard
    }
  }

  private func refreshPolish() async {
    #if targetEnvironment(simulator)
      if UserDefaults.standard.bool(forKey: "simulatorSetupUnreadableKeychain") {
        withAnimation(reducesMotion ? nil : .snappy) {
          polishState = .unreadable
        }
        return
      }
    #endif

    if ModelOffer.isOn {
      if eg1.isChosen {
        let next: PolishCardState =
          eg1.trouble != nil ? .eg1Trouble : (eg1.isReady ? .eg1Ready : .eg1Preparing)
        withAnimation(reducesMotion ? nil : .snappy) {
          polishState = next
        }
        return
      }
      if eg1.choice != nil {
        let next: PolishCardState = eg1.trouble != nil ? .eg1Trouble : .eg1Preparing
        withAnimation(reducesMotion ? nil : .snappy) {
          polishState = next
        }
        return
      }
    }

    // Read non-Sendable PolishSettings on @MainActor before async Keychain IPC.
    let suite = UserDefaults(suiteName: appGroup)
    let settings = PolishSettings(appGroup: appGroup)
    let activeProvider = settings?.provider
    let keys = PolishKeys(appGroup: appGroup)
    let status = await PolishSetup.currentStatus(settings: settings, keys: keys, defaults: suite)
    guard !Task.isCancelled else { return }

    let next: PolishCardState
    if status.unreadable != nil {
      next = .unreadable
    } else if let incomplete = status.incomplete {
      next = .incomplete(incomplete)
    } else if let activeProvider {
      next = .cloudReady(activeProvider)
    } else {
      switch await PolishSetup.cloudKeyAbsence(keys: keys) {
      case nil:
        next = .unreadable
      case true:
        next = .offNoKey
      case false:
        next = .offKeySaved
      }
    }

    guard !Task.isCancelled else { return }
    withAnimation(reducesMotion ? nil : .snappy) {
      polishState = next
    }
  }

  private func openAppSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) {
      openURL(url)
    }
  }
}

#Preview { NavigationStack { SetupCheckView() } }
