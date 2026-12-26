import SwiftUI

/// The lips on a page of the app.
struct Lips: UIViewRepresentable {
  var mood = LipsView.Mood.still
  /// How loud the voice is, from 0 to 1. Read while listening only, never written.
  var level: @MainActor () -> Float = { 0 }

  func makeUIView(context: Context) -> LipsView { LipsView() }

  func updateUIView(_ view: LipsView, context: Context) {
    view.level = level
    view.show(mood, reducingMotion: context.environment.accessibilityReduceMotion)
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: LipsView, context: Context) -> CGSize? {
    let shape = LipsShape.size
    let width = (proposal.width ?? .infinity) / shape.width
    let height = (proposal.height ?? .infinity) / shape.height
    let scale = min(width, height).isFinite ? min(width, height) : 1
    return CGSize(width: shape.width * scale, height: shape.height * scale)
  }
}

/// The lips on a page of the app. At night they light up the wall behind them.
struct GlowingLips: View {
  @Environment(\.colorScheme) private var look
  @Environment(\.accessibilityReduceTransparency) private var isPlain
  var mood = LipsView.Mood.still
  var level: @MainActor () -> Float = { 0 }

  var body: some View {
    Lips(mood: mood, level: level)
      .background {
        if look == .dark, !isPlain, mood != .closed {
          Lips().blur(radius: 24).opacity(0.7)
        }
      }
  }
}
