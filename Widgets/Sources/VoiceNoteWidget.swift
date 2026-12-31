import SwiftUI
import WidgetKit

/// Tap, talk, tap: a note that comes out tidy, without opening the app.
struct VoiceNoteWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: VoiceNote.kind, provider: VoiceNoteTimeline()) { entry in
      VoiceNoteView(entry: entry)
        // iOS lays its own light over this, which makes it the near black of the pill on the Mac.
        .containerBackground(Color(Palette.colour(0x07060C)), for: .widget)
        // Always dark, as the pill on the Mac.
        .environment(\.colorScheme, .dark)
    }
    .configurationDisplayName("Voice note")
    .description("Tap and talk. Your note comes out tidy.")
    .supportedFamilies([.systemSmall, .systemMedium])
    // On a Mac it would still record with the iPhone, wherever that lies.
    .disfavoredLocations([.iPhoneWidgetsOnMac], for: [.systemSmall, .systemMedium])
    .contentMarginsDisabled()
  }
}

struct VoiceNoteEntry: TimelineEntry {
  let date: Date
  let shown: VoiceNote
}

/// The app says what is new. The timeline only knows when that stops being true by itself.
private struct VoiceNoteTimeline: TimelineProvider {
  func placeholder(in context: Context) -> VoiceNoteEntry {
    VoiceNoteEntry(date: .now, shown: VoiceNote())
  }

  func getSnapshot(in context: Context, completion: @escaping (VoiceNoteEntry) -> Void) {
    // The gallery shows nobody's own words.
    completion(
      VoiceNoteEntry(date: .now, shown: context.isPreview ? .example : VoiceNote.read()))
  }

  func getTimeline(
    in context: Context, completion: @escaping (Timeline<VoiceNoteEntry>) -> Void
  ) {
    let now = Date.now
    let shown = VoiceNote.read()
    var entries: [VoiceNoteEntry] = []
    var isReadyFrom = now
    if let end = shown.stage.end, end > now {
      entries.append(VoiceNoteEntry(date: now, shown: shown))
      isReadyFrom = end
    }
    if isReadyFrom < .distantFuture {
      let ready = VoiceNote(note: shown.note)
      let calendar = Calendar.current
      let midnights = (1...2).compactMap {
        calendar.date(byAdding: .day, value: $0, to: calendar.startOfDay(for: now))
      }
      // "Just now" becomes a time, that "Yesterday", and that a date.
      let changes = [shown.note?.madeAt.addingTimeInterval(NoteAge.justNow)] + midnights
      entries += ([isReadyFrom] + changes.compactMap(\.self).filter { $0 > isReadyFrom }).map {
        VoiceNoteEntry(date: $0, shown: ready)
      }
    }
    completion(Timeline(entries: entries, policy: .never))
  }
}

extension VoiceNote.Stage {
  /// When the widget goes back to rest without a word from the app, which iOS may have closed. Nil
  /// at rest.
  fileprivate var end: Date? {
    switch self {
    case .ready: nil
    case .starting(let date): date + 60
    case .listening(let since, _, _, _): since + DictationActivity.longest + 60
    case .writing(let date, _): date + 300
    case .saved(let date): date + 8
    case .failed(let date, _, let canRetry): canRetry ? .distantFuture : date + 120
    case .unsaved(let date): date + 120
    }
  }
}

extension VoiceNote {
  fileprivate static let example = VoiceNote(
    note: Note(
      id: UUID(),
      text: String(localized: "Call the landlord. The boiler gets fixed on Thursday morning."),
      madeAt: .now - 3600))
}

/// How long ago a note was made, in as few letters as say it.
enum NoteAge {
  static let justNow: TimeInterval = 60

  static func text(of made: Date, at now: Date) -> String {
    let calendar = Calendar.current
    if now.timeIntervalSince(made) < justNow { return String(localized: "Just now") }
    if calendar.isDate(made, inSameDayAs: now) {
      return made.formatted(date: .omitted, time: .shortened)
    }
    let yesterday = calendar.date(byAdding: .day, value: -1, to: now)
    if let yesterday, calendar.isDate(made, inSameDayAs: yesterday) {
      return String(localized: "Yesterday")
    }
    return made.formatted(.dateTime.day().month())
  }
}
