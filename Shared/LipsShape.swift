import CoreGraphics

/// Where the eighteen bars of the EnviousWispr lips stand, in a space 52.5 wide and 36 high.
enum LipsShape {
  static let size = CGSize(width: 52.5, height: 36)
  static let barWidth: CGFloat = 4.5
  static let barRadius: CGFloat = 1.5

  /// One upright pair: a piece of the upper lip over a piece of the lower one.
  struct Column {
    let x: CGFloat
    let upper: Bar, lower: Bar
    /// How much of a movement reaches it: the corners of a mouth move least.
    let reach: CGFloat
  }

  struct Bar {
    var y: CGFloat, height: CGFloat
    let colour: UInt32
  }

  static let columns: [Column] = [
    column(0, (10.45, 5, 0xFF2A40), (18.45, 5, 0x4169E1), reach: 0.62),
    column(1, (5.84, 8, 0xFF8C00), (16.84, 9, 0x1E90FF), reach: 0.72),
    column(2, (0.24, 12, 0xFFD700), (15.24, 12, 0x00FFFF), reach: 0.84),
    column(3, (5.16, 9, 0xADFF2F), (17.16, 15, 0x00FA9A), reach: 0.94),
    column(4, (9.76, 6, 0x00FA9A), (18.76, 17, 0xADFF2F), reach: 1),
    column(5, (5.16, 9, 0x00FFFF), (17.16, 15, 0xFFD700), reach: 0.94),
    column(6, (0.24, 12, 0x1E90FF), (15.24, 12, 0xFF8C00), reach: 0.84),
    column(7, (5.84, 8, 0x4169E1), (16.84, 9, 0xFF2A40), reach: 0.72),
    column(8, (10.45, 5, 0x8A2BE2), (18.45, 5, 0x8A2BE2), reach: 0.62),
  ]

  /// Every bar of a mouth that has nothing to say.
  static let line = Bar(y: 12.7, height: 4.5, colour: 0)

  private static func column(
    _ index: Int, _ upper: (CGFloat, CGFloat, UInt32), _ lower: (CGFloat, CGFloat, UInt32),
    reach: CGFloat
  ) -> Column {
    Column(
      x: CGFloat(index) * 6, upper: Bar(y: upper.0, height: upper.1, colour: upper.2),
      lower: Bar(y: lower.0, height: lower.1, colour: lower.2), reach: reach)
  }
}

extension LipsShape.Column {
  /// The same pair grown by the voice, each lip from 0 to 1 of a full voice. The lips stay where
  /// they meet and grow away from it, the middle of the mouth most.
  func grown(upper: CGFloat, lower: CGFloat) -> (upper: LipsShape.Bar, lower: LipsShape.Bar) {
    var (up, low) = (self.upper, self.lower)
    let rise = 10 * reach * upper
    up.y -= rise
    up.height += rise
    low.height += 9 * reach * lower
    return (up, low)
  }
}

extension LipsShape {
  /// How far each lip moves away from the other at a full voice.
  static let apartAtFullVoice: CGFloat = 1.6

  /// The height, about the middle of `size`, that the lips take up with a full voice.
  static let heightWithFullVoice: CGFloat = {
    let middle = size.height / 2
    let reaches = columns.map { column in
      let pair = column.grown(upper: 1, lower: 1)
      return max(middle - pair.upper.y, pair.lower.y + pair.lower.height - middle)
    }
    return 2 * ((reaches.max() ?? middle) + apartAtFullVoice)
  }()
}
