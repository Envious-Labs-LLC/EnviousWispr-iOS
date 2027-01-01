import AppIntents
import SwiftUI
import WidgetKit

/// The lips record. Beside them lie the last notes, the words as they come, or one open note.
///
/// Every spot is a button, because iOS opens the app for a tap beside one.
struct VoiceNoteView: View {
  let entry: VoiceNoteEntry

  @Environment(\.widgetFamily) private var family

  var body: some View {
    switch family {
    case .accessoryCircular:
      LockScreenCircularView(entry: entry)
    case .accessoryRectangular:
      LockScreenRectangularView(entry: entry)
    default:
      homeScreenBody
        .foregroundStyle(.white)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .environment(\.isWide, family != .systemSmall)
    }
  }

  private var homeScreenBody: some View {
    let isWide = family != .systemSmall
    return GeometryReader { place in
      if isWide {
        HStack(spacing: 0) {
          RecordPanel(stage: entry.shown.stage, ripple: entry.ripple)
            .frame(width: (place.size.width * 0.29).rounded())
          pane
        }
      } else {
        VStack(spacing: 0) {
          RecordPanel(stage: entry.shown.stage, ripple: entry.ripple)
            .frame(height: (place.size.height * 0.32).rounded())
          pane
        }
      }
    }
  }

  /// One follows the other at once. In a fade the words of both would lie on top of each other.
  @ViewBuilder private var pane: some View {
    switch entry.pane {
    case .notes: NoteList(entry: entry).transition(.identity)
    case .note(let note, let page):
      OpenNote(note: note, page: page, copied: entry.copied(note)).transition(.identity)
    case .words(let words, let firstLine):
      LiveWords(words: words, firstLine: firstLine, stage: entry.shown.stage)
        .transition(.identity)
    case .message(let message): Message(text: message).transition(.identity)
    }
  }
}

extension EnvironmentValues {
  /// The medium size, with the record button at the side. In the small one it is on top.
  @Entry fileprivate var isWide = true
}

/// The distance between words and the edge.
private let edge: CGFloat = 14

// MARK: - The record button

/// One large button from the first tap to the last, so that nobody has to aim.
private struct RecordPanel: View {
  let stage: VoiceNote.Stage
  let ripple: TimeInterval?

  var body: some View {
    ZStack {
      // Behind the buttons, because these come and go. The same lips from one state to the next can
      // move at once. New ones would stand still until iOS shows the next entry, a second later.
      Face(lips: lips).accessibilityHidden(true)
      button
    }
    .background(.white.opacity(0.08))
  }

  private var lips: Face.Lips {
    switch stage {
    case .ready, .starting, .writing, .saved: .shown(ripple: ripple)
    case .listening: .hidden
    case .failed, .unsaved: .shut
    }
  }

  @ViewBuilder private var button: some View {
    switch stage {
    case .ready: record(Face(word: "Record"))
    case .starting: waiting(Face(word: "Starting"))
    case .listening(let since, let isEnding, _, let voice):
      Zone(intent: FinishVoiceNoteIntent()) {
        Recording(since: since, isEnding: isEnding, voice: voice)
      }
      .accessibilityLabel("Finish the note")
    case .writing: waiting(Face(word: "Writing"))
    case .saved: record(Face(word: "Saved", tint: Color(Palette.colour(0x5EE6A8))))
    case .failed(_, _, canRetry: true):
      Zone(intent: RecordVoiceNoteIntent()) { Face(word: "Try again") }
    case .failed, .unsaved: record(Face(word: "Record"))
    }
  }

  private func record(_ face: Face) -> some View {
    Zone(intent: RecordVoiceNoteIntent()) { face }.accessibilityLabel("Record a voice note")
  }

  private func waiting(_ face: Face) -> some View {
    Zone(intent: StayIntent()) { face }.accessibilityRemoveTraits(.isButton)
  }
}

/// The lips, or the word under or beside them, with the room for the other.
private struct Face: View {
  enum Lips {
    case hidden
    case shown(ripple: TimeInterval?)
    /// When nothing came out.
    case shut
  }

  var lips = Lips.hidden
  var word: LocalizedStringKey?
  var tint = Color.white

  @Environment(\.isWide) private var isWide

  var body: some View {
    let layout =
      isWide ? AnyLayout(VStackLayout(spacing: 9)) : AnyLayout(HStackLayout(spacing: 10))
    layout {
      mark
        .widgetAccentable()
        .accessibilityHidden(true)
      (word.map { Text($0) } ?? Text(verbatim: " "))
        .letters(isWide ? 13 : 15, .semibold)
        .foregroundStyle(tint)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        // Says that the tap has arrived, while the app wakes up. Only on the word: around the lips
        // too, iOS took the taps in the middle for itself and opened the app.
        .invalidatableContent()
    }
    .padding(.horizontal, isWide ? 8 : edge)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isWide ? .center : .leading)
  }

  @ViewBuilder private var mark: some View {
    let height = (isWide ? 57 : 40) * LipsShape.size.height / LipsShape.size.width
    let (isShown, ripple): (Bool, TimeInterval?) =
      if case .shown(let ripple) = lips { (true, ripple) } else { (false, nil) }
    ZStack {
      WavingLips(height: height, time: ripple, isShown: isShown)
      if case .shut = lips { StillLips(isClosed: true, height: height).transition(.identity) }
    }
  }
}

private struct Recording: View {
  let since: Date
  let isEnding: Bool
  let voice: [Float]

  @Environment(\.isWide) private var isWide

  var body: some View {
    let clock = Clock(since: since, isEnding: isEnding)
    Group {
      if isWide {
        VStack(spacing: 11) {
          clock
          Voice(levels: voice, bars: VoiceNote.bars)
          StopDisc(size: 34)
        }
      } else {
        HStack(spacing: 0) {
          clock
          Spacer(minLength: 4)
          Voice(levels: voice, bars: VoiceNote.bars * 3 / 4)
          Spacer(minLength: 4)
          StopDisc(size: 30)
        }
        // One line has no room for larger words.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .padding(.horizontal, edge)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

/// The time so far. In the last minute the time left, in red.
private struct Clock: View {
  let since: Date
  let isEnding: Bool

  @Environment(\.isWide) private var isWide

  var body: some View {
    let layout =
      isWide
      ? AnyLayout(HStackLayout(spacing: 4))
      : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
    layout {
      Text(
        timerInterval: since...since.addingTimeInterval(DictationActivity.longest),
        countsDown: isEnding
      )
      .letters(14, .semibold, design: .monospaced)
      .minimumScaleFactor(0.7)
      .multilineTextAlignment(isWide && !isEnding ? .center : .leading)
      // iOS gives a running clock all the width there is.
      .frame(width: isWide && !isEnding ? 60 : 36, alignment: isWide ? .center : .leading)
      if isEnding { Text("left").letters(12, .semibold) }
    }
    .foregroundStyle(isEnding ? Color(Palette.problem) : .white)
    .lineLimit(1)
  }
}

/// How loud the voice was a moment ago, each bar in its colour of the rainbow.
private struct Voice: View {
  let levels: [Float]
  let bars: Int

  private static let rainbow = Gradient(
    colors: [0xFF2A40, 0xFF8C00, 0xFFD700, 0xADFF2F, 0x00FA9A, 0x00FFFF, 0x1E90FF, 0x8A2BE2]
      .map { Color(Palette.colour($0)) })

  var body: some View {
    Canvas { context, size in
      // The newest on the right. What nobody has said yet is quiet.
      let quiet = [Float](repeating: 0, count: max(0, bars - levels.count))
      var shape = Path()
      for (index, level) in (quiet + levels.suffix(bars)).enumerated() {
        let height = max(3, size.height * CGFloat(min(1, max(0, level))))
        shape.addRoundedRect(
          in: CGRect(
            x: CGFloat(index) * 5, y: (size.height - height) / 2, width: 3, height: height),
          cornerSize: CGSize(width: 1.5, height: 1.5))
      }
      context.fill(
        shape,
        with: .linearGradient(
          Self.rainbow, startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
    }
    .frame(width: CGFloat(bars) * 5 - 2, height: 22)
    .widgetAccentable()
    .accessibilityHidden(true)
  }
}

private struct StopDisc: View {
  let size: CGFloat

  @Environment(\.widgetRenderingMode) private var mode

  var body: some View {
    // On a tinted Home Screen all has one colour, and only how much shows through differs.
    let isTinted = mode != .fullColor
    Circle()
      .fill(.white.opacity(isTinted ? 0.22 : 1))
      .strokeBorder(.white.opacity(isTinted ? 0.8 : 0), lineWidth: 1.5)
      .frame(width: size, height: size)
      .overlay {
        RoundedRectangle(cornerRadius: size * 0.09, style: .continuous)
          .fill(isTinted ? Color.white : Color(Palette.colour(0x0C0A12)))
          .frame(width: size * 0.34, height: size * 0.34)
      }
      .accessibilityHidden(true)
  }
}

// MARK: - The notes

private struct NoteList: View {
  let entry: VoiceNoteEntry

  @Environment(\.isWide) private var isWide

  var body: some View {
    let notes = Array(entry.shown.notes.prefix(isWide ? 3 : 1))
    if notes.isEmpty {
      Zone(intent: RecordVoiceNoteIntent()) {
        Text("Tap and talk. Your note comes out tidy.")
          .letters(isWide ? 17 : 14, .semibold)
          .lineLimit(4)
          .minimumScaleFactor(0.7)
          .padding(.horizontal, edge)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      }
      // The record button beside it says the same.
      .accessibilityHidden(true)
    } else {
      VStack(spacing: 0) {
        ForEach(notes) { note in
          HStack(spacing: 0) {
            Zone(intent: ReadNoteIntent(note.id, isWide: isWide)) {
              Summary(note: note, now: entry.date, listed: notes.count)
            }
            .accessibilityHint("Opens the note here")
            // The small one has no room for it until the note is open.
            if isWide { CopyButton(note: note, copied: entry.copied(note)).frame(width: 48) }
          }
          .overlay(alignment: .top) {
            if note.id != notes.first?.id {
              Rectangle()
                .fill(.white.opacity(0.17))
                .frame(height: 0.5)
                .padding(.leading, edge)
                .allowsHitTesting(false)
            }
          }
        }
      }
    }
  }
}

/// Its first words and its age, in as many lines as the others in the list leave it.
private struct Summary: View {
  let note: VoiceNote.Note
  let now: Date
  let listed: Int

  @Environment(\.isWide) private var isWide

  var body: some View {
    let isOneOfMany = listed > 2
    let words = isOneOfMany ? note.text.titleAndRest : (title: note.text.onOneLine, rest: "")
    VStack(alignment: .leading, spacing: isOneOfMany ? 2 : 4) {
      Text(words.title)
        .letters(14, .semibold)
        .lineLimit(isOneOfMany ? 1 : listed == 2 ? 2 : isWide ? 4 : 3)
        .privacySensitive()
      HStack(spacing: 7) {
        Text(NoteAge.text(of: note.madeAt, at: now)).layoutPriority(1)
        if !words.rest.isEmpty { Text(words.rest).privacySensitive() }
      }
      .letters(12)
      .quiet(0.64)
      .lineLimit(1)
    }
    .padding(.leading, edge)
    .padding(.trailing, isWide ? 0 : edge)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }
}

extension String {
  fileprivate var onOneLine: String {
    split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  /// The first sentence, and what follows it. A long one takes all the room, so nothing follows.
  fileprivate var titleAndRest: (title: String, rest: String) {
    var end = endIndex
    enumerateSubstrings(in: startIndex..., options: [.bySentences, .substringNotRequired]) {
      _, sentence, _, stop in
      end = sentence.upperBound
      stop = true
    }
    let title = String(self[..<end]).onOneLine
    guard title.count <= 60 else { return (onOneLine, "") }
    return (title, String(self[end...]).onOneLine)
  }
}

private struct OpenNote: View {
  let note: VoiceNote.Note
  let page: Int
  let copied: NoteReading.Copied?

  @Environment(\.isWide) private var isWide

  var body: some View {
    Sheet(text: note.text) { fit in
      let pages = fit.lines.pages(of: fit.count)
      let page = min(max(0, page), pages.count - 1)
      let isLast = page == pages.count - 1
      Zone(intent: turn(to: isLast ? 0 : page + 1)) { Page(lines: pages[page], fit: fit) }
        .accessibilityLabel(pages[page].spoken)
        .accessibilityValue(pages.count > 1 ? "Page \(page + 1) of \(pages.count)" : "")
        .accessibilityHint(pages.count > 1 ? "Turns the page" : "")
        .privacySensitive()
      HStack(spacing: 0) {
        Tool(
          symbol: "chevron.left", name: "Back to your notes",
          intent: ReadNoteIntent(nil, isWide: isWide))
        Tool(
          symbol: "chevron.up", name: "Page up", intent: turn(to: page - 1),
          isIdle: page == 0)
        Tool(
          symbol: "chevron.down", name: "Page down", intent: turn(to: page + 1),
          isIdle: isLast)
        CopyButton(note: note, copied: copied)
      }
      .frame(height: fit.barHeight)
    }
  }

  private func turn(to page: Int) -> ReadNoteIntent {
    ReadNoteIntent(note.id, page: page, isWide: isWide)
  }
}

private struct CopyButton: View {
  let note: VoiceNote.Note
  let copied: NoteReading.Copied?

  @Environment(\.isWide) private var isWide

  var body: some View {
    let intent = CopyNoteIntent(note.id, isWide: isWide)
    switch copied?.worked {
    case nil: Tool(symbol: "doc.on.doc", name: "Copy", intent: intent)
    case true?:
      Tool(
        symbol: "checkmark", name: "Copied", intent: intent,
        tint: Color(Palette.colour(0x5EE6A8)))
    case false?:
      Tool(
        symbol: "exclamationmark.triangle", name: "Not copied", intent: intent,
        tint: Color(Palette.problem))
    }
  }
}

// MARK: - While a note is in the making

/// The newest words, or those the person looks back at.
private struct LiveWords: View {
  let words: String
  let firstLine: Int?
  let stage: VoiceNote.Stage

  @Environment(\.isWide) private var isWide

  var body: some View {
    Sheet(text: words) { fit in
      let lines = fit.lines.all
      let newest = max(0, lines.count - fit.count)
      let first = min(max(0, firstLine ?? newest), newest)
      let shown =
        words.isEmpty
        ? [TextLines.Line(text: String(localized: "Listening"))]
        : Array(lines[first...].prefix(fit.count))
      Zone(intent: StayIntent()) {
        Page(lines: shown, fit: fit).quiet(words.isEmpty ? 0.62 : 1)
      }
      .accessibilityLabel(shown.spoken)
      .accessibilityRemoveTraits(.isButton)
      .privacySensitive()
      HStack(spacing: 0) {
        Zone(intent: StayIntent()) {
          Text(status)
            .letters(13)
            .quiet(0.64)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.leading, edge)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .accessibilityHidden(true)
        .frame(width: fit.width / 2)
        Tool(
          symbol: "chevron.up", name: "Earlier words",
          intent: LookBackIntent(to: max(0, first - fit.count), isWide: isWide),
          isIdle: first == 0)
        Tool(
          symbol: "chevron.down", name: "Newest words",
          intent: LookBackIntent(to: nil, isWide: isWide), isIdle: first == newest
        )
        .overlay {
          // There is more below.
          if first < newest {
            Circle()
              .fill(Color(Palette.colour(0x5EE6A8)))
              .frame(width: 6, height: 6)
              .offset(x: 13, y: -9)
              .allowsHitTesting(false)
          }
        }
      }
      .frame(height: fit.barHeight)
    }
  }

  private var status: LocalizedStringKey {
    if case .writing = stage { return "Tidying up" }
    // The small one says so with its clock alone.
    return isWide && !words.isEmpty ? "Listening" : ""
  }
}

/// Why there is no note. A tap puts it away.
private struct Message: View {
  let text: String

  @Environment(\.isWide) private var isWide

  var body: some View {
    Zone(intent: ReadNoteIntent(nil, isWide: isWide)) {
      Text(text)
        .letters(isWide ? 14 : 13)
        .lineSpacing(3)
        .minimumScaleFactor(0.65)
        .padding(.horizontal, edge)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
    .accessibilityHint("Goes back to your notes")
  }
}

// MARK: - A page of words

/// How many lines fit over a row of buttons, and how high they stand.
private struct Fit {
  let lines: TextLines
  let count: Int
  let lineHeight: CGFloat
  let top: CGFloat
  let width: CGFloat
  let barHeight: CGFloat
}

/// Words, and under them a row of buttons.
private struct Sheet<Content: View>: View {
  let text: String
  @ViewBuilder let content: (Fit) -> Content

  @Environment(\.isWide) private var isWide
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.legibilityWeight) private var boldness

  var body: some View {
    GeometryReader { place in
      VStack(spacing: 0) { content(fit(in: place.size)) }
    }
  }

  private func fit(in size: CGSize) -> Fit {
    // With Bold Text in Settings the letters are wider.
    let font = UIFont.systemFont(
      ofSize: typeSize.grown(Page.letters(isWide)), weight: boldness == .bold ? .bold : .regular)
    let barHeight = min(44, size.height * 0.4)
    let top: CGFloat = isWide ? 10 : 7
    let room = max(0, size.height - barHeight - top)
    let count = max(1, Int(room / (font.lineHeight + 1.5)))
    return Fit(
      lines: TextLines(text, font: font, width: size.width - 2 * edge), count: count,
      lineHeight: min(font.lineHeight + 3.5, room / CGFloat(count)), top: top, width: size.width,
      barHeight: barHeight)
  }
}

private struct Page: View {
  let lines: [TextLines.Line]
  let fit: Fit

  @Environment(\.isWide) private var isWide

  static func letters(_ isWide: Bool) -> CGFloat { isWide ? 14 : 13 }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(lines.indices, id: \.self) { index in
        Text(lines[index].alone)
          .letters(Self.letters(isWide))
          .lineLimit(1)
          // One that comes out wider than measured is not cut.
          .minimumScaleFactor(0.8)
          .frame(height: fit.lineHeight)
          // At once, or lines of the old page would stand between those of the new one.
          .contentTransition(.identity)
          .transition(.identity)
      }
    }
    .padding(.top, fit.top)
    .padding(.horizontal, edge)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

// MARK: - Buttons

/// A button that takes all the place it gets. One follows the other at once, so that both halves of
/// the widget change together.
private struct Zone<Intent: AppIntent, Content: View>: View {
  let intent: Intent
  @ViewBuilder let content: Content

  var body: some View {
    Button(intent: intent) { content.contentShape(.rect) }.buttonStyle(.plain).transition(.identity)
  }
}

private struct Tool<Intent: AppIntent>: View {
  let symbol: String
  let name: LocalizedStringKey
  let intent: Intent
  /// Nothing further that way. It still takes the tap, and does nothing.
  var isIdle = false
  var tint = Color.white

  var body: some View {
    let mark = Image(systemName: symbol)
      .font(.system(size: 15, weight: .semibold))
      .foregroundStyle(tint)
      .opacity(isIdle ? 0.3 : 0.9)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    if isIdle {
      Zone(intent: StayIntent()) { mark.accessibilityHidden(true) }.accessibilityHidden(true)
    } else {
      Zone(intent: intent) { mark }.accessibilityLabel(name)
    }
  }
}

// MARK: - Letters

/// Steps back behind the words around it. With clear icons iOS puts the wallpaper behind the
/// widget, where faint letters would be lost.
private struct Quiet: ViewModifier {
  @Environment(\.widgetRenderingMode) private var mode
  let strength: Double

  func body(content: Content) -> some View {
    content.opacity(mode == .fullColor ? strength : max(strength, 0.85))
  }
}

extension DynamicTypeSize {
  /// A size of the design, as the text size in Settings has it.
  fileprivate func grown(_ size: CGFloat) -> CGFloat {
    // Not `ScaledMetric`: in a widget on an iPhone SE that stays at 1.
    let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(self))
    return UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: size, compatibleWith: traits)
  }
}

private struct Letters: ViewModifier {
  @Environment(\.dynamicTypeSize) private var typeSize
  let size: CGFloat
  let weight: Font.Weight
  let design: Font.Design

  func body(content: Content) -> some View {
    content.font(.system(size: typeSize.grown(size), weight: weight, design: design))
  }
}

extension View {
  fileprivate func letters(
    _ size: CGFloat, _ weight: Font.Weight = .regular, design: Font.Design = .default
  ) -> some View {
    modifier(Letters(size: size, weight: weight, design: design))
  }

  fileprivate func quiet(_ strength: Double) -> some View { modifier(Quiet(strength: strength)) }
}

// MARK: - Lock Screen & StandBy

private struct LockScreenCircularView: View {
  let entry: VoiceNoteEntry

  var body: some View {
    let presentation = VoiceNoteLockScreen.presentation(
      for: entry.shown.stage, notes: entry.shown.notes)
    LockScreenZone(action: presentation.action) {
      ZStack {
        AccessoryWidgetBackground()
        VStack(spacing: 2) {
          Image(systemName: presentation.circularSymbol)
            .font(.system(size: 16, weight: .semibold))
            .widgetAccentable()
            .accessibilityHidden(true)
          if let since = presentation.listeningSince {
            Text(
              timerInterval: since...since.addingTimeInterval(DictationActivity.longest),
              countsDown: presentation.isEnding
            )
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .privacySensitive()
          } else {
            let word = Text(LocalizedStringKey(presentation.circularWord))
              .font(.system(size: 10, weight: .semibold))
              .lineLimit(1)
              .minimumScaleFactor(0.6)
              .invalidatableContent()
            if presentation.action == .stay || presentation.showsSavedBadge {
              word.privacySensitive()
            } else {
              word
            }
          }
        }
        .padding(5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .accessibilityLabel(Text(LocalizedStringKey(presentation.circularAccessibilityLabel)))
  }
}

private struct LockScreenRectangularView: View {
  let entry: VoiceNoteEntry

  var body: some View {
    let presentation = VoiceNoteLockScreen.presentation(
      for: entry.shown.stage, notes: entry.shown.notes)
    LockScreenZone(action: presentation.action) {
      VStack(alignment: .leading, spacing: 2) {
        header(for: presentation)
        detail(for: presentation)
      }
      .padding(.horizontal, 2)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
  }

  @ViewBuilder private func header(for presentation: VoiceNoteLockScreen) -> some View {
    HStack(spacing: 4) {
      Image(systemName: presentation.circularSymbol)
        .font(.caption.weight(.semibold))
        .widgetAccentable()
        .accessibilityHidden(true)
      if let since = presentation.listeningSince {
        Text(LocalizedStringKey(presentation.rectangularTitle))
          .font(.caption.weight(.semibold))
          .lineLimit(1)
          .minimumScaleFactor(0.75)
          .privacySensitive()
        Spacer(minLength: 4)
        Text(
          timerInterval: since...since.addingTimeInterval(DictationActivity.longest),
          countsDown: presentation.isEnding
        )
        .font(.caption.weight(.semibold).monospacedDigit())
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .privacySensitive()
      } else if let note = presentation.savedNote {
        Text(presentation.showsSavedBadge ? "Saved" : "Voice note")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .minimumScaleFactor(0.75)
        Spacer(minLength: 4)
        Text(NoteAge.text(of: note.madeAt, at: entry.date))
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .layoutPriority(1)
          .privacySensitive()
      } else {
        let title = Text(LocalizedStringKey(presentation.rectangularTitle))
          .font(.headline)
          .lineLimit(1)
          .minimumScaleFactor(0.75)
          .invalidatableContent()
        if presentation.isSensitive {
          title.privacySensitive()
        } else {
          title
        }
      }
    }
  }

  @ViewBuilder private func detail(for presentation: VoiceNoteLockScreen) -> some View {
    if presentation.savedNote != nil {
      Text(presentation.rectangularTitle)
        .font(.subheadline.weight(.semibold))
        .lineLimit(2)
        .minimumScaleFactor(0.75)
        .privacySensitive()
    } else if let detail = presentation.rectangularDetail {
      if presentation.isSensitive {
        Text(detail)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(2)
          .minimumScaleFactor(0.75)
          .privacySensitive()
      } else {
        Text(LocalizedStringKey(detail))
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(2)
          .minimumScaleFactor(0.75)
      }
    }
  }
}

private struct LockScreenZone<Content: View>: View {
  let action: VoiceNoteLockScreenAction
  @ViewBuilder let content: Content

  var body: some View {
    switch action {
    case .record:
      Zone(intent: RecordVoiceNoteIntent()) { content }
    case .finish:
      Zone(intent: FinishVoiceNoteIntent()) { content }
    case .stay:
      Zone(intent: StayIntent()) { content }.accessibilityRemoveTraits(.isButton)
    }
  }
}
