import UIKit

/// The EnviousWispr lips. While EnviousWispr listens they move with the voice as the lips of the
/// Mac's smallest recording pill do: they stay together as the logo, each bar grows with the
/// voice, and the wave rolls from right to left. In silence they are the plain logo. On the first
/// run's pages the same wave rolls gently by itself (`calm`), and while it writes a light passes
/// over them. Everywhere else they are still.
///
/// The lips keep their own proportions: in a frame of another shape they are as large as fits,
/// in its middle. A full voice reaches beyond them (`LipsShape.heightWithFullVoice`).
///
/// Eighteen plain colour layers. iOS draws the way between two positions, so a few changes a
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
  /// The voice heard of late, oldest first. It crosses the mouth from right to left.
  private var heard: [(time: TimeInterval, level: CGFloat)] = []
  /// Whether the last reading that moved anything has said to be at rest.
  private var isResting = true
  private var began: TimeInterval = 0

  /// While it listens, a reading every 50 ms, as on the Mac.
  private static let readings: Float = 20
  private static let ticks: Float = 15

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    for bar in bars {
      // Each lip is held where the two meet, so that it grows away from there.
      bar.upper.anchorPoint = CGPoint(x: 0.5, y: 1)
      bar.lower.anchorPoint = CGPoint(x: 0.5, y: 0)
      for layer in [bar.upper, bar.lower] {
        layer.cornerCurve = .continuous
        self.layer.addSublayer(layer)
      }
    }
    let clock = UIUpdateLink(view: self)
    clock.addAction { [weak self] _, _ in self?.tick() }
    clock.requiresContinuousUpdates = true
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
    heard = []
    isResting = true
    for bar in bars {
      bar.upper.removeAllAnimations()
      bar.lower.removeAllAnimations()
    }
    began = CACurrentMediaTime()
    // With Reduce Motion only listening changes anything.
    clock?.isEnabled =
      mood == .listening || (!reducingMotion && (mood == .calm || mood == .writing))
    let rate = mood == .listening ? Self.readings : Self.ticks
    clock?.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 20, preferred: rate)
    colour()
    place(over: 0.3)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    place(over: 0)
  }

  private func tick() {
    if mood == .listening { hear() } else { place(over: 1 / TimeInterval(Self.ticks)) }
  }

  /// Where a bar stands in the view: its height, and the height of the edge it is held by.
  private func standing(_ bar: LipsShape.Bar, isUpper: Bool) -> (height: CGFloat, y: CGFloat) {
    let unit = self.unit
    let top = (bounds.height - LipsShape.size.height * unit) / 2
    return (bar.height * unit, top + (bar.y + (isUpper ? bar.height : 0)) * unit)
  }

  /// One unit for both directions, so that no frame can stretch the lips.
  private var unit: CGFloat {
    min(bounds.width / LipsShape.size.width, bounds.height / LipsShape.size.height)
  }

  private func place(over duration: TimeInterval) {
    let unit = self.unit
    guard unit > 0 else { return }
    let left = (bounds.width - LipsShape.size.width * unit) / 2
    let width = LipsShape.barWidth * unit
    let time = CACurrentMediaTime() - began
    CATransaction.begin()
    CATransaction.setDisableActions(duration == 0)
    CATransaction.setAnimationDuration(duration)
    CATransaction.setAnimationTimingFunction(
      CAMediaTimingFunction(name: duration > 0.1 ? .easeInEaseOut : .linear))
    for (index, column) in LipsShape.columns.enumerated() {
      var pair = (upper: column.upper, lower: column.lower)
      if mood == .calm, !reducesMotion { pair = rolled(column, index, at: time) }
      // Shut, both lips are one flat line.
      if mood == .closed { pair = (LipsShape.line, LipsShape.line) }
      let light = light(of: index, at: time)
      for (layer, bar, isUpper) in [
        (bars[index].upper, pair.upper, true), (bars[index].lower, pair.lower, false),
      ] {
        let standing = standing(bar, isUpper: isUpper)
        layer.bounds = CGRect(x: 0, y: 0, width: width, height: standing.height)
        layer.position = CGPoint(x: left + column.x * unit + width / 2, y: standing.y)
        layer.cornerRadius = LipsShape.barRadius * unit
        layer.opacity = light
        // With Reduce Motion the voice lights each bar from behind instead of moving it.
        if mood == .listening, reducesMotion {
          layer.shadowColor = layer.backgroundColor
          layer.shadowOffset = .zero
          layer.shadowRadius = 2.5 * unit
          layer.shadowPath = CGPath(
            roundedRect: layer.bounds, cornerWidth: layer.cornerRadius,
            cornerHeight: layer.cornerRadius, transform: nil)
        }
      }
    }
    CATransaction.commit()
  }

  private func light(of index: Int, at time: TimeInterval) -> Float {
    guard mood == .writing else { return 1 }
    if reducesMotion { return 0.45 }
    // The shape stands still and only light passes over it.
    let light = (time * 1.1).truncatingRemainder(dividingBy: 1.4) / 1.4 * 14 - 2
    return 0.35 + 0.65 * Float(exp(-pow(light - Double(index), 2) / 5))
  }

  /// The calm roll of the Mac's first run: the voice's own wave on a timer, at half a full
  /// voice, every 1.4 s.
  private func rolled(
    _ column: LipsShape.Column, _ index: Int, at time: TimeInterval
  ) -> (upper: LipsShape.Bar, lower: LipsShape.Bar) {
    func gain(after delay: TimeInterval) -> CGFloat {
      0.5 * CGFloat(0.5 - 0.5 * cos((time - delay) * 2 * .pi / 1.4))
    }
    let delay = Double(8 - index) * 0.12
    return column.grown(upper: gain(after: delay), lower: gain(after: delay + 0.12))
  }

  // MARK: The voice, with the numbers of the Mac's recording pill

  /// One reading of the voice, sent to every bar.
  private func hear() {
    let now = CACurrentMediaTime()
    // Readings far apart are not one wave: an old loud one never plays again.
    if let last = heard.last, now - last.time >= 0.15 { heard = [] }
    heard.append((now, CGFloat(min(max(level(), 0), 1))))
    heard.removeAll { $0.time < now - 0.75 }
    if reducesMotion { glow() } else { roll() }
  }

  /// The level heard `ago` seconds before the newest reading.
  private func level(ago: TimeInterval) -> CGFloat {
    guard let newest = heard.last else { return 0 }
    let moment = newest.time - ago + 0.025
    return heard.last { $0.time <= moment }?.level ?? 0
  }

  /// Each bar shows the voice of a moment ago, the right end of the mouth the newest, and the
  /// lower lip what the upper one showed just before. The lips part a little with it.
  private func roll() {
    var pairs: [(upper: LipsShape.Bar, lower: LipsShape.Bar)] = []
    var loudest: CGFloat = 0
    let apart = LipsShape.apartAtFullVoice * level(ago: 0)
    for (index, column) in LipsShape.columns.enumerated() {
      let ago = Double(8 - index) * 0.06
      let (upper, lower) = (level(ago: ago), level(ago: ago + 0.12))
      loudest = max(loudest, upper, lower, level(ago: 0))
      var pair = column.grown(upper: upper, lower: lower)
      pair.upper.y -= apart
      pair.lower.y += apart
      pairs.append(pair)
    }
    let moves = loudest > 0.01
    guard moves || !isResting else { return }
    isResting = !moves
    guard unit > 0 else { return }
    for (bar, pair) in zip(bars, pairs) {
      for (layer, grown, isUpper) in [
        (bar.upper, pair.upper, true), (bar.lower, pair.lower, false),
      ] {
        let target = standing(grown, isUpper: isUpper)
        let shown = layer.presentation() ?? layer
        play(
          "bounds.size.height", on: layer, from: shown.bounds.height, to: target.height,
          rest: layer.bounds.height)
        play("position.y", on: layer, from: shown.position.y, to: target.y, rest: layer.position.y)
      }
    }
  }

  private func glow() {
    let recent = heard.suffix(3)
    let target = 0.85 * recent.reduce(0) { $0 + $1.level } / CGFloat(max(recent.count, 1))
    let shines = target > 0.01
    guard shines || !isResting else { return }
    isResting = !shines
    for layer in bars.flatMap({ [$0.upper, $0.lower] }) {
      let shown = CGFloat((layer.presentation() ?? layer).shadowOpacity)
      play("shadowOpacity", on: layer, from: shown, to: target, rest: 0)
    }
  }

  /// One reading: up from where the layer is in 60 ms, held until 150 ms, and back at rest by
  /// 500 ms unless a newer one takes its place. Left alone it always ends as the logo.
  private func play(
    _ key: String, on layer: CALayer, from current: CGFloat, to target: CGFloat, rest: CGFloat
  ) {
    let animation = CAKeyframeAnimation(keyPath: key)
    animation.values = [current, target, target, rest]
    animation.keyTimes = [0, 0.12, 0.3, 1]
    animation.duration = 0.5
    animation.timingFunctions = [.easeOut, .linear, .easeInEaseOut].map {
      CAMediaTimingFunction(name: $0)
    }
    layer.add(animation, forKey: key)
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
