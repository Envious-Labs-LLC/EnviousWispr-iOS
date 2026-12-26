import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

extension PastDictations {
  /// One for the app, so the first page and the history show the same.
  static let app = PastDictations(
    history: DictationHistory(appGroup: appGroup), speech: DictationSetup.speech,
    cleanup: DictationSetup.cleanup, polisher: DictationSetup.polisher,
    onDevice: OnDevicePolish.choice)
}

/// Everything dictated on this iPhone, until the person deletes it.
struct HistoryView: View {
  private let past = PastDictations.app
  @State private var search = ""
  @State private var isDeletingAll = false
  /// The one whose row in the list asks whether it should go.
  @State private var asking: UUID?
  @State private var couldNotDelete = false

  var body: some View {
    Group {
      // Nothing to search before the first one.
      if past.all?.isEmpty == true {
        NothingDictated()
      } else {
        list
      }
    }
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
    .closesForDictation($isDeletingAll)
    .closesForDictation($couldNotDelete)
    .alert("Not everything could be deleted", isPresented: $couldNotDelete) {
    } message: {
      Text("Your iPhone may be full. Free up some space, then try again.")
    }
  }

  private var list: some View {
    let found = past.matching(search)
    return List {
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
      if past.all != nil, found.isEmpty { ContentUnavailableView.search(text: search) }
    }
    .searchable(text: $search)
    .scrollContentBackground(.hidden)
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

/// What an iPhone backup takes. Only the recordings are marked to be left out (`BackupTests`), and
/// Apple calls that mark guidance, so the page promises no more than that the app asks.
@MainActor private var whereKept: Text {
  Text(
    "Your dictations are kept on this iPhone. If you back it up, the backup includes their text and your dictionary. EnviousWispr asks iOS to leave your recordings out."
  )
  .quiet()
}

/// The history before the first dictation: what will be here, and the button that gets there.
private struct NothingDictated: View {
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    GeometryReader { page in
      ScrollView {
        VStack(spacing: 0) {
          Spacer(minLength: 16)
          GlowingLips().frame(width: textSize.isAccessibilitySize ? 100 : 150)
          Text("Nothing dictated yet")
            .font(.headline(24, like: .title2))
            .foregroundStyle(Color(Palette.text))
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 24)
          Text("What you dictate appears here, to copy, write again or delete.")
            .quiet()
            .padding(.top, 8)
          Button("Dictate", systemImage: "mic.fill") {
            Task { try? await AppDictation.shared.toggle() }
          }
          .buttonStyle(.main)
          // Or the microphone hears VoiceOver.
          .accessibilityAddTraits(.startsMediaSession)
          .frame(maxWidth: 240)
          .padding(.top, 22)
          Spacer(minLength: 24)
          Spacer(minLength: 0)
          whereKept.font(.footnote).padding(.bottom, 16)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, minHeight: page.size.height)
      }
      .scrollBounceBehavior(.basedOnSize)
    }
  }
}

private struct PastDictationRow: View {
  let item: DictationHistoryItem

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      if item.isWritten {
        Text(verbatim: item.displayText)
          .lineLimit(3)
          .foregroundStyle(Color(Palette.text))
      } else {
        Label("Not turned into text yet", systemImage: "arrow.clockwise")
          .foregroundStyle(Color(Palette.accent))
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
    .padding(.vertical, 4)
    .accessibilityElement(children: .combine)
  }
}

/// One dictation, and what can still be done with it.
struct PastDictationView: View {
  let id: UUID
  let past: PastDictations

  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var textSize
  /// The words last copied, so that the button is ready again once they change.
  @State private var copied: String?
  @State private var isDeleting = false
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
  }

  @ViewBuilder private func words(of item: DictationHistoryItem) -> some View {
    Text(verbatim: item.displayText)
      .font(.dictation(item.displayText, in: textSize))
      .textSelection(.enabled)
      .accessibilityIdentifier("words")
      .padding(.horizontal, 18)
    ButtonPair {
      if item.canBeWrittenAgain {
        again(past.polishes ? "Polish again" : "Write again") {
          let before = item.displayText
          let problem = await past.writeAgain(item)
          let after = past.all?.first { $0.id == id }?.displayText
          note =
            problem.map(explanation)
            ?? (after == before ? String(localized: "The words stay the same.") : nil)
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
    progress
    if let note { Text(note).quiet().font(.footnote).padding(.horizontal, 18) }
    if let heard = item.record.rawText, heard != item.displayText {
      Card(spacing: 8) {
        Text("What was heard")
          .quiet()
          .font(.subheadline.weight(.semibold))
          .accessibilityAddTraits(.isHeader)
        Text(Self.marked(heard, written: item.displayText)).textSelection(.enabled)
      }
      .padding(.top, 8)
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

  /// What was heard, with the words that did not make it into the writing struck through. Capitals
  /// and punctuation do not count as a change.
  static func marked(_ heard: String, written: String) -> AttributedString {
    func plain(_ word: Substring) -> String {
      word.lowercased().trimmingCharacters(in: .punctuationCharacters)
    }
    let words = heard.split(whereSeparator: \.isWhitespace)
    let change = written.split(whereSeparator: \.isWhitespace).map(plain)
      .difference(from: words.map(plain))
    let gone = Set(
      change.removals.map { removal in
        switch removal {
        case .remove(let offset, _, _), .insert(let offset, _, _): offset
        }
      })
    var marked = AttributedString(heard)
    for index in gone {
      // With the space before it, when that word went too, so that one line runs through both.
      let start = gone.contains(index - 1) ? words[index - 1].endIndex : words[index].startIndex
      guard let range = Range(start..<words[index].endIndex, in: marked) else { continue }
      marked[range].strikethroughStyle = .single
      marked[range].foregroundColor = Color(Palette.problem)
    }
    return marked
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
