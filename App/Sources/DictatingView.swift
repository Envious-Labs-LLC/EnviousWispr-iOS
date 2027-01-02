import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

/// The app: the pages of a first run, or its tabs. A dictation never covers them: it runs in a bar
/// at the bottom of whatever is open.
struct AppView: View {
  private let dictation = AppDictation.shared
  private let languages = LanguageList.app
  @AppStorage(FirstRun.key) private var firstRun = FirstRun.decided()

  var body: some View {
    let page = dictation.page
    Group {
      if firstRun == .finished { AppTabs() } else { FirstRunView().dictationBar() }
    }
    .announcing(dictation.outcome)
    .onChange(of: page == .closed) { _, isClosed in
      // The keyboard would cover the bar.
      guard !isClosed else { return }
      UIApplication.shared.sendAction(
        #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
    .task(id: page) {
      switch page {
      case .words, .failed(.nothingHeard):
        // Seen, and the words are in the history. Nobody has to put them away.
        try? await Task.sleep(for: .seconds(4))
        if !Task.isCancelled { dictation.putResultAway() }
      // Whether the files are missing, or have come meanwhile.
      case .failed(.languageNotReady): await languages.refresh()
      case .closed, .running, .failed: break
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

  /// For a page without a Dictate button: one started by the Action button or Control Center shows
  /// at the bottom while it runs, and then its words for a moment.
  func dictationBar(isOn: Bool = true) -> some View {
    safeAreaInset(edge: .bottom, spacing: 0) {
      if isOn, AppDictation.shared.page != .closed { DictationBar(isHome: false) }
    }
    .animation(.snappy(duration: 0.35), value: AppDictation.shared.page == .closed)
  }
}

/// Dictating in the app. The Dictate button turns into the lips where it stands, as the strip above
/// the keyboard's letters does, and turns back when the words are in the history.
struct DictationBar: View {
  /// On Home the button is always there, and the words go into the history above it.
  let isHome: Bool

  @Environment(\.verticalSizeClass) private var height
  @Environment(\.accessibilityReduceMotion) private var reducesMotion
  @Environment(\.openURL) private var openURL
  @Environment(\.scenePhase) private var scenePhase
  @State private var isChoosingLanguage = false
  @State private var isLivePreviewEnabled =
    LivePreviewSettingsStore(appGroup: appGroup)?.read().isEnabled ?? true
  private let dictation = AppDictation.shared
  private let languages = LanguageList.app
  private var session: DictationSession { dictation.session }

  private var problem: DictationSession.Problem? {
    // A kept recording that is being written after all has none.
    guard case .failed(let problem) = dictation.page, case .failed = session.phase else {
      return nil
    }
    return problem
  }

  private var isRunning: Bool {
    if case .failed = dictation.page { return problem == nil }
    return dictation.page == .running
  }

  /// After Finish the microphone still takes the last word, and the bar says so until it is off.
  private var phase: DictationSession.Phase {
    session.phase == .transcribing && session.isMicrophoneOn ? .listening : session.phase
  }

  private var isShowingLivePreview: Bool {
    phase == .listening
      && isLivePreviewEnabled
      && !session.liveWords.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    VStack(spacing: 10) {
      if let problem {
        trouble(problem).transition(.opacity)
      } else if case .words(let words) = dictation.page, !isHome {
        landed(words).transition(.opacity)
      } else if isShowingLivePreview {
        LivePreviewCaption(words: session.liveWords)
          .transition(reducesMotion ? .identity : .opacity)
      }
      if isRunning || isHome && (problem == nil || problem == .nothingHeard) { button }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .foregroundStyle(Color(Palette.text))
    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    .animation(reducesMotion ? nil : .snappy(duration: 0.35), value: dictation.page)
    .animation(reducesMotion ? nil : .snappy(duration: 0.35), value: phase)
    .animation(reducesMotion ? nil : .snappy(duration: 0.2), value: isShowingLivePreview)
    .onAppear { refreshLivePreviewPreference() }
    .onChange(of: isRunning) { _, _ in refreshLivePreviewPreference() }
    .onChange(of: scenePhase) { _, next in
      if next == .active { refreshLivePreviewPreference() }
    }
    .sheet(isPresented: $isChoosingLanguage) { ClosableSheet { LanguageView() } }
    // The Action button can start one while the languages are open.
    .onChange(of: session.phase) { isChoosingLanguage = false }
  }

  private func refreshLivePreviewPreference() {
    isLivePreviewEnabled = LivePreviewSettingsStore(appGroup: appGroup)?.read().isEnabled ?? true
  }

  // MARK: The button, and the lips it turns into

  /// One button all along, so that VoiceOver stays on it: moving to another, it would say that
  /// one's name into the recording.
  private var button: some View {
    Button {
      if isRunning { dictation.finish() } else { dictate() }
    } label: {
      Label("Dictate", systemImage: "mic.fill")
        .font(.title3.weight(.bold))
        .foregroundStyle(Color(Palette.onButton))
        .opacity(isRunning ? 0 : 1)
        .frame(maxWidth: .infinity, minHeight: isRunning && height != .compact ? 84 : 64)
        .background(Color(isRunning ? Palette.field : Palette.button), in: .capsule)
        .contentShape(.capsule)
    }
    .buttonStyle(BarPress())
    .allowsHitTesting(!isRunning || session.isRecording)
    .accessibilityLabel(isRunning ? (phase == .listening ? "Finish" : "\(working)") : "Dictate")
    // Or the microphone hears VoiceOver.
    .accessibilityAddTraits(.startsMediaSession)
    .accessibilityIdentifier("dictate")
    .contextMenu {
      if !isRunning && dictation.isPolishActive {
        Button("Dictate without AI polish", systemImage: "mic", action: dictateRaw)
      }
    }
    .accessibilityActions {
      if !isRunning && dictation.isPolishActive {
        Button("Dictate without AI polish", action: dictateRaw)
      }
    }
    .overlay { if isRunning { strip.transition(.opacity) } }
  }

  /// The same row as above the keyboard's letters: the cross, the lips, the check.
  private var strip: some View {
    HStack(spacing: 8) {
      Button("Cancel", systemImage: "xmark", action: dictation.close)
        .labelStyle(.iconOnly)
        .font(.system(size: 17, weight: .semibold))
        .frame(width: 52, height: 52)
        .background(Color(Palette.tint), in: .circle)
        .contentShape(.circle)
        .buttonStyle(.plain)
      HStack(spacing: 14) {
        GlowingLips(mood: mood) { dictation.level }.frame(height: 42)
        Group { if phase == .listening { time } else { Text(working) } }
          .font(.title3.weight(.semibold))
          .monospacedDigit()
          .lineLimit(1)
          .minimumScaleFactor(0.6)
          .foregroundStyle(Color(session.timeLimit == .near ? Palette.problem : Palette.text))
          .accessibilityIdentifier("dictation status")
      }
      .frame(maxWidth: .infinity)
      .allowsHitTesting(false)
      if let language = dictation.languageSwitch {
        Button(language.title, action: dictation.switchLanguage)
          .font(.subheadline.weight(.semibold))
          .lineLimit(1)
          .padding(.horizontal, 12)
          .frame(minHeight: 44)
          .background(Color(Palette.tint), in: .capsule)
          .contentShape(.capsule)
          .buttonStyle(.plain)
          .accessibilityLabel(language.spokenName)
          .accessibilityIdentifier("language")
      }
      // A tap on it, as anywhere else on the bar, finishes.
      Image(systemName: "checkmark")
        .font(.system(size: 21, weight: .bold))
        .foregroundStyle(Color(Palette.onButton))
        .opacity(phase == .listening ? 1 : 0)
        .frame(width: 52, height: 52)
        .background(Color(Palette.button).opacity(phase == .listening ? 1 : 0.14), in: .circle)
        .overlay { if phase != .listening { ProgressView().tint(Color(Palette.accent)) } }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    .padding(.horizontal, 16)
  }

  private var mood: LipsView.Mood {
    switch phase {
    case .listening: .listening
    case .transcribing, .polishing: .writing
    case .idle, .starting, .failed: .still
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
    case .transcribing: String(localized: "Writing")
    case .polishing: String(localized: "Polishing")
    // For the moment in which the bar opens or closes.
    case .idle, .listening, .failed: " "
    }
  }

  // MARK: The words, where there is no history to put them in

  private func landed(_ words: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(verbatim: words).lineLimit(3).accessibilityIdentifier("dictated words")
      if let place = dictation.place {
        Label(place, systemImage: "checkmark")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(Color(Palette.accent))
      }
      if let remark = dictation.remark {
        Text(remark).font(.footnote).foregroundStyle(Color(Palette.secondaryText))
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(18)
    .background(Color(Palette.field), in: RoundedRectangle.card)
  }

  // MARK: No words

  @ViewBuilder private func trouble(_ problem: DictationSession.Problem) -> some View {
    if problem == .nothingHeard, isHome {
      Text(dictation.title(of: problem)).font(.headline).padding(.vertical, 6)
    } else {
      VStack(spacing: 14) {
        if let sound = session.unfinishedAudio { KeptRecording(sound: sound) }
        // The recording and the button under it say it all.
        if problem != .languageNotReady || dictation.isLanguageHere && !dictation.isAwaitingLanguage
        {
          Text(dictation.title(of: problem))
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("dictation status")
        }
        if let detail = dictation.detail(of: problem) { quiet(detail) }
        if session.timeLimit == .reached { quiet("\(LimitWording.reached).") }
        VStack(spacing: 2) {
          remedy(for: problem)
          // Where there is a recording, a cross would look like throwing it away.
          Button(
            session.unfinishedAudio == nil ? "Close" : "Keep for later", action: dictation.close
          )
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Color(Palette.accent))
          .frame(maxWidth: .infinity, minHeight: 44)
          .contentShape(.rect)
        }
      }
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity)
      .padding([.horizontal, .top], 16)
      .padding(.bottom, 6)
      .background(Color(Palette.field), in: RoundedRectangle.card)
    }
  }

  private func quiet(_ words: String) -> some View {
    Text(words).font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
  }

  @ViewBuilder private func remedy(for problem: DictationSession.Problem) -> some View {
    switch problem {
    case .microphoneRefused:
      Button("Open Settings") {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
      }
      .buttonStyle(.main)
    // Nothing asks to try again in the moment before the words follow by themselves.
    case .languageNotReady where dictation.isAwaitingLanguage || !dictation.isLanguageHere:
      let locale = session.locale
      DownloadButton(
        title: "Download \(locale.shortName) and finish", progress: progress(of: locale)
      ) {
        Task { await dictation.downloadLanguageAndFinish() }
      }
    case .languageNotSupported:
      Button("Choose a language") { isChoosingLanguage = true }.buttonStyle(.main)
    case .nothingHeard, .cannotRecord, .notEnoughMemory, .microphoneSilent, .languageNotReady,
      .transcriptionFailed:
      Button("Try again", action: retryDictation)
        .buttonStyle(.main)
        .accessibilityAddTraits(.startsMediaSession)
    }
  }

  private func progress(of locale: Locale) -> Double? {
    if case .downloading(let progress) = languages.need(of: locale) { return progress ?? 0 }
    return dictation.isLanguageHere ? 1 : nil
  }

  private func dictate() { Task { try? await dictation.toggle() } }

  private func retryDictation() {
    let skipPolish = session.pendingSkipPolish
    Task { try? await dictation.toggle(skipPolish: skipPolish) }
  }

  private func dictateRaw() { Task { try? await dictation.toggle(skipPolish: true) } }
}

/// It gives a little under the finger, and keeps its colours while it changes them.
private struct BarPress: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.scaleEffect(configuration.isPressed ? 0.98 : 1)
  }
}

extension AppDictation {
  /// The files may come while the problem stands there.
  var isLanguageHere: Bool { LanguageList.app.need(of: session.locale) == .nothing }

  var remark: String? {
    let limit = session.timeLimit == .reached ? "\(LimitWording.reached)." : nil
    let remarks = [limit, note].compactMap(\.self)
    return remarks.isEmpty ? nil : remarks.joined(separator: " ")
  }

  func title(of problem: DictationSession.Problem) -> String {
    switch problem {
    case .nothingHeard: String(localized: "Nothing was heard.")
    case .microphoneRefused: String(localized: "No microphone.")
    case .cannotRecord, .notEnoughMemory, .microphoneSilent:
      String(localized: "The microphone did not start.")
    case .languageNotReady:
      isLanguageHere
        ? String(localized: "Your language is ready.")
        : String(localized: "\(session.locale.shortName) is not downloaded yet.")
    case .languageNotSupported: String(localized: "This language is not supported.")
    case .transcriptionFailed: String(localized: "That did not work.")
    }
  }

  func detail(of problem: DictationSession.Problem) -> String? {
    switch problem {
    case .microphoneRefused: problem.explanation
    case .languageNotReady:
      if case .failed(let trouble) = LanguageList.app.need(of: session.locale) {
        trouble.explanation
      } else {
        nil
      }
    case .nothingHeard, .cannotRecord, .notEnoughMemory, .microphoneSilent,
      .languageNotSupported, .transcriptionFailed:
      nil
    }
  }

  /// What VoiceOver says. Nothing while the microphone is on, because it would hear it. That also
  /// leaves the warning before the limit unspoken: the buzz and the red clock carry it.
  var outcome: String? {
    switch session.phase {
    // Once the keyboard has typed them, all of this has been said.
    case .idle where page == .closed || page == .running || isInserted: nil
    case .idle: [place, remark].compactMap(\.self).joined(separator: " ")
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
