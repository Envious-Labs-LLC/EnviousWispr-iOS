import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

extension PastDictations {
  /// One for the app, so Home and each dictation's page show the same.
  static let app: PastDictations = {
    let history: DictationHistory? = {
      guard
        let container = FileManager.default.containerURL(
          forSecurityApplicationGroupIdentifier: appGroup)
      else { return nil }
      let retentionStore = AudioRetentionSettingsStore(rootURL: container)
      let store = DictationStore(
        rootURL: container.appendingPathComponent("Dictations", isDirectory: true),
        retentionIntervalProvider: { retentionStore.retentionInterval })
      return DictationHistory(store: store)
    }()
    return PastDictations(
      history: history, speech: DictationSetup.speech,
      cleanup: DictationSetup.cleanup, polisher: DictationSetup.polisher,
      onDevice: OnDevicePolish.choice)
  }()
}

/// One dictation, and what can still be done with it.
struct PastDictationView: View {
  let id: UUID
  let past: PastDictations

  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.scenePhase) private var scenePhase
  /// The words last copied, so that the button is ready again once they change.
  @State private var copied: String?
  @State private var isDeleting = false
  /// Gone with the page, so leaving it keeps the words as they are.
  @State private var version: PastDictations.NewVersion?
  @State private var availableCloudProviders: [CloudPolishProvider] = []
  @State private var polishRefreshToken = 0
  @State private var player = SavedAudioPlayer()
  @State private var retention =
    AudioRetentionSettingsStore(appGroup: appGroup)?.read().retention ?? .sevenDays
  @State private var retentionProblem: String?
  @State private var note: String? {
    didSet { if let note { UIAccessibility.announce(note) } }
  }

  var body: some View {
    ScrollView {
      if let item = past.all?.first(where: { $0.id == id }) {
        VStack(alignment: .leading, spacing: 14) {
          Text(
            item.record.createdAt, format: .dateTime.weekday(.wide).day().month().hour().minute()
          )
          .quiet()
          .font(.subheadline.weight(.semibold))
          .padding(.horizontal, 18)
          if item.isWritten { words(of: item) } else { recording(of: item) }
          Button(role: .destructive) {
            isDeleting = true
          } label: {
            Text("Delete")
              .frame(maxWidth: .infinity, minHeight: 50)
              .contentShape(.rect)
          }
          .foregroundStyle(Color(Palette.problem))
          .asksBeforeDeleting($isDeleting) {
            player.stop()
            Task {
              if await past.delete([id]) {
                dismiss()
              } else {
                note = String(localized: "That could not be deleted. Your iPhone may be full.")
              }
            }
          }
        }
        .padding(16)
      }
    }
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationTitle("Dictation")
    .navigationBarTitleDisplayMode(.inline)
    .announcing(retentionProblem)
    .task(id: polishRefreshToken) { await refreshPolishChoices() }
    .task {
      let changes = NotificationCenter.default.notifications(
        named: PolishSetup.didChangeNotification)
      for await _ in changes { polishRefreshToken += 1 }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active {
        polishRefreshToken += 1
        retention = AudioRetentionSettingsStore(appGroup: appGroup)?.read().retention ?? .sevenDays
      }
    }
    .onChange(of: AppDictation.shared.session.phase) { _, phase in
      if phase != .idle { player.stop() }
    }
    .onDisappear { player.stop() }
  }

  private func refreshPolishChoices() async {
    let keys = PolishKeys(appGroup: appGroup)
    let settings = PolishSettings(appGroup: appGroup)
    var available: [CloudPolishProvider] = []
    for provider in CloudPolishProvider.allCases {
      if await keys.presence(for: provider) == .present, settings?.isAllowed(provider) == true {
        available.append(provider)
      }
    }
    availableCloudProviders = available
  }

  @ViewBuilder private func words(of item: DictationHistoryItem) -> some View {
    // A version of words that have changed since is not offered.
    let offered = version.flatMap { $0.current == item.displayText ? $0 : nil }
    if offered != nil { heading("Current") }
    Text(verbatim: item.displayText)
      .font(.dictation(item.displayText, in: textSize))
      .textSelection(.enabled)
      .accessibilityIdentifier("words")
      .padding(.horizontal, 18)
    if let offered { comparison(offered) } else { actions(on: item) }
    progress
    if let note { Text(note).quiet().font(.footnote).padding(.horizontal, 18) }
    if let heard = item.record.rawText, heard != item.displayText {
      Card(spacing: 8) {
        Text("What was heard")
          .quiet()
          .font(.subheadline.weight(.semibold))
          .accessibilityAddTraits(.isHeader)
        Text(Self.marked(heard, written: item.displayText))
          .textSelection(.enabled)
          // VoiceOver reads the sentence as it was heard, not in pieces.
          .accessibilityLabel(Text(verbatim: heard))
      }
      .padding(.top, 8)
    }
  }

  private func heading(_ title: LocalizedStringKey) -> some View {
    Text(title)
      .quiet()
      .font(.subheadline.weight(.semibold))
      .accessibilityAddTraits(.isHeader)
      .padding(.horizontal, 18)
  }

  @ViewBuilder private func comparison(_ offered: PastDictations.NewVersion) -> some View {
    heading("New").padding(.top, 8)
    Text(verbatim: offered.new)
      .font(.dictation(offered.new, in: textSize))
      .textSelection(.enabled)
      .accessibilityIdentifier("new words")
      .padding(.horizontal, 18)
    ButtonPair {
      Button("Keep current") { version = nil }
        .buttonStyle(.second)
    } main: {
      Button("Keep new") {
        Task {
          let problem = await past.keep(offered)
          note = problem.map(explanation)
          // On a full iPhone the new words stay, to be kept once there is room.
          if problem != .notSaved { version = nil }
        }
      }
      .buttonStyle(.main)
      .disabled(past.writing.contains(id))
    }
    .padding(.top, 8)
  }

  @ViewBuilder private func actions(on item: DictationHistoryItem) -> some View {
    ButtonPair {
      if item.canBeWrittenAgain {
        Button(past.polishes ? "Polish again" : "Write again") {
          startWriteAgain(item)
        }
        .disabled(past.writing.contains(id))
        .buttonStyle(.second)
      }
    } main: {
      Button(copied == item.displayText ? "Copied" : "Copy", systemImage: "doc.on.doc") {
        UIPasteboard.general.string = item.displayText
        copied = item.displayText
      }
      .buttonStyle(.main)
    }
    .padding(.top, 8)
    if item.canBeWrittenAgain {
      tryAnotherMenu(for: item)
    }
  }

  private func tryAnotherMenu(for item: DictationHistoryItem) -> some View {
    Menu {
      Button("Clean up only") { startWriteAgain(item, using: .off) }
      if ModelOffer.isOn, OnDevicePolish.choice.isReady {
        Button("On this iPhone (EG-1)") { startWriteAgain(item, using: .onDevice) }
      }
      ForEach(availableCloudProviders, id: \.self) { provider in
        Menu(provider.name) {
          ForEach(CloudPolishModel.choices(for: provider)) { model in
            Button(model.displayName) { startWriteAgain(item, using: .cloud(model)) }
          }
        }
      }
    } label: {
      HStack(spacing: 6) {
        Text("Try another")
        Image(systemName: "chevron.up.chevron.down")
          .font(.footnote.weight(.semibold))
          .accessibilityHidden(true)
      }
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(Color(Palette.accent))
      .frame(maxWidth: .infinity, minHeight: 44)
      .contentShape(.rect)
    }
    .disabled(past.writing.contains(id))
    .accessibilityIdentifier("try another")
  }

  private func startWriteAgain(
    _ item: DictationHistoryItem, using override: PolishChoiceOverride = .current
  ) {
    note = nil
    Task {
      switch await past.writeAgain(item, using: override) {
      case .newVersion(let new):
        version = new
        UIAccessibility.announce(
          String(localized: "The new version is ready. Nothing is replaced yet."))
      case .same: note = String(localized: "The words stay the same.")
      case .problem(let problem): note = explanation(problem)
      case nil: break
      }
    }
  }

  @ViewBuilder private func recording(of item: DictationHistoryItem) -> some View {
    Card(spacing: 8) {
      Text("This recording was not turned into text yet.")
      Group {
        if let note {
          Text(note).quiet()
        } else if let playbackError = player.errorMessage {
          Text(playbackError).foregroundStyle(Color(Palette.problem))
        } else if item.audioExpiresAt != nil {
          let end = item.record.updatedAt.addingTimeInterval(retention.interval)
          Text("It is kept until \(end, format: .dateTime.day().month(.wide)).").quiet()
        }
      }
      .font(.footnote)
      if player.isPlaying {
        ProgressView(value: player.progress)
          .tint(Color(Palette.accent))
          .accessibilityLabel("Playback progress")
      }
    }
    if item.hasSavedAudio && item.canRetryTranscription {
      ButtonPair {
        listenButton(for: item)
      } main: {
        tryAgainButton(for: item)
      }
    } else if item.hasSavedAudio {
      listenButton(for: item)
    } else if item.canRetryTranscription {
      tryAgainButton(for: item)
    }
    progress
    Card(spacing: 4) {
      retentionControl
    }
  }

  private func listenButton(for item: DictationHistoryItem) -> some View {
    Button(
      player.isPlaying ? "Stop" : "Listen",
      systemImage: player.isPlaying ? "stop.fill" : "play.fill"
    ) {
      note = nil
      player.togglePlay(id: item.id)
    }
    .buttonStyle(.second)
    .disabled(past.writing.contains(id))
    .accessibilityIdentifier("listen")
  }

  private func tryAgainButton(for item: DictationHistoryItem) -> some View {
    again("Try again") {
      player.stop()
      note = await past.tryAgain(item).map(explanation)
    }
    .buttonStyle(.main)
  }

  private var retentionControl: some View {
    VStack(alignment: .leading, spacing: 4) {
      ViewThatFits(in: .horizontal) {
        HStack {
          retentionTitle
          Spacer()
          retentionPicker
        }
        .lineLimit(1)
        VStack(alignment: .leading, spacing: 2) {
          retentionTitle
          retentionPicker.padding(.leading, -12)
        }
      }
      if let retentionProblem {
        Text(retentionProblem)
          .font(.footnote)
          .foregroundStyle(Color(Palette.problem))
      }
    }
  }

  private var retentionTitle: some View {
    Text("Keep unsent recordings").foregroundStyle(Color(Palette.text))
  }

  private var retentionPicker: some View {
    Picker(
      "Keep unsent recordings",
      selection: Binding(
        get: { retention },
        set: { selectRetention($0) }
      )
    ) {
      Text("1 day").tag(AudioRetention.oneDay)
      Text("7 days").tag(AudioRetention.sevenDays)
      Text("30 days").tag(AudioRetention.thirtyDays)
    }
    .pickerStyle(.menu)
    .labelsHidden()
    // UIKit-backed menu pickers clip multi-line titles at extreme accessibility sizes.
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    .tint(Color(Palette.accent))
    .frame(minHeight: 44)
    .accessibilityIdentifier("Keep unsent recordings")
  }

  private func selectRetention(_ next: AudioRetention) {
    guard next != retention else { return }
    do {
      guard let store = AudioRetentionSettingsStore(appGroup: appGroup) else {
        throw CocoaError(.fileNoSuchFile)
      }
      try store.write(AudioRetentionSettings(retention: next))
      retention = next
      retentionProblem = nil
      Task {
        await Self.purgeExpired(with: next.interval)
        await past.refresh()
        if past.all?.contains(where: { $0.id == id }) == false {
          player.stop()
          dismiss()
        }
      }
    } catch {
      retentionProblem = String(localized: "Could not save. Try again.")
    }
  }

  @concurrent private static func purgeExpired(with interval: TimeInterval) async {
    guard
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup)
    else { return }
    let store = DictationStore(
      rootURL: container.appendingPathComponent("Dictations", isDirectory: true),
      retentionInterval: interval)
    _ = try? store.purgeExpired()
  }

  private func again(
    _ title: LocalizedStringKey, _ act: @escaping @MainActor () async -> Void
  ) -> some View {
    Button(title) {
      note = nil
      Task { await act() }
    }
    .disabled(past.writing.contains(id))
  }

  @ViewBuilder private var progress: some View {
    if past.writing.contains(id) { ProgressView().frame(maxWidth: .infinity) }
  }

  /// What was heard, with the words that did not make it into the writing struck through.
  static func marked(_ heard: String, written: String) -> AttributedString {
    var marked = AttributedString(heard)
    for stretch in HeardWords.dropped(from: heard, written: written) {
      guard let range = Range(stretch, in: marked) else { continue }
      marked[range].strikethroughStyle = .single
      marked[range].foregroundColor = Color(Palette.problem)
    }
    return marked
  }

  private func explanation(_ problem: PastDictations.Problem) -> String {
    switch problem {
    case .polish(let problem): problem.explanation
    case .notEligibleForPolish:
      String(
        localized:
          "AI polish is skipped for short dictations and dictations that contain only snippets."
      )
    case .notSaved: String(localized: "That could not be saved. Your iPhone may be full.")
    case .changed: String(localized: "These words changed meanwhile, so nothing was replaced.")
    case .speech(.nothingHeard): String(localized: "Nothing was heard in this recording.")
    case .speech(.languageNotReady):
      String(localized: "Download your speech language on Home, then try again.")
    case .speech(.languageNotSupported): DictationSession.Problem.languageNotSupported.explanation
    case .speech: String(localized: "That did not work.")
    }
  }
}

extension View {
  /// Deleting one dictation cannot be undone either, so its page and its row ask first.
  func asksBeforeDeleting(
    _ isAsking: Binding<Bool>, delete: @escaping @MainActor () -> Void
  ) -> some View {
    confirmationDialog(
      "Delete this dictation from this iPhone?", isPresented: isAsking, titleVisibility: .visible
    ) {
      Button("Delete", role: .destructive, action: delete)
    }
    .closesForDictation(isAsking)
  }
}

extension DictationHistoryItem {
  var isWritten: Bool { !displayText.isEmpty }
  var time: String { record.createdAt.formatted(date: .omitted, time: .shortened) }

  /// With its day unless that is today, for a place without a heading for each day.
  var moment: String {
    Calendar.current.isDateInToday(record.createdAt)
      ? time : Self.dayAndTime.string(from: record.createdAt)
  }

  private static let dayAndTime = {
    let format = DateFormatter()
    format.dateStyle = .medium
    format.timeStyle = .short
    format.doesRelativeDateFormatting = true
    return format
  }()
}
