import CoreGraphics

enum KeyboardLayer: Hashable, Sendable {
  case letters
  case numbers
  case symbols
}

enum KeyboardOrientation: Sendable {
  case portrait
  case landscape
}

enum KeyKind: Hashable, Sendable {
  /// Inserts its text. Letters are stored lowercase; shift decides the case.
  case character(String)
  case shift
  case layerSwitch(KeyboardLayer)
  case delete
  case space
  case returnKey
  case microphone
  case globe
  /// Opens the emoji panel.
  case emoji
}

struct KeyboardKey: Equatable, Sendable {
  let kind: KeyKind
  /// 0 to 3 from the top; the strip's microphone key is on row -1.
  let row: Int
  /// The drawn keycap.
  let frame: CGRect
  /// The touch target. Hit frames (with `gapHitFrame`) tile the whole key area with no gaps.
  var hitFrame: CGRect
  /// The space bar's band of the gap above it, under row 3's keys over it.
  var gapHitFrame: CGRect?
  let label: String

  var character: String? {
    if case .character(let text) = kind { return text }
    return nil
  }

  /// Whether a touch at `point` is this key's.
  func takes(_ point: CGPoint) -> Bool {
    hitFrame.contains(point) || gapHitFrame?.contains(point) == true
  }
}

/// The pop-up over a pressed key: a wider bubble floating just above it.
struct KeyBalloon: Equatable, Sendable {
  /// iOS 27's pop-up is 23.3 pt wider than its key, 65 pt tall, and its bottom sits 3.5 pt
  /// above the key's top (iPhone 17e and 17 Pro simulators).
  static let bubbleHeight: CGFloat = 65
  static let neck: CGFloat = 3.5
  static let extraWidth: CGFloat = 23.33
  /// Apple's bubble over row 1 rises above the keyboard. A keyboard extension can't draw
  /// outside its view, so there ours shrinks to the room it has, down to this, and overlaps
  /// the key below that.
  static let minimumBubbleHeight: CGFloat = 50

  let keyFrame: CGRect
  let bubble: CGRect

  /// Bubble centre minus key centre; nonzero when an edge key's bubble is pushed inward.
  var offsetX: CGFloat { bubble.midX - keyFrame.midX }
  /// The whole outline, bubble through key.
  var bounds: CGRect { bubble.union(keyFrame) }
}
