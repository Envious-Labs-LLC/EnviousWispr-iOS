import ActivityKit
import SwiftUI
import WidgetKit

struct DictationActivityWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: DictationActivity.self) { context in
      // No tint: iOS puts buttons of its own on it, which are hard to read on ours.
      StatusRow(status: Status(context)).padding(16)
    } dynamicIsland: { context in
      let status = Status(context)
      return DynamicIsland {
        DynamicIslandExpandedRegion(.bottom) { StatusRow(status: status) }
      } compactLeading: {
        Mouth(status: status, height: 18)
      } compactTrailing: {
        if let since = status.listeningSince {
          Clock(since: since, isEnding: status.isEnding).frame(maxWidth: 44)
        } else if let outcome = status.outcome {
          // The lips beside it already carry the words for VoiceOver.
          Image(systemName: outcome == .words ? "checkmark" : "exclamationmark")
            .font(.body.bold())
            .foregroundStyle(outcome == .words ? .green : .white)
            .accessibilityHidden(true)
        }
      } minimal: {
        // Room for one sign, so it shows the state.
        if status.isEnding || status.outcome == .words {
          Image(systemName: status.isEnding ? "timer" : "checkmark")
            .font(.body.bold())
            .foregroundStyle(status.isEnding ? Color(Palette.problem) : .green)
            .accessibilityLabel(status.title)
        } else {
          Mouth(status: status, height: 18)
        }
      }
      .keylineTint(Color(Palette.accent))
    }
  }
}

private struct StatusRow: View {
  let status: Status

  var body: some View {
    HStack(spacing: 10) {
      Mouth(status: status, height: 34)
      StatusText(status: status)
      if status.canFinish {
        HStack(spacing: 8) {
          CancelButton()
          FinishButton()
        }
        .fixedSize()
      }
    }
    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
  }
}

/// A state in words and pictures.
private struct Status {
  /// How a dictation ended: with words, or with nothing to show.
  enum Outcome { case words, nothing }

  let title: String
  let detail: String?
  var outcome: Outcome?
  var listeningSince: Date?
  /// The recording is in its last minute.
  var isEnding = false
  var canFinish = false

  init(_ context: ActivityViewContext<DictationActivity>) {
    guard !context.isStale else {
      // Only a dictation whose app iOS has closed is ever left standing.
      title = String(localized: "Dictation ended")
      detail = String(localized: "What you said is saved in the EnviousWispr keyboard.")
      outcome = .nothing
      return
    }
    switch context.state {
    case .starting:
      title = String(localized: "Starting")
      detail = nil
    case .listening(let since, let warning):
      title = warning ?? String(localized: "Listening")
      detail = nil
      listeningSince = since
      isEnding = warning != nil
      canFinish = true
    case .writing(let limit):
      title = String(localized: "Writing")
      detail = limit
    case .ready(let isCopied, let note, let limit):
      let place =
        isCopied ? String(localized: "Copied") : String(localized: "Your words are ready")
      title = limit ?? place
      // With a note, the limit's headline would leave out where the words went.
      let more = limit == nil ? note : note.map { "\(place). \($0)" }
      detail =
        more
        ?? (isCopied
          ? String(localized: "Paste your words, or tap Insert in the EnviousWispr keyboard.")
          : String(localized: "Tap Insert in the EnviousWispr keyboard."))
      outcome = .words
    case .failed(let message):
      title = String(localized: "No text")
      detail = message
      outcome = .nothing
    }
  }
}

private struct Mouth: View {
  let status: Status
  let height: CGFloat

  var body: some View {
    StillLips(isClosed: status.outcome == .nothing, height: height)
      .accessibilityElement()
      .accessibilityLabel(status.title)
      .accessibilityAddTraits(.isImage)
  }
}

private struct StatusText: View {
  let status: Status

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 6) {
        Text(status.title)
          .lineLimit(status.listeningSince != nil && !status.isEnding ? 1 : 2)
          .minimumScaleFactor(0.7)
          .allowsTightening(true)
        if status.outcome == .words {
          Image(systemName: "checkmark.circle.fill")
            .foregroundStyle(.green)
            .accessibilityHidden(true)
        }
      }
      .font(.headline)
      if let since = status.listeningSince {
        Clock(since: since, isEnding: status.isEnding)
          .font(.subheadline)
          .lineLimit(1)
          .minimumScaleFactor(0.75)
      } else if let detail = status.detail {
        Text(detail).font(.subheadline).lineLimit(3)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// The time so far. In the last minute, the time left, in red.
private struct Clock: View {
  let since: Date
  let isEnding: Bool

  var body: some View {
    Text(
      timerInterval: since...since.addingTimeInterval(DictationActivity.longest),
      countsDown: isEnding
    )
    .monospacedDigit()
    .foregroundStyle(isEnding ? Color(Palette.problem) : .primary)
  }
}

private struct CancelButton: View {
  var body: some View {
    Button(intent: CancelDictationIntent()) {
      Image(systemName: "xmark")
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(.primary)
        .frame(width: 48, height: 48)
        .background(.primary.opacity(0.14), in: Circle())
    }
    .buttonStyle(.plain)
    .contentShape(Circle())
    .accessibilityLabel("Cancel dictation")
  }
}

private struct FinishButton: View {
  var body: some View {
    Button(intent: FinishDictationIntent()) {
      Label("Stop", systemImage: "stop.fill")
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }
    .buttonStyle(.borderedProminent)
    .controlSize(.large)
    .tint(Color(Palette.button))
    .foregroundStyle(Color(Palette.onButton))
  }
}
