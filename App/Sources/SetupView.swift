import AVFAudio
import EnviousWisprDictation
import SwiftUI

/// Everything a person needs before their first dictation, and a place to try it.
struct SetupView: View {
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.openURL) private var openURL
  @Environment(\.dynamicTypeSize) private var textSize
  @State private var microphone = AVAudioApplication.shared.recordPermission
  @State private var isKeyboardReady = KeyboardSetup.isDone
  private let languages = LanguageList.app
  @State private var practice = ""
  @FocusState private var isPractising: Bool
  @State private var position = ScrollPosition(idType: String.self)

  var body: some View {
    NavigationStack {
      scrollingSteps
        .onKeyboardGrowth(perform: showPractice)
        // The steps above come, go and get shorter while the person is in the field below them.
        .onChange(of: languages.need) { showPractice() }
        .onChange(of: isKeyboardReady) { showPractice() }
        // Also when the Action button started it and iOS had to open the app.
        .onChange(of: AppDictation.shared.session.isRecording, initial: true) { _, isRecording in
          if isRecording { showDictation() }
        }
        // The words make the card taller.
        .onChange(of: AppDictation.shared.words) { _, words in
          if words != nil, !position.isPositionedByUser { keepDictationInView() }
        }
        // Turning the iPhone keeps how far the page is scrolled, which leaves the card behind.
        .onScrollGeometryChange(for: CGFloat.self) {
          $0.containerSize.width
        } action: { _, _ in
          keepDictationInView()
        }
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
    .onChange(of: scenePhase) { _, phase in
      if phase == .active {
        refresh()
        // Apple may have finished a download meanwhile, or thrown the files away.
        Task { await languages.refresh() }
      }
    }
  }

  private var scrollingSteps: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        VStack(spacing: 24) {
          Lips().frame(width: textSize.isAccessibilitySize ? 130 : 190)
          Text("Speak anywhere you can type.")
            .font(.headline(23, like: .title2))
            .multilineTextAlignment(.center)
            .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        step(
          "Microphone", isDone: microphone == .granted,
          detail: "Your audio is turned into text on this iPhone and is never sent anywhere.",
          action: microphone == .denied ? "Open Settings" : "Continue",
          perform: allowMicrophone)
        step(
          "Keyboard", isDone: isKeyboardReady,
          detail:
            "In Settings, tap Keyboards, turn on EnviousWispr, then turn on Allow Full Access. iOS needs Full Access before a keyboard can use the microphone. If you land on the main Settings page, tap Apps, then EnviousWispr.",
          action: "Open Settings", perform: openSettings)
        if languages.need != .nothing { LanguageStep() }
        practiceField.id("practice")
        DictateCard().id("dictate")
        pages
      }
      .scrollTargetLayout()
      .padding(16)
    }
    .scrollPosition($position)
    .scrollDismissesKeyboard(.interactively)
  }

  private func step(
    _ title: LocalizedStringKey, isDone: Bool, detail: LocalizedStringKey,
    action: LocalizedStringKey, perform: @escaping () -> Void
  ) -> some View {
    Card {
      CardTitle(title: Text(title), note: isDone ? "Done" : nil) {
        if isDone {
          Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(Palette.accent))
        }
      }
      .accessibilityAddTraits(.isHeader)
      if !isDone {
        Text(detail).font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
        Button(action, action: perform).buttonStyle(.main)
      }
    }
  }

  private var pages: some View {
    Card(spacing: 0) {
      page("History", symbol: "clock.arrow.circlepath") { HistoryView() }
      CardLine()
      page("Cleanup and AI polish", symbol: "sparkles") { PolishView() }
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

  private func showDictation() {
    // In the largest text the card is taller than the screen, and what to tap and read is at its end.
    let anchor: UnitPoint = textSize.isAccessibilitySize ? .bottom : .center
    withAnimation { position.scrollTo(id: "dictate", anchor: anchor) }
  }

  /// While a dictation runs the card comes back after any turn. What it shows afterwards comes back
  /// only if the person has not scrolled on.
  private func keepDictationInView() {
    let dictation = AppDictation.shared
    let session = dictation.session
    let isRunning = session.isRecording || session.isWriting
    let isShown = session.phase != .idle || dictation.words != nil
    if !isPractising, isRunning || (isShown && !position.isPositionedByUser) { showDictation() }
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

#Preview { SetupView() }
