import UIKit

/// The EnviousWispr lips. While EnviousWispr listens they move with the voice. On the first
/// run's pages they also roll gently by themselves (`calm`), and while it writes a light passes
/// over them. Everywhere else they are still.
///
/// The lips keep their own proportions: in a frame of another shape they are as large as fits,
/// in its middle. An open mouth reaches about two fifths of their height above and below them.
///
/// Eighteen plain colour layers. iOS draws the way between two positions, so fifteen changes a
/// second look smooth and cost next to nothing.
final class LipsView: UIView {
  enum Mood { case still, calm, listening, writing, closed }

  /// How loud the voice is, from 0 to 1. Read while listening only, never written.
  var level: @MainActor () -> Float = { 0 }

  private var mood = Mood.still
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

  func show(_ mood: Mood, reducingMotion: Bool) {
    guard mood != self.mood || reducingMotion != reducesMotion else { return }
    self.mood = mood
    reducesMotion = reducingMotion
    voice = voice.map { _ in 0 }
    began = CACurrentMediaTime()
    // With Reduce Motion only listening changes anything.
    clock?.isEnabled =
      mood == .listening || (!reducingMotion && (mood == .calm || mood == .writing))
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
    // One unit for both directions, so that no frame can stretch the lips.
    let unit = min(
      bounds.width / LipsShape.size.width, bounds.height / LipsShape.size.height)
    guard unit > 0 else { return }
    let left = (bounds.width - LipsShape.size.width * unit) / 2
    let top = (bounds.height - LipsShape.size.height * unit) / 2
    let width = LipsShape.barWidth * unit
    let time = CACurrentMediaTime() - began
    CATransaction.begin()
    CATransaction.setDisableActions(duration == 0)
    CATransaction.setAnimationDuration(duration)
    CATransaction.setAnimationTimingFunction(
      CAMediaTimingFunction(name: duration > 0.1 ? .easeInEaseOut : .linear))
    for (index, column) in LipsShape.columns.enumerated() {
      let pose = pose(of: index, at: time)
      var open = column.open(apart: pose.apart, voice: pose.voice)
      if mood == .calm, !reducesMotion { open = rolled(column, index, at: time) }
      // Shut, both lips are one flat line.
      if mood == .closed { (open.upper, open.lower) = (LipsShape.line, LipsShape.line) }
      for (layer, bar) in [(bars[index].upper, open.upper), (bars[index].lower, open.lower)] {
        let height = bar.height * unit
        layer.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        layer.position = CGPoint(
          x: left + column.x * unit + width / 2, y: top + bar.y * unit + height / 2)
        layer.cornerRadius = LipsShape.barRadius * unit
        layer.opacity = pose.light
      }
    }
    CATransaction.commit()
  }

  private func pose(
    of index: Int, at time: TimeInterval
  ) -> (apart: CGFloat, voice: CGFloat, light: Float) {
    switch mood {
    case .still, .calm, .closed: return (0, 0, 1)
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

  /// The calm roll of the Mac's first run (its recording pill's "soft rail"), with its numbers:
  /// a wave of height that crosses the mouth from right to left every 1.4 s, the lower lip a
  /// little after the upper one. Both lips stay where they meet and only grow away from it.
  private func rolled(
    _ column: LipsShape.Column, _ index: Int, at time: TimeInterval
  ) -> (upper: LipsShape.Bar, lower: LipsShape.Bar) {
    func gain(after delay: TimeInterval) -> CGFloat {
      0.5 * column.reach * CGFloat(0.5 - 0.5 * cos((time - delay) * 2 * .pi / 1.4))
    }
    let delay = Double(8 - index) * 0.12
    var (up, low) = (column.upper, column.lower)
    let rise = 10 * gain(after: delay)
    up.y -= rise
    up.height += rise
    low.height += 9 * gain(after: delay + 0.12)
    return (up, low)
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
