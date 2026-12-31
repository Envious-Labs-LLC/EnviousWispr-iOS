import AVFAudio
import EnviousWisprDictation
import SwiftUI

/// The pages that lead a new person to their first words. They speak them with the keyboard itself,
/// as they will in every other app.
struct FirstRunView: View {
  private enum Page {
    case hello, keyboard
    /// The last three are one chat, and the field in it stays while the words around it change.
    case open, speak, done
  }

  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.openURL) private var openURL
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.verticalSizeClass) private var height
  @AppStorage(FirstRun.key) private var firstRun = FirstRun.pending
  @State private var microphone = AVAudioApplication.shared.recordPermission
  @State private var isKeyboardReady = KeyboardSetup.isDone
  private let languages = LanguageList.app
  private let dictation = AppDictation.shared

  /// Holds the keyboard page until Settings is over the app. The next page would otherwise flash
  /// by and raise a keyboard on the way.
  @State private var isOpeningSettings = false
  @State private var practice = ""
  @State private var practiceChangedAt = Date.distantPast
  @FocusState private var isPractising: Bool
  #if targetEnvironment(simulator)
    @FocusState private var strayFocus: Bool
  #endif
  /// What our keyboard last wrote about where it is.
  @State private var keyboard = KeyboardState.Screen.gone
  /// Our keyboard typed dictated words into the field. Words typed by hand, and words still waiting
  /// behind Insert or turned down, do not count.
  @State private var hasSpoken = false

  @State private var isAskingForHelp = false
  @State private var isChoosingLanguage = false

  private var page: Page {
    if microphone != .granted { return .hello }
    if isOpeningSettings { return .keyboard }
    if firstRun == .pending, !isKeyboardReady { return .keyboard }
    if hasSpoken { return .done }
    return keyboard == .gone ? .open : .speak
  }

  /// No room for the pictures, and the buttons scroll with the page.
  private var isCramped: Bool { textSize.isAccessibilitySize || height == .compact }

  var body: some View {
    NavigationStack {
      Group {
        switch page {
        case .hello: helloPage
        case .keyboard: keyboardPage
        case .open, .speak, .done: practicePage
        }
      }
      .background(Wall())
      .foregroundStyle(Color(Palette.text))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        // Always there: not everyone can talk just now.
        if page == .open || page == .speak {
          ToolbarItem(placement: .topBarLeading) {
            Button("Not now", action: finish).font(.subheadline.weight(.semibold))
          }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button("Help", systemImage: "questionmark") { isAskingForHelp = true }
        }
      }
    }
    .tint(Color(Palette.accent))
    .sheet(isPresented: $isAskingForHelp) { ClosableSheet { HelpView() } }
    .sheet(isPresented: $isChoosingLanguage) { ClosableSheet { LanguageView() } }
    // A dictation from the Action button covers these pages, not the other way round.
    .closesForDictation($isAskingForHelp)
    .closesForDictation($isChoosingLanguage)
    // A keyboard that iOS ended may never have written that it left.
    .onAppear { KeyboardState.note(.gone) }
    .task {
      for await _ in Announcement.keyboardChanged.posts { look() }
    }
    .onChange(of: practice) {
      practiceChangedAt = Date()
      look()
    }
    .task { await languages.refresh() }
    .onChange(of: scenePhase) { _, phase in
      guard phase == .active else { return }
      isOpeningSettings = false
      microphone = AVAudioApplication.shared.recordPermission
      look()
      Task { await languages.refresh() }
    }
  }

  // MARK: - What it does

  private var helloPage: some View {
    let isRefused = microphone == .denied
    return SetupPage(step: 1) { scale in
      if !isCramped { KeyboardDemo(scale: scale) }
      // The website's own headline.
      title("Talk naturally.\nCapture perfectly.", size: 34)
      if isRefused {
        secondary("Allow the microphone for EnviousWispr in Settings.").padding(.top, 14)
      }
    } foot: {
      Label("Your voice never leaves your phone.", systemImage: "lock.fill")
        .font(.subheadline)
        .foregroundStyle(Color(Palette.secondaryText))
        .padding(.bottom, 10)
      Button(isRefused ? "Open Settings" : "Continue", action: allowMicrophone)
        .buttonStyle(.main)
      // The keyboard also types without it.
      if isRefused { quiet("Not now", action: finish) }
    }
  }

  private func progress(_ need: LanguageList.Need) -> Double? {
    if case .downloading(let progress) = need { progress ?? 0 } else { nil }
  }

  // MARK: - The keyboard

  private var keyboardPage: some View {
    SetupPage(step: 2) { _ in
      title("Turn on the keyboard")
      SettingsFilm().padding(.top, 28)
      secondary("Full Access lets the keyboard use your mic.").padding(.top, 20)
    } foot: {
      Button("Open Settings") {
        // Saved first: iOS may end the app while the person is in Settings.
        isOpeningSettings = true
        firstRun = .practising
        openSettings()
      }
      .buttonStyle(.main)
      quiet("Not now", action: finish)
    }
  }

  // MARK: - The first words with the keyboard

  private var practicePage: some View {
    VStack(spacing: 0) {
      Dashes(step: 3)
      ScrollView {
        VStack(spacing: 14) {
          ChatBubble(from: .friend, words: Text("Where are you? We\u{2019}re about to order!"))
          if page == .done {
            ChatBubble(from: .me, words: Text(verbatim: practice))
              .transition(.scale(scale: 0.6, anchor: .bottomTrailing).combined(with: .opacity))
            ChatBubble(from: .friend, words: Text("On it. See you soon!"))
          }
          if isCramped, page != .done { practiceFoot }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
      }
      .defaultScrollAnchor(.bottom)
      .scrollDismissesKeyboard(.never)
    }
    .safeAreaBar(edge: .bottom) {
      if page == .done {
        Button("Done", action: finish).buttonStyle(.main).padding(.horizontal, 24)
          .padding(.bottom, 4)
      } else if !isCramped {
        practiceFoot.padding(.horizontal, 16).padding(.bottom, 8)
      }
    }
    .animation(.snappy, value: page)
    .task {
      isPractising = true
      // A message from the keyboard can come late or never, so the page also looks for itself.
      while !hasSpoken {
        look()
        do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
      }
    }
    // Turning the iPhone moves the field, and the keyboard would close with the old one.
    .onChange(of: isCramped) { isPractising = true }
    .onChange(of: dictation.page == .closed) { _, isClosed in
      if isClosed, !hasSpoken { isPractising = true }
    }
    .onChange(of: isChoosingLanguage) { _, isOpen in
      if !isOpen, !hasSpoken { isPractising = true }
    }
  }

  /// The field, and right above the keys the one thing to do with them.
  private var practiceFoot: some View {
    VStack(spacing: 10) {
      languageFirst
      PracticeField(text: $practice, prompt: "Message")
        .focused(practiceFocus)
        .padding(14)
        .background(Color(Palette.field), in: .rect(cornerRadius: 24, style: .continuous))
      let layout =
        textSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
      if page == .speak {
        layout {
          // Whoever speaks another one has to see that before they talk.
          if keyboard != .busy { languageChip }
          Spacer(minLength: 0)
          if languages.need == .nothing {
            // Points at the microphone above the keys.
            Label(
              keyboard == .busy ? "Tap the check when done" : "Tap the mic and speak",
              systemImage: "arrow.down"
            )
            .coaching()
          }
        }
        // Any larger, and on a small iPhone the keys cover the end of it.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
      } else {
        layout {
          Text("Hold \(Image(systemName: "globe")) and choose EnviousWispr")
            .coaching()
            .accessibilityLabel("Hold the globe key and choose EnviousWispr")
          Spacer(minLength: 0)
          Button("Not in the list?") {
            // The mark was wrong: the keyboard is off, or gone again.
            KeyboardSetup.clear()
            isKeyboardReady = false
            firstRun = .pending
          }
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Color(Palette.accent))
          .frame(minHeight: 44)
        }
      }
    }
  }

  /// Without its speech files the microphone above the keys cannot write anything. Nothing is
  /// downloaded before a tap: it may be on mobile data.
  @ViewBuilder private var languageFirst: some View {
    let current = languages.current
    let need = languages.need
    if case .failed(let problem) = need {
      Text(problem.explanation).foregroundStyle(Color(Palette.problem))
    }
    switch need {
    case .nothing:
      EmptyView()
    case .unsupported:
      Button("Choose a language") { isChoosingLanguage = true }.buttonStyle(.main)
    case .download, .downloading, .failed:
      DownloadButton(title: "Download \(current.shortName)", progress: progress(need)) {
        Task { await languages.download(current) }
      }
    }
  }

  private var languageChip: some View {
    Button {
      isChoosingLanguage = true
    } label: {
      HStack(spacing: 6) {
        Text(verbatim: languages.current.shortName)
        Image(systemName: "chevron.up.chevron.down").font(.footnote)
      }
      .font(.subheadline.weight(.semibold))
      .padding(.horizontal, 14)
      .frame(minHeight: 44)
      .background(Color(Palette.surface), in: .capsule)
    }
    .buttonStyle(.plain)
    .foregroundStyle(Color(Palette.accent))
    .accessibilityLabel("Language: \(languages.current.nameInApp)")
  }

  private var practiceFocus: FocusState<Bool>.Binding {
    #if targetEnvironment(simulator)
      // For a UI test, `-simulatorNoFocusState YES`: the field takes typing and the page is never
      // told that it has the focus.
      if UserDefaults.standard.bool(forKey: "simulatorNoFocusState") { return $strayFocus }
    #endif
    return $isPractising
  }

  // MARK: - Parts

  private func title(_ words: LocalizedStringKey, size: CGFloat = 28) -> some View {
    Text(words)
      .font(.headline(size, like: .title))
      // Any larger, and a word of it no longer fits across a small iPhone.
      .dynamicTypeSize(...DynamicTypeSize.accessibility3)
      // Never cut short to make room for a picture.
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityAddTraits(.isHeader)
      .padding(.top, 26)
  }

  private func secondary(_ words: LocalizedStringKey) -> some View {
    Text(words)
      .fixedSize(horizontal: false, vertical: true)
      .foregroundStyle(Color(Palette.secondaryText))
  }

  /// A way past a page, said quietly.
  private func quiet(_ words: LocalizedStringKey, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(words)
        .font(.subheadline.weight(.semibold))
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(.rect)
    }
    .foregroundStyle(Color(Palette.accent))
  }

  // MARK: - What happens

  /// Reads what the keyboard wrote and what stands in the field. In whatever order, and however
  /// often this is asked, the answer is what holds now.
  private func look() {
    isKeyboardReady = KeyboardSetup.isDone
    keyboard = KeyboardState.screen
    if !practice.isEmpty, KeyboardState.typedDictation(intoFieldChangedAt: practiceChangedAt) {
      hasSpoken = true
      isPractising = false
    }
  }

  private func finish() { firstRun = .finished }

  private func allowMicrophone() {
    guard microphone == .undetermined else { return openSettings() }
    Task {
      _ = await AVAudioApplication.requestRecordPermission()
      microphone = AVAudioApplication.shared.recordPermission
    }
  }

  private func openSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
  }
}

extension View {
  /// The one thing to do now, close to where it is done.
  fileprivate func coaching() -> some View {
    font(.subheadline.weight(.semibold))
      .foregroundStyle(Color(Palette.onButton))
      .padding(.horizontal, 14)
      .padding(.vertical, 9)
      .background(Color(Palette.button), in: .rect(cornerRadius: 20, style: .continuous))
  }
}

/// A page before the practice field: the dashes, what it is about, and the one thing to do at the
/// bottom, which scrolls with the page when the text is too large to hold it there.
private struct SetupPage<Content: View, Foot: View>: View {
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.verticalSizeClass) private var height
  let step: Int
  /// Told how large to draw the picture, as a share of its full size.
  @ViewBuilder let content: (CGFloat) -> Content
  @ViewBuilder let foot: Foot

  var body: some View {
    if textSize.isAccessibilitySize || height == .compact {
      ScrollView {
        VStack(spacing: 0) {
          column(1)
          VStack(spacing: 4) { foot }.padding(.horizontal, 24).padding(.top, 8)
        }
      }
    } else {
      // The picture gives way before the space above the buttons does.
      ViewThatFits(in: .vertical) {
        column(1)
        column(0.75)
        column(0.5)
        ScrollView { column(0.5) }.scrollBounceBehavior(.basedOnSize)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      .safeAreaBar(edge: .bottom) {
        VStack(spacing: 4) { foot }.padding(.horizontal, 24).padding(.bottom, 4)
      }
    }
  }

  private func column(_ scale: CGFloat) -> some View {
    VStack(spacing: 0) {
      Dashes(step: step)
      content(scale)
    }
    .multilineTextAlignment(.center)
    .padding(.horizontal, 24)
    .padding(.bottom, 16)
    .frame(maxWidth: .infinity)
  }
}

/// How far along: what it does, the keyboard, first words with it.
private struct Dashes: View {
  let step: Int

  var body: some View {
    HStack(spacing: 6) {
      ForEach(1...3, id: \.self) { dash in
        Capsule()
          .fill(Color(dash <= step ? Palette.button : Palette.line))
          .frame(width: 28, height: 4)
      }
    }
    // Read aloud as one thing. The accessibility audit wants 44 points for it, which the second
    // padding takes back so that nothing moves.
    .padding(.vertical, 20)
    .contentShape(.accessibility, Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Step \(step) of 3")
    .padding(.vertical, -20)
    .padding(.top, 8)
  }
}
