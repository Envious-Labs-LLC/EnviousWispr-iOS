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
  @State private var language = SpeechLanguage.Readiness.ready
  @State private var practice = ""
  @FocusState private var isPractising: Bool

  var body: some View {
    NavigationStack {
      ScrollViewReader { page in
        scrollingSteps
          // A keyboard comes up in steps, and iOS follows only the first.
          .onScrollGeometryChange(for: CGFloat.self) {
            $0.contentInsets.bottom
          } action: { before, now in
            // Not while a finger drags the keyboard away.
            if now > before { showPractice(on: page) }
          }
          // The steps above come, go and get shorter while the person is in the field below them.
          .onChange(of: language) { showPractice(on: page) }
          .onChange(of: isKeyboardReady) { showPractice(on: page) }
          // Also when the Action button started it and iOS had to open the app.
          .onChange(of: AppDictation.shared.session.isRecording, initial: true) { _, isRecording in
            if isRecording { withAnimation { page.scrollTo("dictate", anchor: .center) } }
          }
      }
      .background(Color(Palette.background))
      .foregroundStyle(Color(Palette.text))
      .navigationTitle("EnviousWispr")
      // The large title does not fit in the largest text.
      .navigationBarTitleDisplayMode(textSize.isAccessibilitySize ? .inline : .large)
    }
    .tint(Color(Palette.accent))
    .task {
      Announcement.keyboardIsReady.whenPosted { refresh() }
      language = await SpeechLanguage.readiness(of: .current)
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { refresh() }
    }
  }

  private var scrollingSteps: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text("Speak anywhere you can type.")
          .font(.title2.weight(.semibold))
        step(
          "Microphone", isDone: microphone == .granted,
          detail: "Your audio is turned into text on this iPhone and never leaves it.",
          action: microphone == .denied ? "Open Settings" : "Allow",
          perform: allowMicrophone)
        step(
          "Keyboard", isDone: isKeyboardReady,
          detail:
            "In Settings, tap Keyboards, turn on EnviousWispr, then turn on Allow Full Access. iOS needs Full Access before a keyboard can use the microphone. If you land on the main Settings page, tap Apps, then EnviousWispr.",
          action: "Open Settings", perform: openSettings)
        if language != .ready { languageStep }
        practiceField.id("practice")
        DictateCard().id("dictate")
        page("History", detail: "What you dictated, to copy, write again or delete.") {
          HistoryView()
        }
        page(
          "Dictionary", isOptional: true,
          detail: "Names and words EnviousWispr should spell your way."
        ) { DictionaryView() }
        page("Typing", detail: "Autocorrect, capitals, the double space period and vibration.") {
          TypingView()
        }
        page(
          "AI polish", isOptional: true,
          detail:
            "Turn what you said into clean writing, with your own OpenAI, Gemini or Claude key."
        ) { PolishView() }
        NavigationLink("Acknowledgements") { AcknowledgementsView() }
          .font(.footnote)
          .foregroundStyle(Color(Palette.accent))
      }
      .padding(20)
    }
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
        Button(action, action: perform)
          .buttonStyle(.borderedProminent)
          .foregroundStyle(Color(Palette.onAccent))
      }
    }
  }

  private var languageStep: some View {
    Card {
      Text("Speech language").font(.headline).accessibilityAddTraits(.isHeader)
      switch language {
      case .unsupported:
        Text("This iPhone cannot turn speech into text in your language yet.")
      case .downloading:
        ProgressView("Downloading from Apple")
      case .needsDownload:
        Text("Apple's speech files for your language need to download once.")
        Button("Download", action: installLanguage)
          .buttonStyle(.borderedProminent)
          .foregroundStyle(Color(Palette.onAccent))
      case .ready:
        EmptyView()
      }
    }
  }

  private func page(
    _ title: LocalizedStringResource, isOptional: Bool = false, detail: LocalizedStringKey,
    @ViewBuilder destination: @escaping () -> some View
  ) -> some View {
    NavigationLink(destination: destination) {
      Card {
        CardTitle(title: Text(title), note: isOptional ? "Optional" : nil) {
          Image(systemName: "chevron.right").foregroundStyle(Color(Palette.secondaryText))
        }
        Text(detail).font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
      }
      .multilineTextAlignment(.leading)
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
        .background(Color(Palette.background), in: .rect(cornerRadius: 12))
    }
  }

  private func showPractice(on page: ScrollViewProxy) {
    if isPractising { withAnimation { page.scrollTo("practice", anchor: .bottom) } }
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

  private func installLanguage() {
    language = .downloading
    Task {
      try? await SpeechLanguage.install(.current)
      language = await SpeechLanguage.readiness(of: .current)
    }
  }

  private func openSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
  }
}

#Preview { SetupView() }
