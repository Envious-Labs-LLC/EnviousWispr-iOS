import EnviousWisprDictation
import SwiftUI

/// The app: its first page, and the dictation that can lie over any page.
struct AppView: View {
  private let dictation = AppDictation.shared

  var body: some View {
    let page = dictation.page
    HomeView()
      // Not while the microphone is on: VoiceOver would go to another button and say its name into
      // the recording. Until then the button it is on still finishes the dictation.
      .accessibilityHidden(page != .closed && !dictation.session.isMicrophoneOn)
      .overlay {
        if page != .closed { DictatingView(page: page).transition(.opacity) }
      }
      .animation(.easeOut(duration: 0.2), value: page == .closed)
      .onChange(of: page == .closed) { _, isClosed in
        if isClosed {
          // VoiceOver goes back to the page behind.
          UIAccessibility.post(notification: .screenChanged, argument: nil)
        } else {
          UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
      }
  }
}

extension View {
  /// iOS shows a question above everything, so one left open would cover the dictation. It closes,
  /// and nothing it asked about happens.
  func closesForDictation(_ isAsking: Binding<Bool>) -> some View {
    onChange(of: AppDictation.shared.page == .closed) { _, isClosed in
      if !isClosed { isAsking.wrappedValue = false }
    }
  }
}

/// Dictating in the app: the lips and the time while it listens, then the words, or why there are
/// none.
struct DictatingView: View {
  let page: AppDictation.Page

  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.verticalSizeClass) private var height
  @Environment(\.accessibilityReduceMotion) private var reducesMotion
  @Environment(\.openURL) private var openURL
  @State private var isChoosingLanguage = false
  private let dictation = AppDictation.shared
  private let languages = LanguageList.app
  private var session: DictationSession { dictation.session }

  private var isRunning: Bool { page == .running }

  /// After Finish the microphone still takes the last word, and the page says so until it is off.
  private var phase: DictationSession.Phase {
    session.phase == .transcribing && session.isMicrophoneOn ? .listening : session.phase
  }

  var body: some View {
    let isSideways = height == .compact
    let layout =
      isSideways ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 0))
    layout {
      // The lips take what the words and the buttons leave them.
      if isRunning, !isSideways { state.padding(.top, 24).layoutPriority(1) }
      lips(isSideways)
      VStack(spacing: 16) {
        if isRunning, isSideways { state.frame(maxHeight: .infinity) }
        message
        buttons
      }
      .frame(maxWidth: .infinity)
      .layoutPriority(isRunning && !isSideways ? 1 : 0)
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .tint(Color(Palette.accent))
    .animation(reducesMotion ? nil : .snappy(duration: 0.35), value: isRunning)
    .announcing(outcome)
    .sheet(isPresented: $isChoosingLanguage) {
      NavigationStack { LanguageView() }.tint(Color(Palette.accent))
    }
    // The Action button can start one while the languages are open.
    .onChange(of: session.phase) { isChoosingLanguage = false }
    .task(id: page) {
      // Whether the files are missing, or have come meanwhile.
      if page == .failed(.languageNotReady) { await languages.refresh() }
    }
  }

  // MARK: The lips

  private func lips(_ isSideways: Bool) -> some View {
    let isLarge = textSize.isAccessibilitySize
    let width: CGFloat =
      switch page {
      case .running, .closed: isSideways ? 220 : 300
      case .words: isSideways ? 120 : isLarge ? 52 : 64
      case .failed: isLarge ? 110 : 200
      }
    return GlowingLips(mood: mood) { dictation.level }
      .frame(maxWidth: width)
      .padding(.top, isRunning || isSideways ? 0 : 12)
      .frame(maxWidth: isSideways ? 240 : .infinity)
      // While it works the lips have the page to themselves.
      .frame(maxHeight: isRunning || isSideways ? .infinity : nil)
      .padding(.vertical, isRunning && !isSideways ? (isLarge ? 16 : 40) : 0)
  }

  private var mood: LipsView.Mood {
    switch page {
    case .failed: .closed
    case .words, .closed: .still
    case .running:
      switch phase {
      case .listening: .listening
      case .transcribing, .polishing: .writing
      case .idle, .starting, .failed: .still
      }
    }
  }

  // MARK: What it says

  private var state: some View {
    VStack(spacing: 4) {
      Text(working)
        .font(.headline(28, like: .title))
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.6)
        .accessibilityIdentifier("dictation status")
        .accessibilityAddTraits(.isHeader)
      if phase == .listening {
        time
          .font(.title3)
          .monospacedDigit()
          .foregroundStyle(
            Color(session.timeLimit == .near ? Palette.problem : Palette.secondaryText))
      }
    }
  }

  /// How long it has listened, and in the last minute how long it still can.
  private var time: Text {
    let start = dictation.listeningSince
    guard session.timeLimit == .near else { return Text(start, style: .timer) }
    return Text(timerInterval: start...(start + Double(session.limits.longestSeconds)))
  }

  private var working: String {
    switch phase {
    case .starting: String(localized: "Starting")
    case .listening where session.timeLimit == .near: LimitWording.near
    case .listening: String(localized: "Listening")
    case .transcribing: String(localized: "Writing")
    case .polishing: String(localized: "Polishing")
    // For the moment in which the page opens or closes.
    case .idle, .failed: " "
    }
  }

  @ViewBuilder private var message: some View {
    switch page {
    case .words(let words): arrived(words)
    case .failed(let problem):
      ScrollView {
        VStack(spacing: 10) {
          Text(title(of: problem))
            .font(.headline(28, like: .title))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("dictation status")
          if let detail = detail(of: problem) {
            Text(detail).foregroundStyle(Color(Palette.secondaryText))
          }
          if session.timeLimit == .reached {
            Text("\(LimitWording.reached).").foregroundStyle(Color(Palette.secondaryText))
          }
          if problem == .languageNotReady { download }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
      }
      .scrollBounceBehavior(.basedOnSize)
    case .running, .closed: EmptyView()
    }
  }

  /// Everything scrolls together, so in the largest text the words have the room.
  private func arrived(_ words: String) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        if let place = dictation.place {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
            Text(place).accessibilityIdentifier("dictation status")
          }
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Color(Palette.accent))
        }
        if let remark {
          Text(remark)
            .font(.subheadline)
            .foregroundStyle(Color(Palette.secondaryText))
            .accessibilityIdentifier("dictation remark")
        }
        Text(words)
          .font(font(for: words))
          .textSelection(.enabled)
          .accessibilityIdentifier("dictated words")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 8)
      .padding(.vertical, 20)
    }
    .scrollBounceBehavior(.basedOnSize)
    .transition(.opacity.animation(.easeOut(duration: 0.3).delay(reducesMotion ? 0 : 0.28)))
  }

  /// A sentence arrives large, a page of text at reading size. In the largest text every word has
  /// to fit on a line.
  private func font(for words: String) -> Font {
    if textSize.isAccessibilitySize { return words.count > 240 ? .body : .body.bold() }
    return words.count > 240
      ? .body : words.count > 90 ? .headline(23, like: .title2) : .headline(31, like: .largeTitle)
  }

  private var remark: String? {
    let limit = session.timeLimit == .reached ? "\(LimitWording.reached)." : nil
    let remarks = [limit, dictation.note].compactMap(\.self)
    return remarks.isEmpty ? nil : remarks.joined(separator: " ")
  }

  /// The files may come while the page is open.
  private var isLanguageHere: Bool { languages.need(of: session.locale) == .nothing }

  private func title(of problem: DictationSession.Problem) -> String {
    problem == .languageNotReady && isLanguageHere
      ? String(localized: "Your language is ready.") : problem.title
  }

  private func detail(of problem: DictationSession.Problem) -> String? {
    guard problem == .languageNotReady else { return problem.detail }
    if isLanguageHere {
      return String(localized: "Your recording is safe. Try the same words again.")
    }
    return String(
      localized:
        "Apple's speech files for \(session.locale.nameInApp) need to download once. Best on Wi-Fi. Your recording is safe."
    )
  }

  @ViewBuilder private var download: some View {
    switch languages.need(of: session.locale) {
    case .downloading(let progress):
      ProgressView(value: progress) { Text("Downloading from Apple") }
    case .failed(let problem):
      Text(problem.explanation).foregroundStyle(Color(Palette.problem))
    case .nothing, .unsupported, .download:
      EmptyView()
    }
  }

  // MARK: What to do

  @ViewBuilder private var buttons: some View {
    switch page {
    case .closed: EmptyView()
    case .running:
      if let language = dictation.languageSwitch {
        Button(language.title, systemImage: "globe", action: dictation.switchLanguage)
          .buttonStyle(.second)
          .fixedSize()
          .accessibilityLabel(language.spokenName)
          .accessibilityIdentifier("language")
      }
      ButtonPair {
        Button("Cancel", action: dictation.close).buttonStyle(.second)
      } main: {
        // It stays until the microphone is off, which still hears the last word, and would hear
        // VoiceOver move on to another button.
        if session.isMicrophoneOn {
          Button("Finish", systemImage: "stop.fill") { dictation.finish() }
            .buttonStyle(.main)
            .disabled(!session.isRecording)
        }
      }
    case .words:
      ButtonPair {
        Button("Done", action: dictation.close).buttonStyle(.second)
      } main: {
        dictate("Dictate", symbol: "mic.fill")
      }
    case .failed(let problem):
      ButtonPair {
        if session.unfinishedAudio == nil {
          Button("Close", action: dictation.close).buttonStyle(.second)
        } else {
          Button("Keep in History", action: dictation.close).buttonStyle(.second)
        }
      } main: {
        remedy(for: problem)
      }
    }
  }

  @ViewBuilder private func remedy(for problem: DictationSession.Problem) -> some View {
    switch problem {
    case .nothingHeard:
      dictate("Dictate", symbol: "mic.fill")
    case .microphoneRefused:
      Button("Open Settings") {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
      }
      .buttonStyle(.main)
    case .languageNotReady where !isLanguageHere:
      let locale = session.locale
      Button("Download") { Task { await languages.download(locale) } }
        .buttonStyle(.main)
        .disabled(isDownloading(locale))
    case .languageNotSupported:
      Button("Speech language") { isChoosingLanguage = true }.buttonStyle(.main)
    case .cannotRecord, .notEnoughMemory, .microphoneSilent, .languageNotReady,
      .transcriptionFailed:
      dictate("Try again", symbol: "arrow.clockwise")
    }
  }

  private func isDownloading(_ locale: Locale) -> Bool {
    if case .downloading = languages.need(of: locale) { true } else { false }
  }

  private func dictate(_ title: LocalizedStringKey, symbol: String) -> some View {
    Button(title, systemImage: symbol) { Task { try? await dictation.toggle() } }
      .buttonStyle(.main)
      // Or the microphone hears VoiceOver.
      .accessibilityAddTraits(.startsMediaSession)
  }

  // MARK: What VoiceOver says

  /// Nothing while the microphone is on, because it would hear it. That also leaves the warning
  /// before the limit unspoken: the buzz and the text carry it.
  private var outcome: String? {
    switch session.phase {
    // Once the keyboard has typed them, all of this has been said.
    case .idle where isRunning || dictation.isInserted: nil
    case .idle: [dictation.place, remark].compactMap(\.self).joined(separator: " ")
    case .failed(let problem):
      LimitWording.before(
        [title(of: problem), detail(of: problem)].compactMap(\.self).joined(separator: " "),
        session.timeLimit)
    case .starting, .listening: nil
    // The limit is reached only once the microphone is off.
    case .transcribing, .polishing: session.timeLimit == .reached ? LimitWording.reached : nil
    }
  }
}

extension DictationSession.Problem {
  fileprivate var title: String {
    switch self {
    case .nothingHeard: String(localized: "Nothing was heard.")
    case .microphoneRefused: String(localized: "No microphone.")
    case .cannotRecord, .notEnoughMemory, .microphoneSilent:
      String(localized: "The microphone did not start.")
    case .languageNotReady: String(localized: "Your language is not ready.")
    case .languageNotSupported: String(localized: "This language is not supported.")
    case .transcriptionFailed: String(localized: "That did not work.")
    }
  }

  fileprivate var detail: String? {
    switch self {
    case .nothingHeard:
      String(localized: "Hold your iPhone a little closer and try again.")
    case .microphoneRefused: explanation
    case .cannotRecord, .notEnoughMemory:
      String(localized: "iOS did not let EnviousWispr record.")
    case .microphoneSilent, .languageNotReady: nil
    case .languageNotSupported:
      String(localized: "Choose another language, then dictate again.")
    case .transcriptionFailed:
      String(
        localized:
          "Your recording is safe. Try the same words again, or keep it in History for later.")
    }
  }
}
