import SwiftUI

/// The recording that has no words yet: its own shape and length, so it is plain that it is safe.
struct KeptRecording: View {
  let sound: Data
  private static let bars = 38

  var body: some View {
    let shape = shape
    HStack(spacing: 14) {
      HStack(alignment: .center, spacing: 3) {
        ForEach(shape.indices, id: \.self) { bar in
          // Thinner on a small iPhone, rather than wider than its screen.
          Capsule().frame(maxWidth: 3.5).frame(height: 5 + 33 * shape[bar])
        }
      }
      .frame(maxWidth: .infinity, minHeight: 40)
      Text(Duration.seconds(seconds), format: .time(pattern: .minuteSecond))
        .font(.body.weight(.semibold))
        .monospacedDigit()
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
    .foregroundStyle(Color(Palette.accent))
    .padding(.horizontal, 24)
    .padding(.vertical, 22)
    .background(Color(Palette.surface), in: RoundedRectangle.card)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Your recording is safe.")
  }

  /// 16-bit samples, 16,000 in a second.
  private var seconds: Int { max(1, sound.count / 32_000) }

  /// The loudest moment in each bar, as a share of the loudest of all.
  private var shape: [CGFloat] {
    let peaks = sound.withUnsafeBytes { raw -> [CGFloat] in
      let samples = raw.bindMemory(to: Int16.self)
      let each = samples.count / Self.bars
      guard each > 0 else { return Array(repeating: 0, count: Self.bars) }
      return (0..<Self.bars).map { bar in
        let part = samples[(bar * each)..<((bar + 1) * each)]
        return CGFloat(part.reduce(Int32(0)) { max($0, abs(Int32($1))) })
      }
    }
    let most = max(peaks.max() ?? 1, 1)
    return peaks.map { $0 / most }
  }
}

/// One button that says Download and then fills up, so the page never changes under the thumb.
struct DownloadButton: View {
  var title: LocalizedStringKey = "Download"
  /// Nil before it begins.
  let progress: Double?
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Label(progress == nil ? title : "Downloading", systemImage: "arrow.down.to.line")
        .font(.headline)
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 54)
        .foregroundStyle(Color(Palette.onButton))
        .background(alignment: .leading) {
          Color(Palette.button).opacity(progress == nil ? 1 : 0.66)
          if let progress {
            GeometryReader { room in
              Color(Palette.button).frame(width: room.size.width * progress)
            }
            .animation(.linear(duration: 0.4), value: progress)
          }
        }
        .clipShape(.capsule)
    }
    .buttonStyle(.plain)
    .allowsHitTesting(progress == nil)
    .accessibilityValue(
      progress.map { Text($0, format: .percent.precision(.fractionLength(0))) }
        ?? Text(verbatim: ""))
  }
}

extension Locale {
  /// Only the language, such as "English", in the language of the app's words.
  var shortName: String {
    language.languageCode.flatMap { Locale.current.localizedString(forLanguageCode: $0.identifier) }
      ?? identifier
  }
}
