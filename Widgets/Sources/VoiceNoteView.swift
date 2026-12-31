import AppIntents
import SwiftUI
import WidgetKit

/// At rest the lips and the last note. From the first tap a page of words that fills up while the
/// person talks, and ends as the finished note.
struct VoiceNoteView: View {
  let entry: VoiceNoteEntry

  @Environment(\.widgetFamily) private var family
  private var isWide: Bool { family != .systemSmall }

  var body: some View {
    stage
      .foregroundStyle(.white)
      .dynamicTypeSize(...DynamicTypeSize.xxLarge)
      .environment(\.isWide, isWide)
      .widgetURL(link)
  }

  /// For a tap that is on no button. Without a note on show the app opens as it is.
  private var link: URL? {
    guard let note = entry.shown.note else { return nil }
    switch entry.shown.stage {
    case .ready: return isWide ? VoiceNote.link(to: note.id) : nil
    case .saved: return VoiceNote.link(to: note.id)
    case .starting, .listening, .writing, .failed, .unsaved: return nil
    }
  }

  @ViewBuilder private var stage: some View {
    switch entry.shown.stage {
    case .ready:
      if isWide { LastNote(note: entry.shown.note, now: entry.date) } else { Invitation() }
    case .starting:
      Page {
        HeaderLips(pose: .atRest)
        Kicker(word: "Starting")
      }
    case .listening(let since, let isEnding, let words, let voice):
      Page(isLive: true) {
        Clock(since: since, isEnding: isEnding)
        let bars = isWide ? VoiceNote.bars : VoiceNote.bars / 2
        // Fewer on a small iPhone, clear of the button.
        ViewThatFits(in: .horizontal) {
          Voice(levels: voice, bars: bars)
          Voice(levels: voice, bars: bars * 3 / 4)
        }
        .layoutPriority(1)
        if isWide {
          Spacer(minLength: 0)
          Kicker(word: "Listening")
        }
      } content: {
        if words.isEmpty {
          Text("Listening").said().quiet(0.62)
        } else {
          NewestWords(words: words)
        }
      } button: {
        DiscButton(intent: FinishVoiceNoteIntent(), symbol: .stop)
      }
    case .writing(_, let words):
      Page(isLive: true) {
        HeaderLips(pose: .atRest)
        Kicker(word: "Writing")
      } content: {
        if !words.isEmpty { NewestWords(words: words).quiet(0.5) }
      }
    case .saved:
      Page {
        HeaderLips(pose: .grin)
        Saved()
      } content: {
        FinishedNote(text: entry.shown.note?.text ?? "")
      } button: {
        DiscButton(intent: RecordVoiceNoteIntent(), symbol: .record)
      }
    case .failed(_, let message, let canRetry):
      Page {
        HeaderLips(pose: .shut)
        Kicker(word: "No text")
      } content: {
        Text(message).said().minimumScaleFactor(0.65)
      } button: {
        DiscButton(intent: RecordVoiceNoteIntent(), symbol: canRetry ? .retry : .record)
      }
    case .unsaved:
      Page {
        HeaderLips(pose: .shut)
        Kicker(word: "Unsaved")
      } content: {
        Text("Your note is copied. Paste it somewhere to keep it.").said().minimumScaleFactor(0.65)
      } button: {
        DiscButton(intent: RecordVoiceNoteIntent(), symbol: .record)
      }
    }
  }
}

extension EnvironmentValues {
  /// The medium size, with room for more on a line.
  @Entry fileprivate var isWide = true
}

// MARK: - At rest

private struct LastNote: View {
  let note: VoiceNote.Note?
  let now: Date

  var body: some View {
    HStack(spacing: 0) {
      RestingLips()
        .padding(.horizontal, 17)
        .frame(maxWidth: .infinity)
      VStack(alignment: .leading, spacing: 0) {
        Group {
          if let note {
            Text(note.text).privacySensitive()
          } else {
            Text("Tap and talk. Your note comes out tidy.").minimumScaleFactor(0.7)
          }
        }
        .letters(17, .semibold)
        .lineLimit(3)
        .padding(.top, 20)
        .padding(.trailing, 16)
        Spacer(minLength: 0)
        HStack(spacing: 0) {
          if let note {
            Text(NoteAge.text(of: note.madeAt, at: now))
              .letters(13)
              .quiet(0.64)
              .lineLimit(1)
              .minimumScaleFactor(0.8)
          }
          Spacer(minLength: 0)
          Button(intent: RecordVoiceNoteIntent()) {
            Disc(symbol: .record, size: 38)
              .padding(EdgeInsets(top: 8, leading: 14, bottom: 14, trailing: 14))
              .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(DiscSymbol.record.name)
        }
      }
      .padding(.leading, 6)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

private struct Invitation: View {
  var body: some View {
    VStack(spacing: 0) {
      RestingLips()
        .padding(.horizontal, 20)
        .padding(.top, 16)
      // The words belong to the button, so they take the tap too.
      Button(intent: RecordVoiceNoteIntent()) {
        HStack(spacing: 6) {
          Text("Voice note")
            .letters(15, .semibold)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: .leading)
          Disc(symbol: .record, size: 38)
        }
        .padding(EdgeInsets(top: 8, leading: 18, bottom: 14, trailing: 14))
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(DiscSymbol.record.name)
    }
  }
}

/// As large as the place allows.
private struct RestingLips: View {
  var body: some View {
    GeometryReader { place in
      let shape = LipsShape.size
      let height = min(place.size.height, place.size.width * shape.height / shape.width)
      StillLips(height: height)
        .frame(width: place.size.width, height: place.size.height)
    }
    .widgetAccentable()
    // Says that the tap has arrived, while the app wakes up.
    .invalidatableContent()
    .accessibilityHidden(true)
  }
}

// MARK: - The page

/// A line that says what goes on, over the words.
private struct Page<Header: View, Content: View, Action: View>: View {
  var isLive = false
  @ViewBuilder let header: Header
  @ViewBuilder let content: Content
  @ViewBuilder let button: Action

  @Environment(\.isWide) private var isWide

  init(
    isLive: Bool = false, @ViewBuilder header: () -> Header,
    @ViewBuilder content: () -> Content = { EmptyView() },
    @ViewBuilder button: () -> Action = { EmptyView() }
  ) {
    self.isLive = isLive
    self.header = header()
    self.content = content()
    self.button = button()
  }

  var body: some View {
    let edge: CGFloat = isWide ? 16 : 14
    VStack(spacing: 0) {
      HStack(spacing: isWide ? 14 : 7) { header }
        // One line has no room for larger words.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, edge)
        // Clear of the button, where there is one.
        .padding(.trailing, Action.self == EmptyView.self ? edge : isWide ? 50 : 42)
        .frame(height: 40)
      Rectangle().fill(.white.opacity(0.17)).frame(height: 0.5)
      // Takes the whole place, also when nothing is in it.
      Color.clear
        .overlay(alignment: .topLeading) { content }
        .padding(EdgeInsets(top: 9, leading: edge, bottom: 12, trailing: edge))
    }
    .overlay(alignment: .topTrailing) { button }
    .overlay(alignment: .bottom) {
      if isLive { Glow() }
    }
  }
}

/// The time so far. In the last minute the time left, in red.
private struct Clock: View {
  let since: Date
  let isEnding: Bool

  var body: some View {
    Text(
      timerInterval: since...since.addingTimeInterval(DictationActivity.longest),
      countsDown: isEnding
    )
    .letters(14, .semibold, design: .monospaced)
    .foregroundStyle(isEnding ? Color(Palette.problem) : .white)
    .lineLimit(1)
    .minimumScaleFactor(0.7)
    // iOS gives a running clock all the width there is.
    .frame(width: 36, alignment: .leading)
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

private struct HeaderLips: View {
  let pose: StillLips.Pose

  @Environment(\.isWide) private var isWide

  var body: some View {
    let shape = LipsShape.size
    StillLips(pose: pose, height: (isWide ? 40 : 34) * shape.height / shape.width)
      .widgetAccentable()
      .accessibilityHidden(true)
  }
}

/// A small word that names what goes on.
private struct Kicker: View {
  let word: LocalizedStringKey

  var body: some View {
    Text(word)
      .letters(11, .semibold)
      .textCase(.uppercase)
      .tracking(0.6)
      .quiet(0.58)
      .lineLimit(1)
      .minimumScaleFactor(0.8)
  }
}

private struct Saved: View {
  var body: some View {
    HStack(spacing: 5) {
      Image(systemName: "checkmark").imageScale(.small).accessibilityHidden(true)
      Text("Saved").lineLimit(1).minimumScaleFactor(0.7)
    }
    .letters(13, .semibold)
    .foregroundStyle(Color(Palette.colour(0x5EE6A8)))
  }
}

/// The last lines of what was said. The oldest fade away at the top.
private struct NewestWords: View {
  let words: String

  var body: some View {
    Fitting(end: .bottom) {
      Text(words).said().fixedSize(horizontal: false, vertical: true)
    }
    .privacySensitive()
  }
}

/// From its first line, in paragraphs, as far as there is room.
private struct FinishedNote: View {
  let text: String

  var body: some View {
    let paragraphs = text.split(separator: "\n").map(String.init)
    Fitting(end: .top) {
      VStack(alignment: .leading, spacing: 8) {
        ForEach(paragraphs.indices, id: \.self) { index in
          Text(paragraphs[index]).said().fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    .privacySensitive()
  }
}

/// Shows all of it, or as much as there is room for from `end`, fading out on the other side.
private struct Fitting<Content: View>: View {
  @Environment(\.widgetRenderingMode) private var mode
  let end: VerticalEdge
  @ViewBuilder let content: Content

  var body: some View {
    let isFromTop = end == .top
    // With clear icons only the line that is cut in half fades: a faint whole one would be lost.
    let fade = mode == .fullColor ? 0.35 : 0.15
    ViewThatFits(in: .vertical) {
      content
      content
        .frame(
          minHeight: 0, maxHeight: .infinity, alignment: isFromTop ? .topLeading : .bottomLeading
        )
        .clipped()
        .mask {
          LinearGradient(
            stops: [.init(color: .clear, location: 0), .init(color: .black, location: fade)],
            startPoint: isFromTop ? .bottom : .top, endPoint: isFromTop ? .top : .bottom)
        }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// The light at the lower edge while a note is in the making.
private struct Glow: View {
  private static let colours: [UInt32] = [0xFF8C00, 0xFFD700, 0x00FA9A, 0x1E90FF]

  var body: some View {
    LinearGradient(
      colors: [.clear] + Self.colours.map { Color(Palette.colour($0)) } + [.clear],
      startPoint: .leading, endPoint: .trailing
    )
    .frame(height: 1.5)
    .padding(.horizontal, 20)
    .opacity(0.6)
    .accessibilityHidden(true)
  }
}

// MARK: - Buttons

private enum DiscSymbol {
  case record, stop, retry

  var name: LocalizedStringKey {
    switch self {
    case .record: "Record a voice note"
    case .stop: "Finish the note"
    case .retry: "Try again"
    }
  }
}

/// At the end of a page's first line. It takes taps well beyond the disc: iOS can miss one while
/// it draws the widget again, and a finger should not add to that.
private struct DiscButton<Intent: AppIntent>: View {
  let intent: Intent
  let symbol: DiscSymbol

  @Environment(\.isWide) private var isWide

  var body: some View {
    let size: CGFloat = isWide ? 28 : 26
    Button(intent: intent) {
      Disc(symbol: symbol, size: size)
        .padding(.trailing, 12)
        .padding(.leading, 14)
        .padding(.top, (40 - size) / 2)
        .padding(.bottom, 18)
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(symbol.name)
  }
}

private struct Disc: View {
  let symbol: DiscSymbol
  let size: CGFloat

  @Environment(\.widgetRenderingMode) private var mode

  var body: some View {
    // On a tinted Home Screen all has one colour, and only how much shows through differs.
    let isTinted = mode != .fullColor
    Circle()
      .fill(.white.opacity(isTinted ? 0.22 : 1))
      .frame(width: size, height: size)
      .overlay {
        mark.foregroundStyle(isTinted ? Color.white : Color(Palette.colour(0x0C0A12)))
      }
  }

  @ViewBuilder private var mark: some View {
    switch symbol {
    case .record:
      Image(systemName: "mic.fill").font(.system(size: size * 0.45, weight: .medium))
    case .retry:
      Image(systemName: "arrow.clockwise").font(.system(size: size * 0.45, weight: .bold))
    case .stop:
      RoundedRectangle(cornerRadius: size * 0.09, style: .continuous)
        .frame(width: size * 0.34, height: size * 0.34)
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
    content.opacity(mode == .fullColor ? strength : 0.85)
  }
}

/// A size of the design, which follows the person's text size.
private struct Letters: ViewModifier {
  @Environment(\.dynamicTypeSize) private var typeSize
  let size: CGFloat
  let weight: Font.Weight
  let design: Font.Design

  func body(content: Content) -> some View {
    // Not `ScaledMetric`: in a widget on an iPhone SE that stays at 1.
    let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
    let scaled = UIFontMetrics(forTextStyle: .subheadline)
      .scaledValue(for: size, compatibleWith: traits)
    content.font(.system(size: scaled, weight: weight, design: design))
  }
}

/// What is said, and what comes of it.
private struct Said: ViewModifier {
  @Environment(\.isWide) private var isWide

  func body(content: Content) -> some View {
    content.letters(isWide ? 14 : 13).lineSpacing(3)
  }
}

extension View {
  fileprivate func letters(
    _ size: CGFloat, _ weight: Font.Weight = .regular, design: Font.Design = .default
  ) -> some View {
    modifier(Letters(size: size, weight: weight, design: design))
  }

  fileprivate func said() -> some View { modifier(Said()) }

  fileprivate func quiet(_ strength: Double) -> some View { modifier(Quiet(strength: strength)) }
}
