import SwiftUI

/// The EnviousWispr lips as a still mark, for the Lock Screen and the Dynamic Island, where iOS
/// allows no movement that follows the voice. Closed and grey when nothing came out.
struct StillLips: View {
  var isClosed = false
  let height: CGFloat

  var body: some View {
    Canvas { context, size in
      let unit = size.height / LipsShape.size.height
      for column in LipsShape.columns {
        // Shut, both lips are one flat line.
        for bar in isClosed ? [LipsShape.line] : [column.upper, column.lower] {
          let frame = CGRect(
            x: column.x, y: bar.y, width: LipsShape.barWidth, height: bar.height
          ).applying(CGAffineTransform(scaleX: unit, y: unit))
          let colour = isClosed ? Palette.quiet : Palette.colour(bar.colour)
          context.fill(
            Path(roundedRect: frame, cornerRadius: LipsShape.barRadius * unit, style: .continuous),
            with: .color(Color(colour)))
        }
      }
    }
    .frame(width: height * LipsShape.size.width / LipsShape.size.height, height: height)
  }
}
