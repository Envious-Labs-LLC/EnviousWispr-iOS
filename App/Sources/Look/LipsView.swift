import SwiftUI
import UIKit

/// The EnviousWispr lips. While EnviousWispr listens they move with the voice, and nothing else
/// ever moves them: moving lips mean that it hears you.
///
/// An open mouth reaches about two fifths of its height above and below its own frame.
struct Lips: UIViewRepresentable {
  enum Mood { case still, listening, writing, closed }

  var mood = Mood.still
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

/// Eighteen plain colour layers. iOS draws the way between two positions, so fifteen changes a
/// second look smooth and cost next to nothing.
final class LipsView: UIView {
  var level: @MainActor () -> Float = { 0 }

  private var mood = Lips.Mood.still
  private var reducesMotion = false
  private let bars = LipsShape.columns.map { _ in (upper: CALayer(), lower: CALayer()) }
  /// Runs only while the view is on screen.
  private var clock: UIUpdateLink?
  /// The voice of the last half second, newest first. It crosses the mouth from right to left.
  private var voice = [CGFloat](repeating: 0, count: 9)
  private var began: TimeInterval = 0

  private static let ticks: Float = 15

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    for bar in bars {
      for layer in [bar.upper, bar.lower] {
        layer.cornerCurve = .continuous
        self.layer.addSublayer(layer)
      }
    }
    let clock = UIUpdateLink(view: self)
    clock.addAction { [weak self] _, _ in self?.tick() }
    clock.requiresContinuousUpdates = true
    clock.preferredFrameRateRange = CAFrameRateRange(
      minimum: 10, maximum: 20, preferred: Self.ticks)
    clock.isEnabled = false
    self.clock = clock
    registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: LipsView, _) in
      view.colour()
    }
    colour()
  }

  @available(*, unavailable) required init?(coder: NSCoder) { nil }

  override var intrinsicContentSize: CGSize { LipsShape.size }

  func show(_ mood: Lips.Mood, reducingMotion: Bool) {
    guard mood != self.mood || reducingMotion != reducesMotion else { return }
    self.mood = mood
    reducesMotion = reducingMotion
    voice = voice.map { _ in 0 }
    began = CACurrentMediaTime()
    // With Reduce Motion nothing changes while it writes.
    clock?.isEnabled = mood == .listening || (mood == .writing && !reducingMotion)
    colour()
    place(over: 0.3)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    place(over: 0)
  }

  private func tick() {
    if mood == .listening {
      // Quiet speech is drawn larger than it measures: it is still heard.
      let heard = pow(CGFloat(min(max(level(), 0), 1)), 0.6)
      let last = voice[0]
      voice.removeLast()
      voice.insert(last + (heard - last) * (heard > last ? 0.85 : 0.6), at: 0)
    }
    place(over: 1 / TimeInterval(Self.ticks))
  }

  private func place(over duration: TimeInterval) {
    let unit = CGSize(
      width: bounds.width / LipsShape.size.width, height: bounds.height / LipsShape.size.height)
    guard unit.width > 0, unit.height > 0 else { return }
    // Wider than usual, as above the keys, the bars take up about half of the extra room.
    let width = LipsShape.barWidth * (unit.height + (unit.width - unit.height) * 0.55)
    let spare = LipsShape.barWidth * unit.width - width
    let time = CACurrentMediaTime() - began
    CATransaction.begin()
    CATransaction.setDisableActions(duration == 0)
    CATransaction.setAnimationDuration(duration)
    CATransaction.setAnimationTimingFunction(
      CAMediaTimingFunction(name: duration > 0.1 ? .easeInEaseOut : .linear))
    for (index, column) in LipsShape.columns.enumerated() {
      let pose = pose(of: index, at: time)
      var open = column.open(apart: pose.apart, voice: pose.voice)
      // Shut, both lips are one flat line.
      if mood == .closed { (open.upper, open.lower) = (LipsShape.line, LipsShape.line) }
      for (layer, bar) in [(bars[index].upper, open.upper), (bars[index].lower, open.lower)] {
        let height = bar.height * unit.height
        layer.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        layer.position = CGPoint(
          x: column.x * unit.width + spare / 2 + width / 2, y: bar.y * unit.height + height / 2)
        layer.cornerRadius = LipsShape.barRadius * min(unit.width, unit.height)
        layer.opacity = pose.light
      }
    }
    CATransaction.commit()
  }

  private func pose(
    of index: Int, at time: TimeInterval
  ) -> (apart: CGFloat, voice: CGFloat, light: Float) {
    switch mood {
    case .still, .closed: return (0, 0, 1)
    case .listening where reducesMotion: return (1, 0, 0.5 + 0.5 * Float(voice[0]))
    case .listening:
      // Open and breathing even in silence, because a very soft voice may measure nothing.
      let breath = CGFloat(sin(time * 2 * .pi / 2.5 - Double(index) * 0.35))
      let rest = 0.12 + 0.07 * breath
      return (1 + 0.3 * breath, rest + (1 - rest) * voice[8 - index], 1)
    case .writing where reducesMotion: return (0, 0, 0.45)
    case .writing:
      // The shape stands still and only light passes over it.
      let light = (time * 1.1).truncatingRemainder(dividingBy: 1.4) / 1.4 * 14 - 2
      return (0, 0, 0.35 + 0.65 * Float(exp(-pow(light - Double(index), 2) / 5)))
    }
  }

  private func colour() {
    let closed = Palette.quiet.resolvedColor(with: traitCollection)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for (column, bar) in zip(LipsShape.columns, bars) {
      for (layer, piece) in [(bar.upper, column.upper), (bar.lower, column.lower)] {
        layer.backgroundColor =
          mood == .closed ? closed.cgColor : Palette.colour(piece.colour).cgColor
      }
    }
    CATransaction.commit()
  }
}

/// The lips on a page of the app. At night they light up the wall behind them.
struct GlowingLips: View {
  @Environment(\.colorScheme) private var look
  @Environment(\.accessibilityReduceTransparency) private var isPlain
  var mood = Lips.Mood.still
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
