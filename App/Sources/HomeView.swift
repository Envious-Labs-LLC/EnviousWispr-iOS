import AVFAudio
import EnviousWisprDictation
import SwiftUI

/// The first page: how to talk in any app, what was said last, and how it works.
struct HomeView: View {
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.openURL) private var openURL
  @Environment(\.dynamicTypeSize) private var textSize
  @State private var microphone = AVAudioApplication.shared.recordPermission
  @State private var isKeyboardReady = KeyboardSetup.isDone
  private let languages = LanguageList.app
  @State private var practice = ""
  @FocusState private var isPractising: Bool
  /// Who polishes the next dictation, by name. Read as this page comes back and as EG-1 takes
  /// over: nothing else tells of what another page saved.
  @State private var polisher: String?
  @State private var position = ScrollPosition(idType: String.self)

  private struct Moment: Equatable {
    var phase: ScenePhase
    var practice: String
  }

  var body: some View {
    NavigationStack {
      content
        .onKeyboardGrowth(perform: showPractice)
        // The steps above come, go and get shorter while the person is in the field below them.
        .onChange(of: languages.need) { showPractice() }
        .onChange(of: isKeyboardReady) { showPractice() }
        .background(Wall())
        .foregroundStyle(Color(Palette.text))
        .navigationTitle("EnviousWispr")
        .navigationBarTitleDisplayMode(.inline)
    }
    .tint(Color(Palette.accent))
    .task {
      Announcement.keyboardIsReady.whenPosted { refresh() }
      await languages.refresh()
    }
    // The keyboard adds to the history: while the app is away, and in the practice field.
    .task(id: Moment(phase: scenePhase, practice: practice)) {
      // While someone types, only the last key counts.
      if !practice.isEmpty { try? await Task.sleep(for: .seconds(1)) }
      if scenePhase == .active, !Task.isCancelled { await PastDictations.app.refresh() }
    }
    .onChange(of: AppDictation.shared.session.isWriting) { _, isWriting in
      if !isWriting { Task { await PastDictations.app.refresh() } }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active {
        refresh()
        // Apple may have finished a download meanwhile, or thrown the files away.
        Task { await languages.refresh() }
      }
    }
  }

  private var content: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        top
        EG1SetupCard(isSetUp: microphone == .granted && isKeyboardReady)
        if microphone != .granted {
          step(
            "Microphone",
            detail: "Your audio is turned into text on this iPhone and is never sent anywhere.",
            action: microphone == .denied ? "Open Settings" : "Continue",
            perform: allowMicrophone)
        }
        if !isKeyboardReady {
          step(
            "Keyboard",
            detail:
              "In Settings, tap Keyboards, turn on EnviousWispr, then turn on Allow Full Access. iOS needs Full Access before a keyboard can use the microphone. If you land on the main Settings page, tap Apps, then EnviousWispr.",
            action: "Open Settings", perform: openSettings)
        }
        if languages.need != .nothing { LanguageStep() }
        practiceField.id("practice")
        // Until then the history is a row below.
        if PastDictations.app.all?.isEmpty == false { RecentCard() }
        pages
      }
      .scrollTargetLayout()
      .padding(16)
    }
    .scrollPosition($position)
    .scrollDismissesKeyboard(.interactively)
  }

  private var top: some View {
    VStack(spacing: 0) {
      GlowingLips().frame(width: textSize.isAccessibilitySize ? 130 : 200)
      Text("Speak anywhere you can type.")
        .font(.headline(23, like: .title2))
        .accessibilityAddTraits(.isHeader)
        .padding(.top, 22)
      if isKeyboardReady {
        Text("In any app, hold the globe key, choose EnviousWispr and tap the microphone.")
          .foregroundStyle(Color(Palette.secondaryText))
          .padding(.top, 8)
      }
      Button("Dictate", systemImage: "mic.fill") {
        Task { try? await AppDictation.shared.toggle() }
      }
      .buttonStyle(.main)
      // Or the microphone hears VoiceOver.
      .accessibilityAddTraits(.startsMediaSession)
      .padding(.top, 18)
      Group {
        if isKeyboardReady {
          Text("Or talk here, then paste your words anywhere.")
        } else {
          Text("Talk here, then paste your words anywhere.")
        }
      }
      .font(.footnote)
      .foregroundStyle(Color(Palette.secondaryText))
      .padding(.top, 10)
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity)
    .padding(.horizontal, 8)
    .padding(.vertical, 10)
  }

  private func step(
    _ title: LocalizedStringKey, detail: LocalizedStringKey, action: LocalizedStringKey,
    perform: @escaping () -> Void
  ) -> some View {
    Card {
      Text(title).font(.headline).accessibilityAddTraits(.isHeader)
      Text(detail).font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
      Button(action, action: perform).buttonStyle(.second).padding(.top, 6)
    }
  }

  private var pages: some View {
    Card(spacing: 0) {
      if PastDictations.app.all?.isEmpty != false {
        page("History", symbol: "clock.arrow.circlepath") { HistoryView() }
        CardLine()
      }
      page(
        "Cleanup and AI polish", symbol: "sparkles",
        value: polisher.map { Text(verbatim: $0) } ?? Text("Off")
      ) { PolishView() }
      CardLine()
      page(
        "Speech language", symbol: "character.bubble",
        value: Text(verbatim: languages.current.nameInApp)
      ) { LanguageView() }
      CardLine()
      page("Dictionary", symbol: "character.book.closed") { DictionaryView() }
      CardLine()
      page("Typing", symbol: "keyboard") { TypingView() }
      CardLine()
      page("Help and privacy", symbol: "questionmark.circle") { HelpView() }
    }
    .onAppear(perform: readPolisher)
    .onChange(of: OnDevicePolish.choice.choice) { readPolisher() }
  }

  /// EG-1 once it is on, else the company that has a key, a model and a yes.
  private func readPolisher() {
    let settings = PolishSettings(appGroup: appGroup)
    polisher = settings?.onDevice == .on ? "EG-1" : settings?.chosenModel?.provider.name
  }

  private func page(
    _ title: LocalizedStringResource, symbol: String, value: Text? = nil,
    @ViewBuilder destination: @escaping () -> some View
  ) -> some View {
    NavigationLink(destination: destination) {
      CardRow(symbol: symbol, title: Text(title), value: value)
    }
    .accessibilityIdentifier(title.key)
  }

  private var practiceField: some View {
    Card {
      Text("Try it").font(.headline).accessibilityAddTraits(.isHeader)
      Text("Tap below, hold the globe key and choose EnviousWispr, then tap the microphone.")
        .font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
      TextField("Your words appear here", text: $practice, axis: .vertical)
        .lineLimit(3...8)
        .focused($isPractising)
        .accessibilityIdentifier("practice")
        .padding(12)
        .background(Color(Palette.field), in: .rect(cornerRadius: 16))
    }
  }

  private func showPractice() {
    if isPractising { withAnimation { position.scrollTo(id: "practice", anchor: .bottom) } }
  }

  private func refresh() {
    microphone = AVAudioApplication.shared.recordPermission
    isKeyboardReady = KeyboardSetup.isDone
  }

  private func allowMicrophone() {
    guard microphone == .undetermined else { return openSettings() }
    Task {
      _ = await AVAudioApplication.requestRecordPermission()
      refresh()
    }
  }

  private func openSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
  }
}

#Preview { HomeView() }
