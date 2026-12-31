import SwiftUI

/// What the app does, shown on its own keyboard: a tap on the microphone, somebody talks, a tap on
/// the check, and the words are in the message.
struct KeyboardDemo: View {
  private enum Act { case ready, listening, writing, typed }

  let scale: CGFloat
  @Environment(\.accessibilityReduceMotion) private var reducesMotion
  @State private var act = Act.typed
  @State private var hasFinger = false
  @State private var isPressing = false
  private let words = String(localized: "Running ten minutes late. Go ahead and order.")

  var body: some View {
    VStack(spacing: 14) {
      message
      keyboard
    }
    // A picture, so its text stays as large as it is on the keys.
    .dynamicTypeSize(.large)
    .padding(.top, 30 * scale)
    .accessibilityHidden(true)
    .allowsHitTesting(false)
    .task {
      guard !reducesMotion else { return }
      while !Task.isCancelled { await play() }
    }
  }

  // The words hold their room from the start, so that nothing moves when they land.
  private var message: some View {
    ZStack(alignment: .topLeading) {
      Text(verbatim: words).opacity(act == .typed ? 1 : 0)
      Text("Message").foregroundStyle(Color(Palette.quiet)).opacity(act == .typed ? 0 : 1)
    }
    .multilineTextAlignment(.leading)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 18)
    .padding(.vertical, 13)
    .background(Color(Palette.field), in: .rect(cornerRadius: 24, style: .continuous))
  }

  private var keyboard: some View {
    VStack(spacing: 10) {
      strip.frame(height: 40)
      ForEach(Array(["QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM"].prefix(rows)), id: \.self) { row in
        HStack(spacing: 5) {
          ForEach(row.map(String.init), id: \.self) { letter in
            Text(verbatim: letter)
              .font(.system(size: 20))
              .frame(maxWidth: 31)
              .frame(height: 40)
              .background(Color(Palette.field), in: .rect(cornerRadius: 8, style: .continuous))
          }
        }
        .frame(maxWidth: .infinity)
      }
    }
    .padding(.horizontal, 6)
    .padding(.top, 8)
    .padding(.bottom, 14)
    .background(
      Color(Palette.text).opacity(0.09),
      in: UnevenRoundedRectangle(
        topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous)
    )
    // It goes on below. Faded, nobody takes it for one to type on.
    .mask(
      LinearGradient(
        stops: [.init(color: .black, location: 0.62), .init(color: .clear, location: 1)],
        startPoint: .top, endPoint: .bottom))
  }

  private var rows: Int { scale > 0.9 ? 3 : scale > 0.6 ? 2 : 1 }
  private var isBusy: Bool { act == .listening || act == .writing }

  /// The row above the letters, as the keyboard draws it.
  private var strip: some View {
    HStack(spacing: 0) {
      if isBusy {
        Image(systemName: "xmark")
          .font(.system(size: 15))
          .frame(width: 36, height: 36)
          .background(Color(Palette.field), in: .circle)
        HStack(spacing: 8) {
          Lips(mood: act == .listening ? .listening : .writing) { Self.voice() }
            .frame(height: 26)
          Text(act == .listening ? "Listening" : "Writing")
            .font(.system(size: 15, weight: .medium))
        }
        .frame(maxWidth: .infinity)
      } else {
        ForEach(["I", "The", "I\u{2019}m"], id: \.self) { word in
          Text(verbatim: word)
            .font(.system(size: 16))
            .foregroundStyle(Color(Palette.secondaryText))
            .frame(maxWidth: .infinity)
        }
      }
      microphone
    }
    .padding(.horizontal, 4)
  }

  private var microphone: some View {
    Image(systemName: isBusy ? "checkmark" : "mic.fill")
      .font(.system(size: 17, weight: isBusy ? .bold : .medium))
      .foregroundStyle(Color(Palette.onAccent))
      .opacity(act == .writing ? 0 : 1)
      .frame(width: 36, height: 36)
      .background(Color(Palette.accent).opacity(act == .writing ? 0.14 : 1), in: .circle)
      .overlay {
        if act == .writing { ProgressView().controlSize(.small) }
      }
      .overlay {
        if hasFinger {
          Circle()
            .fill(Color(Palette.text).opacity(0.28))
            .frame(width: 46, height: 46)
            .scaleEffect(isPressing ? 0.72 : 1)
            .offset(y: 6)
            .transition(.opacity)
        }
      }
  }

  private func play() async {
    withAnimation(.snappy) { act = .ready }
    await pause(900)
    await tap(.listening)
    await pause(2400)
    await tap(.writing)
    await pause(900)
    withAnimation(.snappy) { act = .typed }
    await pause(3000)
  }

  private func tap(_ next: Act) async {
    withAnimation(.snappy) { hasFinger = true }
    await pause(450)
    withAnimation(.snappy(duration: 0.15)) { isPressing = true }
    await pause(170)
    guard !Task.isCancelled else { return }
    withAnimation(.snappy(duration: 0.2)) {
      isPressing = false
      act = next
    }
    await pause(350)
    withAnimation { hasFinger = false }
  }

  private func pause(_ milliseconds: Int) async {
    try? await Task.sleep(for: .milliseconds(milliseconds))
  }

  /// Somebody talking: loud and soft by turns, with a breath now and then.
  private static func voice() -> Float {
    let time = Date.now.timeIntervalSinceReferenceDate
    return Float(max(0, 0.5 + 0.45 * sin(time * 7) * sin(time * 2.3)))
  }
}

/// One message of the chat a new person answers.
struct ChatBubble: View {
  enum Writer { case friend, me }

  let from: Writer
  let words: Text

  var body: some View {
    HStack(alignment: .bottom, spacing: 8) {
      if from == .friend {
        Text(verbatim: "M")
          .font(.system(size: 15, weight: .bold))
          .foregroundStyle(.white)
          .frame(width: 32, height: 32)
          .background(Color(Palette.colour(0xD9480F)), in: .circle)
      }
      words
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(Color(from == .me ? Palette.onButton : Palette.text))
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(Color(from == .me ? Palette.button : Palette.field), in: shape)
    }
    .font(.body)
    .frame(maxWidth: .infinity, alignment: from == .me ? .trailing : .leading)
    .padding(from == .me ? .leading : .trailing, 44)
    .accessibilityElement(children: .combine)
    .accessibilityLabel(from == .me ? Text("You: \(words)") : Text("Maya: \(words)"))
  }

  private var shape: UnevenRoundedRectangle {
    UnevenRoundedRectangle(
      topLeadingRadius: 21, bottomLeadingRadius: from == .me ? 21 : 6,
      bottomTrailingRadius: from == .me ? 6 : 21, topTrailingRadius: 21, style: .continuous)
  }
}

/// The three things to do in Settings, done by a finger as one watches. Both switches are there from
/// the start, and at the end it stands as Settings should.
struct SettingsFilm: View {
  @Environment(\.accessibilityReduceMotion) private var reducesMotion
  @Environment(\.dynamicTypeSize) private var textSize
  /// How many of the three are done.
  @State private var done = 0
  @State private var finger: Int?
  @State private var isPressing = false
  @State private var run = 0

  var body: some View {
    VStack(spacing: 0) {
      row(0, "Keyboards")
      line
      row(1, "EnviousWispr")
      line
      row(2, "Allow Full Access")
    }
    .padding(.horizontal, 18)
    .background(Color(Palette.field), in: RoundedRectangle.card)
    .contentShape(RoundedRectangle.card)
    .onTapGesture { run += 1 }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Tap Keyboards. Turn on EnviousWispr. Turn on Allow Full Access.")
    .task(id: run) { await play() }
  }

  private func row(_ index: Int, _ words: LocalizedStringKey) -> some View {
    HStack {
      Text(words).frame(maxWidth: .infinity, alignment: .leading)
      if index == 0 {
        Image(systemName: done > 0 ? "chevron.down" : "chevron.right")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(Color(Palette.secondaryText))
          .contentTransition(.symbolEffect(.replace))
      } else {
        Toggle("", isOn: .constant(done > index)).labelsHidden().tint(.green)
          .allowsHitTesting(false)
      }
    }
    .multilineTextAlignment(.leading)
    .frame(minHeight: 60)
    .overlay(alignment: .trailing) {
      if finger == index {
        Circle()
          .fill(Color(Palette.text).opacity(0.28))
          .frame(width: 44, height: 44)
          .scaleEffect(isPressing ? 0.72 : 1)
          .offset(x: index == 0 ? 14 : 2, y: 6)
          .transition(.opacity)
      }
    }
  }

  private var line: some View { Color(Palette.line).frame(height: 1) }

  private func play() async {
    guard !reducesMotion else {
      done = 3
      return
    }
    withAnimation { done = 0 }
    for step in 0..<3 {
      await pause(550)
      withAnimation(.snappy) { finger = step }
      await pause(500)
      withAnimation(.snappy(duration: 0.15)) { isPressing = true }
      await pause(170)
      withAnimation(.snappy) {
        isPressing = false
        done = step + 1
      }
    }
    await pause(500)
    withAnimation { finger = nil }
  }

  private func pause(_ milliseconds: Int) async {
    try? await Task.sleep(for: .milliseconds(milliseconds))
  }
}
