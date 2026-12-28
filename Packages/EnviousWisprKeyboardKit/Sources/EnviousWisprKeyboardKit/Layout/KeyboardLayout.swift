import CoreGraphics

/// Pure geometry of the keyboard: every key's frame and touch target for one width, layer and
/// field kind. Coordinates are in the keyboard view, strip included.
struct KeyboardLayout: Equatable, Sendable {
  let width: CGFloat
  let orientation: KeyboardOrientation
  let layer: KeyboardLayer
  let field: KeyboardFieldKind
  let showsGlobe: Bool
  let showsEmoji: Bool
  let horizontalInset: CGFloat
  let posture: KeyboardPosture
  let metrics: KeyboardMetrics
  let keys: [KeyboardKey]
  /// The two halves' inner edges while the keyboard is split; nil otherwise.
  let split: SplitGeometry?

  init(
    width: CGFloat,
    orientation: KeyboardOrientation = .portrait,
    layer: KeyboardLayer = .letters,
    field: KeyboardFieldKind = .text,
    showsGlobe: Bool = false,
    showsEmoji: Bool = false,
    horizontalInset: CGFloat = 0,
    posture: KeyboardPosture = .phone,
    windowInset: CGFloat = 0,
    phoneSize: KeyboardPhoneSize = .regular,
    availableHeight: CGFloat? = nil
  ) {
    self.width = width
    self.orientation = orientation
    self.layer = layer
    self.field = field
    self.showsGlobe = showsGlobe
    self.showsEmoji = showsEmoji
    self.horizontalInset = max(0, horizontalInset)
    self.posture = posture
    var metrics = KeyboardMetrics.for(
      orientation, innerWidth: width - 2 * self.horizontalInset, posture: posture,
      windowInset: windowInset, phoneSize: phoneSize)
    if let availableHeight { metrics = metrics.fitted(toHeight: availableHeight) }
    self.metrics = metrics

    let page = Page(
      width: width, metrics: metrics, layer: layer, field: field, showsGlobe: showsGlobe,
      showsEmoji: showsEmoji, inset: self.horizontalInset, orientation: orientation,
      posture: posture, phoneSize: phoneSize)
    let isSplit = posture.splitsKeyboard && orientation == .portrait
    var keys: [KeyboardKey]
    if field.isNumberPad {
      split = nil
      keys = Self.numberPadKeys(page, isSplit: isSplit)
    } else if isSplit {
      let halves = Self.splitKeys(page)
      split = halves.split
      keys = halves.keys
    } else {
      split = nil
      keys = Self.rowKeys(page)
    }
    keys.append(Self.microphoneKey(page))
    self.keys = keys
  }

  /// What a page of keys is built from.
  struct Page {
    let width: CGFloat
    let metrics: KeyboardMetrics
    let layer: KeyboardLayer
    let field: KeyboardFieldKind
    let showsGlobe: Bool
    let showsEmoji: Bool
    let inset: CGFloat
    let orientation: KeyboardOrientation
    let posture: KeyboardPosture
    let phoneSize: KeyboardPhoneSize

    var left: CGFloat { inset + metrics.side }
    var right: CGFloat { width - inset - metrics.side }
    var innerWidth: CGFloat { width - 2 * inset }

    func rowY(_ row: Int) -> CGFloat {
      metrics.stripArea + CGFloat(row) * (metrics.keyHeight + metrics.rowGap)
    }

    /// The top and bottom of a row's touch targets: gaps split down the middle, row 1 takes
    /// the gap under the strip and row 4 reaches the keyboard's bottom.
    func hitRows(_ row: Int) -> (top: CGFloat, bottom: CGFloat) {
      (
        row == 0 ? metrics.stripArea - metrics.rowOneReach : rowY(row) - metrics.rowGap / 2,
        row == 3 ? metrics.totalHeight : rowY(row + 1) - metrics.rowGap / 2
      )
    }
  }

  static func height(
    for orientation: KeyboardOrientation,
    posture: KeyboardPosture = .phone,
    phoneSize: KeyboardPhoneSize = .regular
  ) -> CGFloat {
    KeyboardMetrics.for(orientation, posture: posture, phoneSize: phoneSize).totalHeight
  }

  var totalHeight: CGFloat { metrics.totalHeight }
  var isSplit: Bool { split != nil }
  var isNumberPad: Bool { field.isNumberPad }

  /// The Duo folded draws Apple's key labels smaller: 0.875 of an upright iPhone's (iOS 27.2),
  /// the same share Apple's turned keyboard uses.
  static let coverLabelScale: CGFloat = 0.875
  var keyLabelScale: CGFloat {
    posture == .cover && orientation == .portrait ? Self.coverLabelScale : 1
  }

  // MARK: - Strip

  /// The whole bar, microphone key included. On a split keyboard it sits over the right half,
  /// where Apple's puts its predictions.
  var stripBarFrame: CGRect {
    let minX = split.map { $0.rightEdge - SplitGeometry.stripLead } ?? horizontalInset
    return CGRect(
      x: minX, y: 0, width: width - horizontalInset - minX, height: metrics.stripHeight)
  }

  /// Where the suggestions sit: the bar without the microphone key's room.
  var stripFrame: CGRect {
    var frame = stripBarFrame
    frame.size.width -=
      metrics.appleBar
      ? KeyboardMetrics.microphoneCellWidth
      : KeyboardMetrics.duoMicrophoneCellWidth + metrics.side + metrics.gap
    return frame
  }

  /// The three suggestion slots. In Apple's bar they are thirds of what the microphone's cell
  /// leaves; on the Duo, thirds of the whole bar with the key's room taken from the last one.
  var stripSlotFrames: [CGRect] {
    let strip = stripFrame
    let bar = metrics.appleBar ? strip : stripBarFrame
    let third = bar.width / 3
    return (0..<3).map { index in
      let minX = bar.minX + CGFloat(index) * third
      let maxX = min(strip.maxX, minX + third)
      return CGRect(x: minX, y: strip.minY, width: max(0, maxX - minX), height: strip.height)
    }
  }

  // MARK: - Touches

  var keysAreaFrame: CGRect {
    CGRect(x: 0, y: metrics.stripArea, width: width, height: metrics.keysArea)
  }

  /// How far above its keycaps row 1 takes touches.
  var rowOneReach: CGFloat { metrics.rowOneReach }

  /// Where touches go to the keys: the key area plus `rowOneReach`. Hit frames tile it.
  var touchAreaFrame: CGRect {
    CGRect(
      x: 0, y: metrics.stripArea - rowOneReach, width: width,
      height: metrics.keysArea + rowOneReach)
  }

  func key(_ kind: KeyKind) -> KeyboardKey? {
    keys.first { $0.kind == kind }
  }

  func hitTest(_ point: CGPoint) -> KeyboardKey? {
    keys.first { $0.takes(point) }
  }

  /// `x` as it would be with the halves pushed together, so a tap on the right half's G and
  /// one on the left half's land on the same key for autocorrect.
  func unsplitX(_ x: CGFloat) -> CGFloat {
    guard let split, x >= split.middle else { return x }
    return x - split.shift
  }

  // MARK: - Sizes

  /// A letter key's width on a 10-key row. Shift, delete and the bottom row are sized from it.
  var letterWidth: CGFloat {
    isSplit
      ? SplitGeometry.keyWidth
      : Self.letterWidth(innerWidth: width - 2 * horizontalInset, metrics: metrics)
  }

  /// Row 3's shift and delete in this layout.
  var modifierWidth: CGFloat { Self.modifierWidth(letterWidth: letterWidth, metrics: metrics) }

  static func letterWidth(innerWidth: CGFloat, metrics: KeyboardMetrics) -> CGFloat {
    (innerWidth - 2 * metrics.side - 9 * metrics.gap) / 10
  }

  /// Shift, delete, #+= and 123 on row 3: Apple's are 1.227 letter pitches less 3 pt on every
  /// iPhone (45.5 pt on the 17 Pro's 39.5 pt pitch, 50.2 on the Pro Max's 43.3, 42 on the SE's
  /// 36.8; iOS 27.2).
  static func modifierWidth(letterWidth: CGFloat, metrics: KeyboardMetrics) -> CGFloat {
    if let ratio = metrics.modifierLetterRatio { return ratio * letterWidth }
    return 1.227 * (letterWidth + metrics.gap) - 3
  }

  // MARK: - Pop-ups

  /// Turned, there is no room above row 1.
  var showsBalloons: Bool { orientation == .portrait }

  /// The pop-up for a character key, kept inside the keyboard's bounds; nil for the others.
  func balloon(for key: KeyboardKey) -> KeyBalloon? {
    guard showsBalloons, key.character != nil else { return nil }
    let bubbleWidth = key.frame.width + KeyBalloon.extraWidth
    let room = key.frame.minY - KeyBalloon.neck
    let bubbleHeight = min(KeyBalloon.bubbleHeight, max(KeyBalloon.minimumBubbleHeight, room))
    // An edge key's bubble is pushed in just far enough to stay on screen, as Apple's is.
    let minX = horizontalInset
    let maxX = max(minX, width - horizontalInset - bubbleWidth)
    let bubble = CGRect(
      x: max(minX, min(maxX, key.frame.midX - bubbleWidth / 2)),
      y: max(0, room - bubbleHeight),
      width: bubbleWidth, height: bubbleHeight)
    return KeyBalloon(keyFrame: key.frame, bubble: bubble)
  }
}

extension KeyboardMetrics {
  /// Row 1 takes touches in the gap under the strip, as Apple's keys reach about 8 pt above
  /// their keycaps. Where the strip sits right on the keys (the Duo), its bottom 4 pt belong to
  /// row 1: a tap just above a keycap types it rather than picking a suggestion.
  var rowOneReach: CGFloat { max(stripBottom, 4) }
}
