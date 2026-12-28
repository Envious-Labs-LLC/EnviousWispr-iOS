import AVFAudio
import EnviousWisprDictation
import SwiftUI

/// The pages that lead a new person to their first words, one thing to do on each.
struct FirstRunView: View {
  private enum Page {
    case microphone
    /// Until Apple has said which speech files are there.
    case waiting
    case language
    case keyboard
    /// The last three hold the practice field, which stays while the words above it change.
    case open, speak, done
  }

  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.openURL) private var openURL
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.verticalSizeClass) private var height
  @AppStorage(FirstRun.key) private var firstRun = FirstRun.pending
  @State private var microphone = AVAudioApplication.shared.recordPermission
  @State private var isKeyboardReady = KeyboardSetup.isDone
  /// Nil until Apple has answered. Then whether the language page is still to be passed.
  @State private var needsLanguage: Bool?
  private let languages = LanguageList.app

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
    if microphone != .granted { return .microphone }
    if isOpeningSettings { return .keyboard }
    if firstRun == .pending {
      guard let needsLanguage else { return .waiting }
      if needsLanguage { return .language }
      if !isKeyboardReady { return .keyboard }
    }
    if hasSpoken { return .done }
    return keyboard == .gone ? .open : .speak
  }

  /// No room for the pictures, and the buttons scroll with the page.
  private var isCramped: Bool { textSize.isAccessibilitySize || height == .compact }

  var body: some View {
    NavigationStack {
      Group {
        switch page {
        case .microphone: microphonePage
        case .waiting: waitingPage
        case .language: languagePage
        case .keyboard: keyboardPage
        case .open, .speak, .done: practicePage
        }
      }
      .background(Wall())
      .foregroundStyle(Color(Palette.text))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        // Always there while the field is up: not everyone can talk just now.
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
    .onChange(of: languages.hasRead, initial: true) {
      if languages.hasRead, needsLanguage == nil { needsLanguage = languages.need != .nothing }
    }
    .onChange(of: scenePhase) { _, phase in
      guard phase == .active else { return }
      isOpeningSettings = false
      microphone = AVAudioApplication.shared.recordPermission
      look()
      Task { await languages.refresh() }
    }
  }

  // MARK: - Before the keyboard

  private var microphonePage: some View {
    let isRefused = microphone == .denied
    return SetupPage(step: 1) { scale in
      lips(176, scale)
      if !isRefused, !isCramped {
        // What the app is for, before anything is asked.
        Text("Running ten minutes late. Go ahead and order.")
          .font(.subheadline)
          .padding(.horizontal, 16)
          .padding(.vertical, 10)
          .background(Color(Palette.field), in: .rect(cornerRadius: 19))
          .padding(.top, 16)
          .accessibilityHidden(true)
      }
      title("Speak anywhere you can type.")
      Text(
        isRefused
          ? "Allow the microphone for EnviousWispr in Settings." : "First, the microphone."
      )
      .font(.headline)
      .padding(.top, 22)
      secondary("Your audio is turned into text on this iPhone and is never sent anywhere.")
        .padding(.top, 8)
    } foot: {
      Button(isRefused ? "Open Settings" : "Continue", action: allowMicrophone)
        .buttonStyle(.main)
      // The keyboard also types without it.
      if isRefused { quiet("Not now", action: finish) }
    }
  }

  /// Apple answers in a moment, or this says what is being waited for. Either way the page goes on
  /// by itself once the answer is there. Gone on without it, the practice page asks for a missing
  /// language.
  @ViewBuilder private var waitingPage: some View {
    if languages.isAnswerLate {
      SetupPage(step: 1) { scale in
        lips(168, scale)
        title("Checking your language.")
        Card {
          HStack(spacing: 12) {
            ProgressView()
            Text("Looking for Apple's speech files")
          }
          .accessibilityElement(children: .combine)
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 24)
        secondary(
          "This is taking longer than usual. The page goes on by itself when it is done, or you can go on now."
        )
        .font(.subheadline)
        .padding(.top, 14)
      } foot: {
        Button("Go on") { needsLanguage = false }.buttonStyle(.main)
      }
      .onAppear {
        UIAccessibility.announce(
          String(localized: "Checking your language. This is taking longer than usual."))
      }
    } else {
      SetupPage(step: 1) { _ in
        ProgressView().padding(.top, 80)
      } foot: {
      }
    }
  }

  private var languagePage: some View {
    let need = languages.need
    let name = languages.current.nameInApp
    return SetupPage(step: 1) { scale in
      lips(168, scale)
      title("Get your language.")
      Card {
        Text(verbatim: name).font(.headline)
        switch need {
        case .nothing:
          secondary("Your language is ready.")
        case .unsupported:
          secondary(
            "Speech to text is not available for \(name) yet. Choose the language you speak.")
        case .download:
          EmptyView()
        case .downloading(let progress):
          ProgressView(value: progress) { Text("Downloading from Apple") }
        case .failed(let problem):
          Text(problem.explanation).foregroundStyle(Color(Palette.problem))
        }
      }
      .multilineTextAlignment(.leading)
      // Whole, or the lips get smaller: a squeezed card cuts its words short.
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, 24)
      // Before the tap it says what leaving would cost.
      Group {
        switch need {
        case .nothing, .downloading:
          secondary("Apple's speech files download once for each language, best on Wi\u{2011}Fi.")
        case .download, .failed, .unsupported:
          secondary(
            "Dictation needs Apple's speech files. They download once for each language, best on Wi\u{2011}Fi."
          )
        }
      }
      .font(.subheadline)
      .padding(.top, 14)
    } foot: {
      switch need {
      case .nothing, .downloading:
        Button("Go on") { needsLanguage = false }.buttonStyle(.main)
        quiet("Choose another language") { isChoosingLanguage = true }
      case .download, .failed:
        // Nothing is downloaded before a tap: it may be on mobile data.
        Button(need == .download ? "Download" : "Try again") {
          Task { await languages.download(languages.current) }
        }
        .buttonStyle(.main)
        Button("Choose another language") { isChoosingLanguage = true }
          .buttonStyle(.second)
          .padding(.top, 6)
        if languages.progress[languages.current.bcp47] != nil {
          // It stands still but has not ended, and the next steps do not need it.
          quiet("Go on") { needsLanguage = false }
        } else {
          quiet("Not now", action: finish)
        }
      case .unsupported:
        Button("Choose a language") { isChoosingLanguage = true }.buttonStyle(.main)
        quiet("Not now", action: finish)
      }
    }
  }

  private var keyboardPage: some View {
    SetupPage(step: 2) { _ in
      title("Turn on the keyboard.")
      Card(spacing: 0) {
        row(1, "Tap Keyboards", isSwitch: false)
        line
        row(2, "Turn on EnviousWispr", isSwitch: true)
        line
        row(3, "Turn on Allow Full Access", isSwitch: true)
      }
      .multilineTextAlignment(.leading)
      .padding(.top, 24)
      secondary(
        "iOS then shows the same warning as for every keyboard. Ours does not save or send what you type. It needs Full Access for the microphone, so tap Allow."
      )
      .font(.subheadline)
      .padding(.top, 16)
      secondary("If Settings opens on its main page, tap Apps, then EnviousWispr.")
        .font(.subheadline)
        .padding(.top, 10)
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

  /// One of the three things to do in Settings, drawn the way Settings shows it.
  private func row(_ number: Int, _ words: LocalizedStringKey, isSwitch: Bool) -> some View {
    HStack(spacing: 14) {
      Text(number, format: .number)
        .font(.subheadline.bold())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .foregroundStyle(Color(Palette.accent))
        .frame(width: 28, height: 28)
        .background(Color(Palette.tint), in: .circle)
      Text(words).frame(maxWidth: .infinity, alignment: .leading)
      if !textSize.isAccessibilitySize {
        Group {
          if isSwitch {
            Toggle("", isOn: .constant(true)).labelsHidden().tint(.green)
              .allowsHitTesting(false)
          } else {
            Image(systemName: "chevron.right")
              .font(.footnote.weight(.semibold))
              .foregroundStyle(Color(Palette.secondaryText))
          }
        }
        .accessibilityHidden(true)
      }
    }
    .frame(minHeight: 54)
    .accessibilityElement(children: .combine)
  }

  private var line: some View {
    Color(Palette.line).frame(height: 1).padding(.leading, 42)
  }

  // MARK: - The first words

  private var practicePage: some View {
    Group {
      if isCramped { scrollingPractice } else { pinnedPractice }
    }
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
    .onChange(of: AppDictation.shared.page == .closed) { _, isClosed in
      if isClosed { isPractising = true }
    }
  }

  private var pinnedPractice: some View {
    // The first that fits above the field: with the picture, with a smaller one, and else without
    // it, scrolling if it has to. A small iPhone has little room above the keyboard.
    ViewThatFits(in: .vertical) {
      practiceWords(picture: .full)
      practiceWords(picture: .small)
      ScrollView { practiceWords(picture: nil) }
        .scrollBounceBehavior(.basedOnSize)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    // Held above the keyboard, however tall it grows.
    .safeAreaBar(edge: .bottom) {
      VStack(spacing: 10) {
        practiceField
        if page == .speak {
          // Points at the microphone above the keys.
          // Another tap on "here" would end the dictation that just began.
          Label(keyboard == .busy ? "Tap when done" : "Tap here", systemImage: "arrow.down")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color(Palette.onButton))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(Palette.button), in: .capsule)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityHidden(true)
        }
        practiceButtons
      }
      .padding(.horizontal, 20)
      .padding(.bottom, 8)
    }
  }

  /// There is no room to hold anything above the keyboard, so it is all one page.
  private var scrollingPractice: some View {
    ScrollViewReader { scroller in
      ScrollView {
        VStack(spacing: 16) {
          practiceWords(picture: nil)
          practiceField.id("field").padding(.horizontal, 20)
          practiceButtons.padding(.horizontal, 20)
        }
        .padding(.bottom, 16)
      }
      // Scrolling to the buttons leaves the keyboard up.
      .scrollDismissesKeyboard(.never)
      .onReceive(
        NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)
      ) { _ in
        withAnimation { scroller.scrollTo("field", anchor: .bottom) }
      }
    }
  }

  private var practiceField: some View {
    PracticeField(text: $practice)
      .focused(practiceFocus)
      .padding(14)
      .background(Color(Palette.field), in: .rect(cornerRadius: 16))
  }

  private var practiceFocus: FocusState<Bool>.Binding {
    #if targetEnvironment(simulator)
      // For a UI test, `-simulatorNoFocusState YES`: the field takes typing and the page is never
      // told that it has the focus.
      if UserDefaults.standard.bool(forKey: "simulatorNoFocusState") { return $strayFocus }
    #endif
    return $isPractising
  }

  private enum Picture { case full, small }

  private var lineGap: CGFloat { isCramped ? 16 : 8 }

  private func practiceWords(picture: Picture?) -> some View {
    VStack(spacing: 0) {
      Dashes(step: 3)
      switch page {
      case .done:
        title("That is all it takes.")
        secondary("It works the same in your other apps.").padding(.top, lineGap)
        practiceLips(picture)
      case .speak:
        title("Tap the microphone and say something.")
        secondary(
          "Tap the checkmark when you are done. You can also hold the microphone while you talk."
        )
        .padding(.top, lineGap)
        practiceLips(picture)
      default:
        title("Now open it here.")
        secondary("Hold the globe key, then choose EnviousWispr.").padding(.top, lineGap)
        if let picture, !isCramped { GlobeList(isShort: picture == .small).padding(.top, 16) }
        // Without Full Access our keyboard can write nothing for this page to read.
        secondary(
          "If nothing changes when our keyboard comes up, turn on Allow Full Access in Settings."
        )
        .font(.footnote)
        .padding(.top, 14)
        // The mark was wrong: the keyboard is off, or gone again.
        quiet("EnviousWispr is not in the list") {
          KeyboardSetup.clear()
          isKeyboardReady = false
          needsLanguage = false
          firstRun = .pending
        }
      }
      // Without its speech files the microphone above the keys cannot write anything.
      if page != .done, languages.need != .nothing {
        LanguageStep().fixedSize(horizontal: false, vertical: true).padding(.top, 16)
      }
    }
    .multilineTextAlignment(.center)
    .padding(.horizontal, 20)
    .frame(maxWidth: .infinity)
  }

  @ViewBuilder private func practiceLips(_ picture: Picture?) -> some View {
    if let picture, !isCramped {
      GlowingLips(mood: .calm).frame(width: picture == .full ? 130 : 84)
        .padding(.top, picture == .full ? 30 : 14)
    }
  }

  @ViewBuilder private var practiceButtons: some View {
    if page == .done {
      ButtonPair {
        Button("Done", action: finish).buttonStyle(.second)
      } main: {
        Button("Try it in Messages") {
          finish()
          if let url = URL(string: "sms:") { openURL(url) }
        }
        .buttonStyle(.main)
      }
    }
  }

  // MARK: - Parts

  @ViewBuilder private func lips(_ width: CGFloat, _ scale: CGFloat) -> some View {
    if !isCramped {
      GlowingLips(mood: .calm).frame(width: width * scale).padding(.top, 30 * scale)
    }
  }

  private func title(_ words: LocalizedStringKey) -> some View {
    Text(words)
      .font(.headline(26, like: .title))
      // Never cut short to make room for a picture.
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityAddTraits(.isHeader)
      .padding(.top, 22)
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

/// A page before the practice field: the dashes, what it is about, and the one thing to do at the
/// bottom, which scrolls with the page when the text is too large to hold it there.
private struct SetupPage<Content: View, Foot: View>: View {
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.verticalSizeClass) private var height
  let step: Int
  /// Told how large to draw the lips, as a share of their full size.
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
      // The lips give way before the space above the buttons does.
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

/// How far along: microphone and language, keyboard, first words.
private struct Dashes: View {
  let step: Int

  var body: some View {
    HStack(spacing: 6) {
      ForEach(1...3, id: \.self) { dash in
        Capsule()
          .fill(Color(dash <= step ? Palette.button : Palette.line))
          .frame(width: 34, height: 4)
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

/// What holding the globe key shows. The sentence above says the same, so VoiceOver skips it.
private struct GlobeList: View {
  /// One row fewer, where there is little room.
  let isShort: Bool

  var body: some View {
    HStack(alignment: .bottom, spacing: 18) {
      VStack(spacing: 8) {
        Image(systemName: "globe")
          .font(.system(size: 30))
          .frame(width: 62, height: 52)
          .background(Color(Palette.field), in: .rect(cornerRadius: 12))
          .overlay {
            RoundedRectangle(cornerRadius: 12)
              .strokeBorder(Color(Palette.button), lineWidth: 2.5)
          }
        Text("Hold").font(.footnote.weight(.semibold)).foregroundStyle(Color(Palette.accent))
      }
      Image(systemName: "arrow.right")
        .font(.headline)
        .foregroundStyle(Color(Palette.secondaryText))
        .padding(.bottom, 48)
      VStack(alignment: .leading, spacing: 0) {
        if !isShort { other("English (US)") }
        other("Emoji")
        HStack(spacing: 8) {
          Text(verbatim: "EnviousWispr").fontWeight(.semibold)
          Spacer(minLength: 0)
          Lips().frame(width: 26)
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
        .background(Color(Palette.tint), in: .rect(cornerRadius: 12))
      }
      .padding(5)
      .frame(width: 196)
      .background(Color(Palette.field), in: .rect(cornerRadius: 18, style: .continuous))
    }
    .dynamicTypeSize(...DynamicTypeSize.large)
    .accessibilityHidden(true)
  }

  private func other(_ name: LocalizedStringKey) -> some View {
    Text(name)
      .foregroundStyle(Color(Palette.secondaryText))
      .padding(.horizontal, 14)
      .frame(height: 36)
  }
}
