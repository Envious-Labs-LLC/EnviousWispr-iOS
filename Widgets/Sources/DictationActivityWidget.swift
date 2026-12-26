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
        StatusIcon(status: status)
      } compactTrailing: {
        if let since = status.listeningSince {
          Elapsed(since: since).frame(maxWidth: 44)
        }
      } minimal: {
        StatusIcon(status: status)
      }
      .keylineTint(Color(Palette.accent))
    }
  }
}

private struct StatusRow: View {
  let status: Status

  var body: some View {
    HStack(spacing: 12) {
      StatusIcon(status: status).font(.title2)
      StatusText(status: status)
      if status.canFinish { FinishButton().fixedSize() }
    }
  }
}

/// A state in words and pictures.
private struct Status {
  let title: String
  let detail: String?
  let icon: String
  var listeningSince: Date?
  var canFinish = false

  init(_ context: ActivityViewContext<DictationActivity>) {
    guard !context.isStale else {
      // Only a dictation whose app iOS has closed is ever left standing.
      title = String(localized: "Dictation ended")
      detail = String(localized: "What you said is saved in the EnviousWispr keyboard.")
      icon = "mic.slash.fill"
      return
    }
    switch context.state {
    case .starting:
      title = String(localized: "Starting")
      detail = nil
      icon = "mic"
    case .listening(let since, let warning):
      title = warning ?? String(localized: "Listening")
      detail = nil
      icon = warning == nil ? "mic.fill" : "timer"
      listeningSince = since
      canFinish = true
    case .writing(let limit):
      title = String(localized: "Writing")
      detail = limit
      icon = "ellipsis"
    case .ready(let isCopied, let note, let limit):
      let outcome =
        isCopied ? String(localized: "Copied") : String(localized: "Your words are ready")
      title = limit ?? outcome
      // With a note, the limit's headline would leave out where the words went.
      let more = limit == nil ? note : note.map { "\(outcome). \($0)" }
      detail =
        more
        ?? (isCopied
          ? String(
            localized: """
              If your words did not appear, paste them or tap Insert in the EnviousWispr keyboard.
              """)
          : String(
            localized: "If your words did not appear, tap Insert in the EnviousWispr keyboard."))
      icon = "checkmark"
    case .failed(let message):
      title = String(localized: "No text")
      detail = message
      icon = "exclamationmark"
    }
  }
}

private struct StatusIcon: View {
  let status: Status

  var body: some View {
    Image(systemName: status.icon)
      .foregroundStyle(Color(Palette.accent))
      .accessibilityLabel(status.title)
  }
}

private struct StatusText: View {
  let status: Status

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(status.title).font(.headline)
      if let since = status.listeningSince {
        Elapsed(since: since).font(.subheadline)
      } else if let detail = status.detail {
        Text(detail).font(.subheadline).lineLimit(3)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct Elapsed: View {
  let since: Date

  var body: some View {
    Text(
      timerInterval: since...since.addingTimeInterval(DictationActivity.longest),
      countsDown: false
    )
    .monospacedDigit()
  }
}

private struct FinishButton: View {
  var body: some View {
    Button(intent: FinishDictationIntent()) { Label("Stop", systemImage: "stop.fill") }
      .buttonStyle(.borderedProminent)
      .tint(Color(Palette.accent))
      .foregroundStyle(Color(Palette.onAccent))
  }
}
