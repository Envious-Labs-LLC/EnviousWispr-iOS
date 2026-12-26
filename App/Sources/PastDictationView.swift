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
        Text(Self.marked(heard, written: item.displayText))
          .textSelection(.enabled)
          // VoiceOver reads the sentence as it was heard, not in pieces.
          .accessibilityLabel(Text(verbatim: heard))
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

