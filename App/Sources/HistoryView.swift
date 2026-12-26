import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

extension PastDictations {
  /// One for the app, so the first page and the history show the same.
  static let app = PastDictations(
    history: DictationHistory(appGroup: appGroup), speech: DictationSetup.speech,
    cleanup: DictationSetup.cleanup, polisher: DictationSetup.polisher)
}

/// Everything dictated on this iPhone, until the person deletes it.
struct HistoryView: View {
  @Environment(\.scenePhase) private var scenePhase
  private let past = PastDictations.app
  @State private var search = ""
  @State private var isDeletingAll = false
  /// The one whose row in the list asks whether it should go.
  @State private var asking: UUID?
  @State private var couldNotDelete = false

  var body: some View {
    let found = past.matching(search)
    List {
      ForEach(days(of: found), id: \.first?.id) { day in
        Section {
          ForEach(day) { item in
            NavigationLink {
              PastDictationView(id: item.id, past: past)
            } label: {
              PastDictationRow(item: item)
            }
            // No destructive role: that takes the row away before the question is answered.
            .swipeActions {
              Button("Delete", systemImage: "trash") { asking = item.id }.tint(.red)
            }
            .asksBeforeDeleting(
              Binding(get: { asking == item.id }, set: { if !$0 { asking = nil } })
            ) { delete([item.id]) }
          }
        } header: {
          if let date = day.first?.record.createdAt { Text(Self.day.string(from: date)).quiet() }
        }
        .listRowBackground(Color(Palette.surface))
      }
      // Said here too, because the empty page is gone after the first dictation.
      if search.isEmpty, !found.isEmpty {
        Section {
        } footer: {
          whereKept
        }
      }
    }
    .overlay {
      if past.all?.isEmpty == true {
        ContentUnavailableView(
          "Nothing dictated yet", systemImage: "text.bubble", description: whereKept)
      } else if past.all != nil, found.isEmpty {
        ContentUnavailableView.search(text: search)
      }
    }
    .searchable(text: $search)
    .scrollContentBackground(.hidden)
    .background(Wall())
    .navigationTitle("History")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if past.all?.isEmpty == false {
        Button("Delete all") { isDeletingAll = true }
          .confirmationDialog(
            "Delete everything you dictated from this iPhone?", isPresented: $isDeletingAll,
            titleVisibility: .visible
          ) {
            Button("Delete all", role: .destructive) { delete(past.all?.map(\.id) ?? []) }
          }
      }
    }
    // The keyboard adds to it while the app is away.
    .task(id: scenePhase) { if scenePhase == .active { await past.refresh() } }
    // So does a dictation in the app, which goes on while this page is open.
    .onChange(of: AppDictation.shared.session.isWriting) { _, isWriting in
      if !isWriting { Task { await past.refresh() } }
    }
    .closesForDictation($isDeletingAll)
    .closesForDictation($couldNotDelete)
    .alert("Not everything could be deleted", isPresented: $couldNotDelete) {
    } message: {
      Text("Your iPhone may be full. Free up some space, then try again.")
    }
  }

  /// What an iPhone backup takes. Only the recordings are marked to be left out (`BackupTests`), and
  /// Apple calls that mark guidance, so the page promises no more than that the app asks.
  private var whereKept: Text {
    Text(
      "Your dictations are kept on this iPhone. If you back it up, the backup includes their text and your dictionary. EnviousWispr asks iOS to leave your recordings out."
    )
    .quiet()
  }

  private static let day = {
    let format = DateFormatter()
    format.dateStyle = .long
    format.doesRelativeDateFormatting = true
    return format
  }()

  private func days(of items: [DictationHistoryItem]) -> [[DictationHistoryItem]] {
    items.reduce(into: []) { days, item in
      if let last = days.last?.last,
        Calendar.current.isDate(last.record.createdAt, inSameDayAs: item.record.createdAt)
      {
        days[days.count - 1].append(item)
      } else {
        days.append([item])
      }
    }
  }

  private func delete(_ ids: [UUID]) {
    Task { couldNotDelete = await !past.delete(ids) }
  }
}

private struct PastDictationRow: View {
  let item: DictationHistoryItem

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      if item.isWritten {
        Text(verbatim: item.displayText).lineLimit(3)
      } else {
        Text("Not turned into text yet").italic()
      }
      Group {
        if item.status == .readyToInsert {
          Text("\(item.time), waiting in the keyboard")
        } else {
          Text(item.time)
        }
      }
      .font(.footnote).foregroundStyle(Color(Palette.secondaryText))
    }
    .accessibilityElement(children: .combine)
  }
}

/// One dictation, and what can still be done with it.
struct PastDictationView: View {
  let id: UUID
  let past: PastDictations

  @Environment(\.dismiss) private var dismiss
  /// The words last copied, so that the button is ready again once they change.
  @State private var copied: String?
  @State private var isDeleting = false
  @State private var note: String? {
    didSet { if let note { UIAccessibility.announce(note) } }
  }

  var body: some View {
    Form {
      if let item = past.all?.first(where: { $0.id == id }) {
        if item.isWritten { words(of: item) } else { recording(of: item) }
        Button("Delete", role: .destructive) { isDeleting = true }
          .asksBeforeDeleting($isDeleting) {
            Task {
              if await past.delete([id]) {
                dismiss()
              } else {
                note = String(localized: "That could not be deleted. Your iPhone may be full.")
              }
            }
          }
          .foregroundStyle(Color(Palette.problem))
          .listRowBackground(Color(Palette.surface))
      }
    }
    .scrollContentBackground(.hidden)
    .background(Wall())
    .navigationTitle("Dictation")
    .navigationBarTitleDisplayMode(.inline)
  }

  @ViewBuilder private func words(of item: DictationHistoryItem) -> some View {
    Section {
      Text(verbatim: item.displayText)
        .textSelection(.enabled)
        .accessibilityIdentifier("words")
      Button(copied == item.displayText ? "Copied" : "Copy", systemImage: "doc.on.doc") {
        UIPasteboard.general.string = item.displayText
        copied = item.displayText
      }
      if item.canBeWrittenAgain {
        again(DictationSetup.polisher.chosenModel == nil ? "Write again" : "Polish again") {
          let before = item.displayText
          let problem = await past.writeAgain(item)
          let after = past.all?.first { $0.id == id }?.displayText
          note =
            problem.map(explanation)
            ?? (after == before ? String(localized: "The words stay the same.") : nil)
        }
      }
    } header: {
      Text(item.record.createdAt, format: .dateTime.weekday(.wide).day().month().hour().minute())
        .quiet()
    } footer: {
      if let note { Text(note).quiet() }
    }
    .listRowBackground(Color(Palette.surface))
    if let heard = item.record.rawText, heard != item.displayText {
      Section {
        Text(verbatim: heard).textSelection(.enabled)
      } header: {
        Text("What was heard").quiet()
      }
      .listRowBackground(Color(Palette.surface))
    }
  }

  private func recording(of item: DictationHistoryItem) -> some View {
    Section {
      Text("This recording was not turned into text yet.")
      if item.canRetryTranscription {
        again("Try again") {
          note = await past.tryAgain(item).map(explanation)
        }
      }
    } header: {
      Text(item.record.createdAt, format: .dateTime.weekday(.wide).day().month().hour().minute())
        .quiet()
    } footer: {
      if let note {
        Text(note).quiet()
      } else if let end = item.audioExpiresAt {
        Text("It is kept until \(end, format: .dateTime.day().month(.wide)).").quiet()
      }
    }
    .listRowBackground(Color(Palette.surface))
  }

  private func again(
    _ title: LocalizedStringKey, _ act: @escaping @MainActor () async -> Void
  ) -> some View {
    HStack {
      Button(title, systemImage: "arrow.clockwise") {
        note = nil
        Task { await act() }
      }
      if past.writing.contains(id) {
        Spacer()
        ProgressView()
      }
    }
    .disabled(past.writing.contains(id))
  }

  private func explanation(_ problem: PastDictations.Problem) -> String {
    switch problem {
    case .polish(let problem): problem.explanation
    case .notSaved: String(localized: "That could not be saved. Your iPhone may be full.")
    case .speech(.nothingHeard): String(localized: "Nothing was heard in this recording.")
    case .speech(.languageNotReady):
      String(localized: "Download your speech language on the first page, then try again.")
    case .speech(.languageNotSupported): DictationSession.Problem.languageNotSupported.explanation
    case .speech: String(localized: "That did not work.")
    }
  }
}

extension View {
  /// Deleting one dictation cannot be undone either, so its page and its row ask first.
  fileprivate func asksBeforeDeleting(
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
  fileprivate var time: String { record.createdAt.formatted(date: .omitted, time: .shortened) }
}

#Preview { NavigationStack { HistoryView() } }
