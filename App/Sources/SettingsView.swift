import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

/// Everything that is set once, in settings panels.
struct SettingsView: View {
  var openPlace: (AppTabs.Place) -> Void = { _ in }

  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.appearanceControl) private var appearanceControl
  @Environment(\.scenePhase) private var scenePhase
  @State private var path: [SettingsSearchDestination] = []
  @State private var search = ""
  @State private var pendingScrollTarget: String?
  @State private var otherAudio =
    OtherAudioSettingsStore(appGroup: appGroup)?.read().mode ?? .pause
  @State private var otherAudioProblem: String?
  @State private var silenceStop =
    SilenceStopSettingsStore(appGroup: appGroup)?.read().delay ?? .off
  @State private var silenceStopProblem: String?
  @State private var microphonePreference =
    MicrophonePreferenceStore(appGroup: appGroup).readOrAutomatic()
  private let languages = LanguageList.app
  private let otherAudioStore = OtherAudioSettingsStore(appGroup: appGroup)
  private let silenceStopStore = SilenceStopSettingsStore(appGroup: appGroup)
  private let microphoneStore = MicrophonePreferenceStore(appGroup: appGroup)
  private static let shortVersion: String =
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

  private var trimmedSearch: String {
    search.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var searchResults: [SettingsSearchEntry] {
    SettingsSearchCatalog.search(search, hasActionButton: UIDevice.hasActionButton)
  }

  var body: some View {
    NavigationStack(path: $path) {
      ScrollViewReader { reader in
        ScrollView {
          if !trimmedSearch.isEmpty {
            SettingsSearchResultsView(results: searchResults) { entry in
              handleSearchSelection(entry)
            }
          } else {
            bentoGrid(reader: reader)
          }
        }
        .overlay {
          if !trimmedSearch.isEmpty, searchResults.isEmpty {
            ContentUnavailableView.search(text: search)
          }
        }
        .searchable(
          text: $search,
          placement: .navigationBarDrawer(displayMode: .always),
          prompt: "Search settings"
        )
        .autocorrectionDisabled()
        .background(Wall())
        .foregroundStyle(Color(Palette.text))
        .navigationTitle("Settings")
        .toolbarTitleDisplayMode(.inlineLarge)
        .announcing(appearanceControl.problem ?? otherAudioProblem ?? silenceStopProblem)
        .navigationDestination(for: SettingsSearchDestination.self) { destination in
          destinationView(for: destination)
        }
      }
    }
    .onAppear {
      refreshOtherAudio()
      refreshSilenceStop()
      refreshMicrophonePreference()
    }
    .onChange(of: path) { _, _ in
      refreshMicrophonePreference()
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active {
        refreshOtherAudio()
        refreshSilenceStop()
        refreshMicrophonePreference()
      }
    }
    .task { await languages.refresh() }
  }

  private func bentoGrid(reader: ScrollViewProxy) -> some View {
    VStack(spacing: 10) {
      anywhere
      let pair =
        textSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
      pair {
        panel(
          "Speech language", symbol: "character.bubble",
          note: Text(verbatim: languages.current.nameInApp),
          destination: .language
        )
        panel(
          "Typing", symbol: "keyboard",
          note: Text("Autocorrect, swipe, and haptics"),
          destination: .typing
        )
      }
      .fixedSize(horizontal: false, vertical: true)
      appearanceCard
        .settingsScrollID(for: .appearance)
      microphoneRow
      otherAudioCard
        .settingsScrollID(for: .otherAudio)
      silenceStopCard
        .settingsScrollID(for: .silenceStop)
      pair {
        panel(
          "Words it learns", symbol: "character.book.closed",
          note: Text("Names you fix on the keyboard"),
          destination: .selfLearning
        )
        panel(
          "Help and privacy", symbol: "questionmark.circle",
          note: Text("Your audio is never sent anywhere."),
          destination: .help
        )
      }
      .fixedSize(horizontal: false, vertical: true)
      NavigationLink(value: SettingsSearchDestination.acknowledgements) {
        Text("Acknowledgements")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(Color(Palette.accent))
          .lineLimit(1)
          .minimumScaleFactor(0.75)
          .frame(maxWidth: .infinity, minHeight: 44)
          .contentShape(.rect)
      }
    }
    .screenScrollPadding()
    .onAppear {
      guard let target = pendingScrollTarget else { return }
      pendingScrollTarget = nil
      Task { @MainActor in
        await Task.yield()
        withAnimation { reader.scrollTo(target, anchor: .center) }
      }
    }
  }

  private func handleSearchSelection(_ entry: SettingsSearchEntry) {
    search = ""
    switch entry.destination.route {
    case .scrollInline(let scrollID):
      pendingScrollTarget = scrollID
    case .switchTab(.home):
      openPlace(.home)
    case .switchTab(.dictionary):
      openPlace(.dictionary)
    case .switchTab(.aiPolish):
      openPlace(.polish)
    case .push(let destination):
      path.append(destination)
    }
  }

  @ViewBuilder private func destinationView(
    for destination: SettingsSearchDestination
  ) -> some View {
    switch destination.route {
    case .scrollInline, .switchTab:
      EmptyView()
    case .push(let pushed):
      switch pushed {
      case .anywhere:
        WhenOpened { AnywhereView() }
      case .language:
        WhenOpened { LanguageView() }
      case .typing:
        WhenOpened { TypingView() }
      case .microphone:
        WhenOpened { MicrophoneView() }
      case .selfLearning:
        WhenOpened { SelfLearningView() }
      case .setupCheck:
        WhenOpened { SetupCheckView() }
      case .bluetoothGuide:
        WhenOpened { BluetoothGuideView() }
      case .whatsNew:
        WhenOpened { WhatsNewView(version: Self.shortVersion, store: WhatsNewStore()) }
      case .transcribeFile:
        WhenOpened { TranscribeFileView() }
      case .vocabularyPacks:
        WhenOpened { VocabularyPacksView() }
      case .help:
        WhenOpened { HelpView() }
      case .acknowledgements:
        WhenOpened { AcknowledgementsView() }
      case .appearance, .otherAudio, .silenceStop, .tabHome, .tabDictionary, .tabAIPolish:
        EmptyView()
      }
    }
  }

  /// The largest of them, with a picture of where the button is.
  private var anywhere: some View {
    NavigationLink(value: SettingsSearchDestination.anywhere) {
      Card {
        if !textSize.isAccessibilitySize { ControlCenterDrawing() }
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text("Dictate from anywhere").font(.headline(20, like: .title3))
          Spacer(minLength: 4)
          navChevron
        }
        Group {
          if UIDevice.hasActionButton {
            Text("With the Action button, Control Center, or a widget.")
          } else {
            Text("With Control Center or a widget.")
          }
        }
        .font(.subheadline)
        .foregroundStyle(Color(Palette.secondaryText))
      }
      .multilineTextAlignment(.leading)
      .contentShape(.rect)
    }
    .accessibilityIdentifier("Dictate from anywhere")
  }

  private func panel(
    _ title: LocalizedStringResource, symbol: String, note: Text,
    destination: SettingsSearchDestination
  ) -> some View {
    NavigationLink(value: destination) {
      Card(spacing: 8) {
        if !textSize.isAccessibilitySize {
          HStack {
            CardSymbol(name: symbol)
            Spacer(minLength: 0)
            navChevron
          }
          Text(title).font(.headline)
        } else {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.headline)
            Spacer(minLength: 4)
            navChevron
          }
        }
        note.font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
        Spacer(minLength: 0)
      }
      .multilineTextAlignment(.leading)
      .contentShape(.rect)
    }
    .accessibilityIdentifier(title.key)
  }

  private var navChevron: some View {
    Image(systemName: "chevron.right")
      .font(.footnote.weight(.semibold))
      .foregroundStyle(Color(Palette.secondaryText))
      .accessibilityHidden(true)
  }

  private var microphoneRow: some View {
    let valueLabel =
      microphonePreference.isAutomatic
      ? String(localized: "Automatic")
      : microphonePreference.displayName
    return NavigationLink(value: SettingsSearchDestination.microphone) {
      Card(spacing: 8) {
        HStack(spacing: CardSymbol.gap) {
          if !textSize.isAccessibilitySize { CardSymbol(name: "mic") }
          VStack(alignment: .leading, spacing: 2) {
            Text("Microphone").font(.headline)
            Text(valueLabel)
              .font(.subheadline)
              .foregroundStyle(Color(Palette.secondaryText))
              .fixedSize(horizontal: false, vertical: true)
          }
          Spacer(minLength: 8)
          navChevron
        }
        .frame(minHeight: 44)
      }
      .multilineTextAlignment(.leading)
      .contentShape(.rect)
    }
    .accessibilityIdentifier("Microphone")
    .accessibilityValue(valueLabel)
  }

  private var appearanceCard: some View {
    Card(spacing: 10) {
      HStack(spacing: CardSymbol.gap) {
        if !textSize.isAccessibilitySize { CardSymbol(name: "circle.lefthalf.filled") }
        VStack(alignment: .leading, spacing: 2) {
          Text("Appearance").font(.headline)
          Text("App and keyboard look")
            .font(.subheadline)
            .foregroundStyle(Color(Palette.secondaryText))
        }
      }
      Picker(
        "Appearance",
        selection: Binding(
          get: { appearanceControl.preference },
          set: { appearanceControl.select($0) }
        )
      ) {
        Text("System").tag(AppearancePreference.system)
        Text("Light").tag(AppearancePreference.light)
        Text("Dark").tag(AppearancePreference.dark)
      }
      .pickerStyle(.segmented)
      .accessibilityIdentifier("Appearance")
      if let problem = appearanceControl.problem {
        Text(problem)
          .font(.footnote)
          .foregroundStyle(Color(Palette.problem))
      }
    }
  }

  private var otherAudioCard: some View {
    Card(spacing: 10) {
      HStack(spacing: CardSymbol.gap) {
        if !textSize.isAccessibilitySize { CardSymbol(name: "speaker.wave.2") }
        VStack(alignment: .leading, spacing: 2) {
          Text("Other audio while dictating").font(.headline)
          Group {
            if UIDevice.hasActionButton {
              Text("In the app, Action button, or widgets.\nPause, turn down, or keep playing.")
            } else {
              Text("In the app, Control Center, or widgets.\nPause, turn down, or keep playing.")
            }
          }
          .font(.subheadline)
          .foregroundStyle(Color(Palette.secondaryText))
          .fixedSize(horizontal: false, vertical: true)
        }
      }
      Menu {
        ForEach(OtherAudioMode.allCases, id: \.self) { mode in
          Button {
            selectOtherAudio(mode)
          } label: {
            Text(mode.title)
            if otherAudio == mode { Image(systemName: "checkmark") }
          }
        }
      } label: {
        HStack {
          Text(otherAudio.title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color(Palette.text))
            .multilineTextAlignment(.leading)
          Spacer(minLength: 8)
          Image(systemName: "chevron.up.chevron.down")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color(Palette.accent))
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(Color(Palette.field), in: .rect(cornerRadius: 14, style: .continuous))
        .contentShape(.rect)
      }
      .accessibilityLabel("Other audio while dictating")
      .accessibilityValue(otherAudio.title)
      .accessibilityIdentifier("Other audio while dictating")
      if let otherAudioProblem {
        Text(otherAudioProblem)
          .font(.footnote)
          .foregroundStyle(Color(Palette.problem))
      }
    }
  }

  private var silenceStopCard: some View {
    Card(spacing: 10) {
      HStack(spacing: CardSymbol.gap) {
        if !textSize.isAccessibilitySize { CardSymbol(name: "timer") }
        VStack(alignment: .leading, spacing: 2) {
          Text("Auto-stop on silence").font(.headline)
          Group {
            if UIDevice.hasActionButton {
              Text("In app, Action button, or widgets")
            } else {
              Text("In app, Control Center, or widgets")
            }
          }
          .font(.subheadline)
          .foregroundStyle(Color(Palette.secondaryText))
          .fixedSize(horizontal: false, vertical: true)
        }
      }
      Menu {
        ForEach(SilenceStopDelay.allCases) { option in
          Button {
            selectSilenceStop(option)
          } label: {
            Text(option.title)
            if silenceStop == option { Image(systemName: "checkmark") }
          }
        }
      } label: {
        HStack {
          Text(silenceStop.title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color(Palette.text))
            .multilineTextAlignment(.leading)
          Spacer(minLength: 8)
          Image(systemName: "chevron.up.chevron.down")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color(Palette.accent))
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(Color(Palette.field), in: .rect(cornerRadius: 14, style: .continuous))
        .contentShape(.rect)
      }
      .accessibilityLabel("Auto-stop on silence")
      .accessibilityValue(silenceStop.title)
      .accessibilityIdentifier("Auto-stop on silence")
      if let silenceStopProblem {
        Text(silenceStopProblem)
          .font(.footnote)
          .foregroundStyle(Color(Palette.problem))
      }
    }
  }

  private func refreshOtherAudio() {
    if let otherAudioStore {
      otherAudio = otherAudioStore.read().mode
    }
  }

  private func refreshSilenceStop() {
    if let silenceStopStore {
      silenceStop = silenceStopStore.read().delay
    }
  }

  private func refreshMicrophonePreference() {
    microphonePreference = microphoneStore.readOrAutomatic()
  }

  private func selectOtherAudio(_ next: OtherAudioMode) {
    guard next != otherAudio else { return }
    do {
      guard let otherAudioStore else { throw CocoaError(.fileNoSuchFile) }
      otherAudio = try otherAudioStore.save(next).mode
      otherAudioProblem = nil
    } catch {
      otherAudioProblem = String(localized: "Could not save. Try again.")
    }
  }

  private func selectSilenceStop(_ next: SilenceStopDelay) {
    guard next != silenceStop else { return }
    do {
      guard let silenceStopStore else { throw CocoaError(.fileNoSuchFile) }
      silenceStop = try silenceStopStore.save(next).delay
      silenceStopProblem = nil
    } catch {
      silenceStopProblem = String(localized: "Could not save. Try again.")
    }
  }
}

extension OtherAudioMode {
  fileprivate var title: String {
    switch self {
    case .pause: String(localized: "Pause")
    case .duck: String(localized: "Turn down")
    case .mix: String(localized: "Keep playing")
    }
  }
}

extension SilenceStopDelay {
  fileprivate var title: String {
    switch self {
    case .off: String(localized: "Off")
    case .twoSeconds: String(localized: "2 seconds")
    case .threeSeconds: String(localized: "3 seconds")
    case .fiveSeconds: String(localized: "5 seconds")
    }
  }
}

/// Keep it: a page made along with its link can show choices that were saved before a change.
private struct WhenOpened<Page: View>: View {
  let page: () -> Page

  var body: some View { page() }
}

extension View {
  @ViewBuilder
  fileprivate func settingsScrollID(for destination: SettingsSearchDestination) -> some View {
    if let scrollID = destination.inlineScrollID {
      id(scrollID)
    } else {
      self
    }
  }

  /// Standard outer scroll content padding with bottom clearance above the floating tab bar.
  func screenScrollPadding() -> some View {
    padding(.horizontal, 16)
      .padding(.top, 16)
      .padding(.bottom, 28)
  }
}

#Preview { SettingsView() }
