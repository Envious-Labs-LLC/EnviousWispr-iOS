import SwiftUI
import WidgetKit

/// Tap, talk, tap: a note that comes out tidy, without opening the app. The last ones stay there to
/// read and to copy.
struct VoiceNoteWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: VoiceNote.kind, provider: VoiceNoteTimeline()) { entry in
      VoiceNoteWidgetContent(entry: entry)
    }
    .configurationDisplayName("Voice note")
    .description("Tap and talk. Your note comes out tidy.")
    .supportedFamilies([
      .systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular,
    ])
    // On a Mac it would still record with the iPhone, wherever that lies.
    .disfavoredLocations([.iPhoneWidgetsOnMac], for: [.systemSmall, .systemMedium])
    .contentMarginsDisabled()
  }
}

/// Keeps the dark background strictly on `.systemSmall` and `.systemMedium` (Home Screen and
/// StandBy), while `.accessoryCircular` and `.accessoryRectangular` (Lock Screen) use a clear
/// container so `.vibrant` and tinted styles render naturally.
private struct VoiceNoteWidgetContent: View {
  let entry: VoiceNoteEntry

  @Environment(\.widgetFamily) private var family

  var body: some View {
    if family == .systemSmall || family == .systemMedium {
      VoiceNoteView(entry: entry)
        // iOS lays its own light over this, which makes it the near black of the pill on the Mac.
        .containerBackground(Color(Palette.colour(0x07060C)), for: .widget)
        // Always dark, as the pill on the Mac.
        .environment(\.colorScheme, .dark)
    } else {
      VoiceNoteView(entry: entry)
        .containerBackground(.clear, for: .widget)
    }
  }
}

struct VoiceNoteEntry: TimelineEntry {
  let date: Date
  private(set) var shown: VoiceNote
  let reading: NoteReading

  /// The widget as it is at that time, unless the app says more.
  init(date: Date, shown: VoiceNote, reading: NoteReading = NoteReading()) {
    self.date = date
    self.shown = shown
    self.reading = reading
    if let end = shown.stage.end, date >= end { self.shown.stage = .ready }
  }

  /// What lies beside the record button.
  enum Pane {
    case notes
    case note(VoiceNote.Note, page: Int)
    case words(String, firstLine: Int?)
    case message(String)
  }

  var pane: Pane {
    // What the person chose before something began is no answer to it.
    func isNews(_ began: Date) -> Bool { reading.chosenAt < began }
    switch shown.stage {
    case .listening(let since, _, let words, _):
      return .words(words, firstLine: isNews(since) ? nil : reading.firstLine)
    case .writing(let date, let words):
      return .words(words, firstLine: isNews(date) ? nil : reading.firstLine)
    case .saved(let date) where isNews(date):
      if let note = shown.notes.first { return .note(note, page: 0) }
    case .failed(let date, let message, _) where isNews(date):
      return .message(message)
    case .unsaved(let date) where isNews(date):
      return .message(
        String(localized: "Your note could not be saved. It is copied, so paste it somewhere."))
    case .ready, .starting, .saved, .failed, .unsaved: break
    }
    // A newer note brings the list back.
    if !isNews(shown.savedAt), let note = shown.notes.first(where: { $0.id == reading.note }) {
      return .note(note, page: reading.page)
    }
    return .notes
  }

  /// How long the lips have been moving, beside a note that is just saved. The first tap on the
  /// widget lets them come to rest, because iOS cuts their movement off then.
  var ripple: TimeInterval? {
    guard case .saved(let saved) = shown.stage,
      max(reading.chosenAt, reading.copied?.at ?? .distantPast) < saved
    else { return nil }
    return date.timeIntervalSince(saved)
  }

  /// Nil once its button has said so for long enough.
  func copied(_ note: VoiceNote.Note) -> NoteReading.Copied? {
    guard let copied = reading.copied, copied.note == note.id, date < copied.end else { return nil }
    return copied
  }
}

/// The app and the buttons say what is new. The timeline only knows when that stops being true by
/// itself.
private struct VoiceNoteTimeline: TimelineProvider {
  func placeholder(in context: Context) -> VoiceNoteEntry {
    VoiceNoteEntry(date: .now, shown: VoiceNote())
  }

  func getSnapshot(in context: Context, completion: @escaping (VoiceNoteEntry) -> Void) {
    // The gallery shows nobody's own words.
    completion(
      context.isPreview
        ? VoiceNoteEntry(date: .now, shown: .example)
        : VoiceNoteEntry(date: .now, shown: .read(), reading: reading(in: context)))
  }

  func getTimeline(
    in context: Context, completion: @escaping (Timeline<VoiceNoteEntry>) -> Void
  ) {
    let now = Date.now
    let shown = VoiceNote.read()
    let reading = reading(in: context)
    var changes = [shown.stage.end ?? now]
    if case .saved(let date) = shown.stage { changes += WavingLips.steps.map { date + $0 } }
    // While a note is in the making the app soon says more.
    if !shown.stage.isBusy {
      let calendar = Calendar.current
      // "Just now" becomes a time, that "Yesterday", and that a date.
      changes += shown.notes.prefix(3).map { $0.madeAt + NoteAge.justNow }
      changes += (1...2).compactMap {
        calendar.date(byAdding: .day, value: $0, to: calendar.startOfDay(for: now))
      }
      if let copied = reading.copied { changes.append(copied.end) }
    }
    let dates = Set(changes.filter { $0 > now && $0 < .distantFuture }).sorted()
    let entries = ([now] + dates).map {
      VoiceNoteEntry(date: $0, shown: shown, reading: reading)
    }
    completion(Timeline(entries: entries, policy: .never))
  }

  private func reading(in context: Context) -> NoteReading {
    .read(isWide: context.family != .systemSmall)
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
  fileprivate static var example: VoiceNote {
    let texts = [
      String(
        localized:
          "Landlord call. The boiler gets fixed Thursday morning, and I need to be home for that."),
      String(localized: "Gift ideas: the blue ceramic mugs for Dana, and a book for Sam."),
      String(localized: "Shopping: oat milk, two lemons, coffee filters, and the good olive oil."),
    ]
    return VoiceNote(
      notes: zip(texts, [1.0, 24, 25]).map { text, hours in
        Note(id: UUID(), text: text, madeAt: .now - hours * 3600)
      })
  }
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
