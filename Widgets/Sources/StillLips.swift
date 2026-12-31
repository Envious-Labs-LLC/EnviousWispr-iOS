import SwiftUI

/// The EnviousWispr lips as a still mark, for the widgets, the Lock Screen and the Dynamic Island,
/// where iOS allows no movement that follows the voice.
struct StillLips: View {
  enum Pose {
    case atRest
    /// Shut and grey, when nothing came out.
    case shut
    /// The grin the Mac shows for "It worked", at its widest.
    case grin
  }

  var pose = Pose.atRest
  let height: CGFloat

  /// The corners of a grin reach over the edge of the mark.
  private static let margin: CGFloat = 3

  var body: some View {
    let unit = height / LipsShape.size.height
    Canvas { context, _ in
      let place = CGAffineTransform(scaleX: unit, y: unit)
        .translatedBy(x: Self.margin, y: Self.margin)
      for index in LipsShape.columns.indices {
        for (frame, colour) in bars(of: index) {
          context.fill(
            Path(
              roundedRect: frame.applying(place), cornerRadius: LipsShape.barRadius * unit,
              style: .continuous),
            with: .color(Color(colour)))
        }
      }
    }
    .padding(-Self.margin * unit)
    .frame(width: height * LipsShape.size.width / LipsShape.size.height, height: height)
  }

  private func bars(of index: Int) -> [(CGRect, UIColor)] {
    let column = LipsShape.columns[index]
    func frame(_ bar: LipsShape.Bar, movedBy x: CGFloat = 0) -> CGRect {
      CGRect(x: column.x + x, y: bar.y, width: LipsShape.barWidth, height: bar.height)
    }
    switch pose {
    case .atRest:
      return [column.upper, column.lower].map { (frame($0), Palette.colour($0.colour)) }
    case .shut:
      // Both lips are one flat line.
      return [(frame(LipsShape.line), Palette.quiet)]
    case .grin:
      let fromMiddle = CGFloat(index - 4)
      let lips = column.grinning(fromMiddle: fromMiddle / 4)
      return [lips.upper, lips.lower].map {
        (frame($0, movedBy: 0.64 * fromMiddle), Palette.colour($0.colour))
      }
    }
  }
}

extension LipsShape.Column {
  /// The numbers of the Mac's own move. `fromMiddle` goes from -1 at the left corner to 1 at the
  /// right one.
  fileprivate func grinning(fromMiddle: CGFloat) -> (upper: LipsShape.Bar, lower: LipsShape.Bar) {
    var (up, low) = (upper, lower)
    // The corners go up, and the middle a little down.
    let drop = 1.2 - 4 * fromMiddle * fromMiddle
    let meeting = up.y + up.height + drop
    up.height = (up.height + 0.9 * reach) * 0.8
    up.y = meeting - 0.6 - up.height
    low.height = (low.height + 1.2 * reach) * 0.8 + 2 * (1 - abs(fromMiddle))
    low.y += drop + 0.6
    return (up, low)
  }
}
