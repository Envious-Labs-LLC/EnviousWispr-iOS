import CoreGraphics

/// Every size the keyboard is built from. The numbers are Apple's, measured from its keyboard
/// beside a third-party one in the same field.
struct KeyboardMetrics: Equatable, Sendable {
  var side: CGFloat
  var gap: CGFloat = 6
  var rowGap: CGFloat
  var keyHeight: CGFloat
  /// The suggestion strip, at the keyboard's top edge, and the gap under it.
  var stripHeight: CGFloat
  var stripBottom: CGFloat
  var keysBottom: CGFloat
  var cornerRadius: CGFloat = keyCornerRadius
  /// Row 4 on the letter columns, as Apple's is turned and on the Duo folded: the page key,
  /// the globe and emoji on row 1's columns from q (`bottomRowLeadColumn`), space after them,
  /// and return from this many letter pitches in. nil: the iPhone's portrait row.
  var bottomRowReturnColumn: CGFloat?
  /// How many of row 1's columns row 4's first key takes from its edge, where
  /// `bottomRowReturnColumn` places that row: 1.5 on the Duo folded, where Apple's 123 runs
  /// from the edge to a gap before z's column; nil, one letter wide, turned.
  var bottomRowLeadColumn: CGFloat?
  /// Shift and delete as a share of a letter's width, where it isn't the portrait rule
  /// (`KeyboardLayout.modifierWidth`): 1.33 turned, as Apple's on every iPhone.
  var modifierLetterRatio: CGFloat?
  /// The strip is Apple's prediction bar, as on every iPhone: a pending word gets a bubble as
  /// wide as its cell. False on the Duo.
  var appleBar = true

  /// Apple's keycap corners (iOS 27.2: the same on every iPhone).
  static let keyCornerRadius: CGFloat = 7.9

  var stripArea: CGFloat { stripHeight + stripBottom }
  var keysArea: CGFloat { 4 * keyHeight + 3 * rowGap + keysBottom }
  var totalHeight: CGFloat { stripArea + keysArea }

  /// iPhone portrait, 844 to 874 pt tall (iOS 27.2): Apple has 43 pt keycaps on a 54 pt row
  /// pitch, but its row 4 ends 4 pt below where a third-party keyboard's view ends. Those 4 pt
  /// come out of all four rows alike, so the space bar isn't short: 42 pt keycaps with Apple's
  /// 11 pt gaps, row 1's top on Apple's.
  static let portrait = KeyboardMetrics(
    side: 6.5, rowGap: 11, keyHeight: 42,
    stripHeight: appleBarHeight, stripBottom: stripGap, keysBottom: 0)

  /// Upright on iOS 26 (iPhone 12, 16 and 17 Pro, iOS 26.5): the same keycaps, pitch and
  /// prediction bar, but Apple's panel is 7 pt taller under the keys, so row 4 is whole and
  /// ends 3 pt above where a third-party keyboard's view ends.
  static let portraitIOS26 = KeyboardMetrics(
    side: 6.5, rowGap: 11, keyHeight: 43,
    stripHeight: appleBarHeight, stripBottom: stripGap, keysBottom: 3)

  /// Turned, Apple's keys are the same on every iPhone (iOS 27.2): 32 pt keycaps on a 40 pt
  /// pitch, row 4 ending 2 pt above the view's bottom and standing on the letter columns.
  static let landscape = KeyboardMetrics(
    side: 4, rowGap: 8, keyHeight: 32,
    stripHeight: appleBarHeight, stripBottom: turnedStripGap, keysBottom: 2,
    bottomRowReturnColumn: 8, modifierLetterRatio: 1.33)

  /// Turned on iOS 26 (iOS 26.5): 27.33 pt keycaps on a 35.33 pt pitch, row 4 ending 4 pt
  /// above the view's bottom, in iOS 27's columns.
  static let landscapeIOS26 = KeyboardMetrics(
    side: 4, rowGap: 8, keyHeight: 82.0 / 3,
    stripHeight: appleBarHeight, stripBottom: turnedStripGap, keysBottom: 4,
    bottomRowReturnColumn: 8, modifierLetterRatio: 1.33)

  /// Whether Apple's keyboard draws iOS 26's rows: on iOS 26 (26.2 to 26.5) its panel is 7 pt
  /// taller under the keys on an 844 to 874 pt iPhone and 2 pt shorter on a taller one, and
  /// turned its keys are smaller. The SE and the Duo have one set of metrics.
  static var appleRowsAreIOS26: Bool { SystemVersion.major == 26 }

  /// The other iPhones' key planes, measured the same way.
  static func phonePortrait(_ size: KeyboardPhoneSize) -> KeyboardMetrics {
    var metrics = portrait
    switch size {
    case .regular:
      return appleRowsAreIOS26 ? portraitIOS26 : portrait
    case .homeButton:
      (metrics.rowGap, metrics.keyHeight, metrics.keysBottom) = (12, 42, 4)
    case .large:
      (metrics.keyHeight, metrics.keysBottom) = (45, appleRowsAreIOS26 ? 5 : 7)
    }
    return metrics
  }

  private static func phone(
    _ orientation: KeyboardOrientation, innerWidth: CGFloat?, size: KeyboardPhoneSize
  ) -> KeyboardMetrics {
    guard orientation == .landscape else {
      var metrics = phonePortrait(size)
      // Apple's keys start 6.5 pt in on every iPhone from the SE's 375 pt up.
      if (innerWidth ?? 402) < 370 { metrics.side = 3 }
      return metrics
    }
    guard size == .homeButton else { return appleRowsAreIOS26 ? landscapeIOS26 : landscape }
    // Turned, the SE's keys sit 72 pt in from each side with 4 pt under row 4.
    var metrics = landscape
    (metrics.side, metrics.keysBottom) = (72, 4)
    return metrics
  }

  /// The Duo: Apple's row pitch for each screen (56 pt folded, 55.1 pt unfolded upright,
  /// 63.7 pt unfolded and turned), with keycaps starting where Apple's do. `windowInset` is how
  /// far iOS set the keyboard in from each side of the screen.
  private static func duo(
    _ orientation: KeyboardOrientation, posture: KeyboardPosture, windowInset: CGFloat
  ) -> KeyboardMetrics {
    var metrics = orientation == .landscape ? landscape : portrait
    metrics.appleBar = false
    metrics.stripHeight = duoStripHeight
    metrics.stripBottom = 0
    guard orientation == .portrait else { return metrics }
    metrics.side = max(0, (posture.appleKeyInset ?? metrics.side) - windowInset)
    switch posture {
    case .unfoldedTall:
      (metrics.keyHeight, metrics.rowGap, metrics.gap) = (49.6, 14.1, 9)
      metrics.keysBottom = 3.3
    case .unfoldedWide:
      (metrics.keyHeight, metrics.rowGap) = (41.7, 13.4)
      metrics.keysBottom = 4
    case .cover:
      (metrics.keyHeight, metrics.rowGap) = (45, 11)
      metrics.keysBottom = 7
      metrics.stripHeight = coverStripHeight
      metrics.stripBottom = stripGap
      metrics.cornerRadius = 9.8
      metrics.bottomRowReturnColumn = 8.5
      metrics.bottomRowLeadColumn = 1.5
    case .phone:
      break
    }
    return metrics
  }

  static func `for`(
    _ orientation: KeyboardOrientation,
    innerWidth: CGFloat? = nil,
    posture: KeyboardPosture = .phone,
    windowInset: CGFloat = 0,
    phoneSize: KeyboardPhoneSize = .regular
  ) -> KeyboardMetrics {
    posture == .phone
      ? phone(orientation, innerWidth: innerWidth, size: phoneSize)
      : duo(orientation, posture: posture, windowInset: windowInset)
  }

  /// These metrics with the keys fitted into a view `height` tall, where iOS gives the
  /// keyboard less than it asked for (Spotlight on an iPhone 17 Pro Max, iOS 27.3, ended the
  /// view about 20 pt short). The strip gives up to 6 pt first, so the keys stay whole; then
  /// the keycaps and row gaps shrink alike. Unchanged at full height, and while the room for
  /// the keys is under half theirs (no height yet, or a passing one).
  func fitted(toHeight height: CGFloat) -> KeyboardMetrics {
    guard height < totalHeight - 0.5 else { return self }
    var fitted = self
    if appleBar, stripHeight > Self.shortestBarHeight,
      height - stripBottom - Self.shortestBarHeight >= keysArea / 2
    {
      fitted.stripHeight -= min(stripHeight - Self.shortestBarHeight, totalHeight - height)
      return fitted.fitted(toHeight: height)
    }
    let keys = height - stripArea
    guard keys >= keysArea / 2 else { return self }
    let scale = (keys - keysBottom) / (keysArea - keysBottom)
    fitted.keyHeight *= scale
    fitted.rowGap *= scale
    return fitted
  }
}

/// The strip's own geometry. Apple's prediction bar was measured on iOS 26.5 and 27.2 (iPhone
/// 17 Pro, Air, 17 Pro Max and SE, upright and turned): 44 pt from the keyboard's top edge, row
/// 1's keycaps 8 pt under it upright and 6 pt turned. Its words, its dividers and the bubble
/// behind a pending correction all centre 19 pt above the bar's bottom.
extension KeyboardMetrics {
  static let appleBarHeight: CGFloat = 44
  static let shortestBarHeight: CGFloat = 38
  static let stripGap: CGFloat = 8
  static let turnedStripGap: CGFloat = 6
  static let barTextAboveBottom: CGFloat = 19
  /// The bubble fills its cell from 6 pt down to the bar's bottom, a 38 pt capsule.
  static let barBubbleHeight: CGFloat = 38
  /// On the Duo iOS sets the keyboard in a platter with its own band above, and the strip is
  /// Apple's whole 44 pt bar, right on the keys.
  static let duoStripHeight: CGFloat = 44
  /// The Duo folded and upright: iOS's band there is 8.7 pt and Apple's keycaps start 48.7 pt
  /// below the panel's edge (iOS 27.2), so the strip is 32 pt with the iPhone's 8 pt gap.
  static let coverStripHeight: CGFloat = 32

  /// Apple's bar leads with a 59 pt cell for its writing tools icon (iPhone 17 Pro Max,
  /// iOS 27.2.1). Our microphone key takes a cell that size at the bar's trailing end: a
  /// 48 × 34 pt capsule, with a 4 pt buffer beside the words so a tap meant for the last word
  /// never starts a dictation.
  static let microphoneCellWidth: CGFloat = 59
  static let microphoneKeyWidth: CGFloat = 48
  static let duoMicrophoneKeyWidth: CGFloat = 44
  static let microphoneKeyHeight: CGFloat = 34
  static let microphoneDeadBuffer: CGFloat = 4

  /// Where the strip's words, dividers, bubbles and microphone centre, from its top.
  var stripTextCenter: CGFloat {
    appleBar ? stripHeight - Self.barTextAboveBottom : stripHeight / 2
  }

  /// The bubbles' and dividers' height.
  var stripPillHeight: CGFloat {
    appleBar
      ? min(Self.barBubbleHeight, 2 * min(stripTextCenter, stripHeight - stripTextCenter))
      : min(stripHeight - 1, 36)
  }

  /// The tallest band of the strip that is even above and below the words' line, from the
  /// strip's top: what fills the strip (the emoji panel's top row, the emoji search field)
  /// centres in it, so it sits on the line too.
  var stripLineBand: (top: CGFloat, height: CGFloat) {
    let half = min(stripTextCenter, stripHeight - stripTextCenter)
    return (stripTextCenter - half, 2 * half)
  }
}
