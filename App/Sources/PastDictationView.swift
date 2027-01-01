import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

extension PastDictations {
  /// One for the app, so Home and each dictation's page show the same.
  static let app = PastDictations(
    history: DictationHistory(appGroup: appGroup), speech: DictationSetup.speech,
    cleanup: DictationSetup.cleanup, polisher: DictationSetup.polisher,
    onDevice: OnDevicePolish.choice)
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
  @State private var keyPresences: [CloudPolishProvider: KeyPresence] = [:]
  @State private var allowedProviders: Set<CloudPolishProvider> = []
  @State private var polishRefreshToken = 0
  @State private var note: String? {
    didSet { if let note { UIAccessibility.announce(note) } }
  }

  private var availableCloudProviders: [CloudPolishProvider] {
    CloudPolishProvider.allCases.filter {
      keyPresences[$0] == .present && allowedProviders.contains($0)
    }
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
    .task(id: polishRefreshToken) { await refreshPolishChoices() }
    .task {
      let changes = NotificationCenter.default.notifications(
        named: PolishSetup.didChangeNotification)
      for await _ in changes { polishRefreshToken += 1 }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { polishRefreshToken += 1 }
    }
  }

  private func refreshPolishChoices() async {
    let keys = PolishKeys(appGroup: appGroup)
    let settings = PolishSettings(appGroup: appGroup)
    var resolved: [CloudPolishProvider: KeyPresence] = [:]
    var allowed: Set<CloudPolishProvider> = []
    for provider in CloudPolishProvider.allCases {
      let presence = await keys.presence(for: provider)
      resolved[provider] = presence
      if presence == .present, settings?.isAllowed(provider) == true {
        allowed.insert(provider)
      }
    }
    keyPresences = resolved
    allowedProviders = allowed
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
        again(past.polishes ? "Polish again" : "Write again") {
          await runWriteAgain(item, using: .current)
        }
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
      Button("Clean up only") {
        note = nil
        Task { await runWriteAgain(item, using: .off) }
      }
      if ModelOffer.isOn, OnDevicePolish.choice.isReady {
        Button("On this iPhone (EG-1)") {
          note = nil
          Task { await runWriteAgain(item, using: .onDevice) }
        }
      }
      ForEach(availableCloudProviders, id: \.self) { provider in
        Menu(provider.name) {
          ForEach(CloudPolishModel.choices(for: provider)) { model in
            Button(model.displayName) {
              note = nil
              Task { await runWriteAgain(item, using: .cloud(model)) }
            }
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

  private func runWriteAgain(
    _ item: DictationHistoryItem, using override: PolishChoiceOverride
  ) async {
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

  @ViewBuilder private func recording(of item: DictationHistoryItem) -> some View {
    Card(spacing: 8) {
      Text("This recording was not turned into text yet.")
      Group {
        if let note {
          Text(note).quiet()
        } else if let end = item.audioExpiresAt {
          Text("It is kept until \(end, format: .dateTime.day().month(.wide)).").quiet()
        }
      }
      .font(.footnote)
    }
    if item.canRetryTranscription {
      again("Try again") {
        note = await past.tryAgain(item).map(explanation)
      }
      .buttonStyle(.main)
      progress
    }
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
