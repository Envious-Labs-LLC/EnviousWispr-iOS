import SwiftUI

/// The lips with the ripple they have at the top of the website: each bar grows and shrinks by a
/// quarter, a little later than the one to its right.
///
/// iOS moves a widget only from one entry of its timeline to the next, and for two seconds at most.
/// So the ripple comes in steps, each from where the last one ended.
struct WavingLips: View {
  /// When each step begins, in seconds. The first one leads from the lips at rest into the ripple,
  /// and the last one back.
  static let steps: [TimeInterval] = [1, 2, 4, 6]

  let height: CGFloat
  /// How long they have been there.
  let time: TimeInterval

  @Environment(\.accessibilityReduceMotion) private var reducesMotion
  @Environment(\.isLuminanceReduced) private var isDimmed

  var body: some View {
    let unit = height / LipsShape.size.height
    ZStack(alignment: .topLeading) {
      ForEach(LipsShape.columns.indices, id: \.self) { index in
        let column = LipsShape.columns[index]
        let behind = 0.7 * Double(LipsShape.columns.count - 1 - index) / (2 * .pi)
        // Both lips grow away from where they meet.
        bar(column.upper, unit: unit)
          .modifier(Ripple(step: step, behind: behind, anchor: .bottom))
          .offset(x: column.x * unit, y: column.upper.y * unit)
        bar(column.lower, unit: unit)
          .modifier(Ripple(step: step, behind: behind, anchor: .top))
          .offset(x: column.x * unit, y: column.lower.y * unit)
      }
    }
    .frame(
      width: height * LipsShape.size.width / LipsShape.size.height, height: height,
      alignment: .topLeading)
  }

  private func bar(_ bar: LipsShape.Bar, unit: CGFloat) -> some View {
    RoundedRectangle(cornerRadius: LipsShape.barRadius * unit, style: .continuous)
      .fill(Color(Palette.colour(bar.colour)))
      .frame(width: LipsShape.barWidth * unit, height: bar.height * unit)
  }

  /// How many steps have begun. None, or all of them, are the lips at rest.
  private var step: Int {
    reducesMotion || isDimmed ? 0 : Self.steps.count { $0 <= time }
  }
}

/// One bar's part in it.
private struct Ripple: ViewModifier {
  let step: Int
  /// How much later than the first bar it moves, in periods.
  let behind: Double
  let anchor: UnitPoint

  /// The website takes 1.2 seconds. Here the three halves of a step and the longest wait before
  /// them, 1.95 periods, have to fit into the two seconds.
  private static let period = 1.02

  func body(content: Content) -> some View {
    let isAtRest = step == 0 || step == WavingLips.steps.count
    // Half a period later is the same as the other way round, without the wait.
    let isOpposite = behind >= 0.5
    let wait = isOpposite ? behind - 0.5 : behind
    let swing: Double = isAtRest ? 0 : step.isMultiple(of: 2) == isOpposite ? 1 : -1
    // There, back and there again in one curve. In a widget iOS does not end a movement that repeats
    // after so many times: all bars go on until the last one is through, and are then cut off.
    let ripple = Animation.timingCurve(0.63, 3, 0.37, -2, duration: Self.period * 1.5)
    let isRipple = !isAtRest && step > 1
    content
      .scaleEffect(y: 1 + 0.24 * swing, anchor: anchor)
      .animation(
        (isRipple ? ripple : .easeInOut(duration: Self.period / 2)).delay(wait * Self.period),
        value: swing)
  }
}
