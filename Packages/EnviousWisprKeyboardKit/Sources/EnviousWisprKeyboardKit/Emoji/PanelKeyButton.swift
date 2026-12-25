import UIKit

/// The emoji panel's ABC and delete: only the title or symbol, drawn as the keys' own, with a
/// keycap only while pressed, as the system emoji keyboard draws them.
@MainActor
final class PanelKeyButton: UIControl {
  var palette = KeyboardPalette(isDark: false) { didSet { setNeedsDisplay() } }
  var title: String? { didSet { setNeedsDisplay() } }
  var symbol: String? { didSet { setNeedsDisplay() } }
  var cornerRadius = KeyboardPalette.cornerRadius { didSet { setNeedsDisplay() } }
  /// How far past its edges a touch still counts as on the key.
  var hitOutsets: UIEdgeInsets = .zero

  override init(frame: CGRect) {
    super.init(frame: frame)
    isOpaque = false
    backgroundColor = .clear
    contentMode = .redraw
    isAccessibilityElement = true
    accessibilityTraits = .button
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override var isHighlighted: Bool {
    didSet { if isHighlighted != oldValue { setNeedsDisplay() } }
  }

  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    bounds.inset(
      by: UIEdgeInsets(
        top: -hitOutsets.top, left: -hitOutsets.left, bottom: -hitOutsets.bottom,
        right: -hitOutsets.right)
    ).contains(point)
  }

  override func draw(_ rect: CGRect) {
    if isHighlighted, let context = UIGraphicsGetCurrentContext() {
      context.fillKeycap(bounds, fill: palette.pressedFill, radius: cornerRadius)
    }
    let isCompact = bounds.height < 34
    if let symbol {
      let size = UIImage.SymbolConfiguration(pointSize: isCompact ? 16 : 18, weight: .regular)
      guard
        let image = UIImage(systemName: symbol, withConfiguration: size)?
          .withTintColor(palette.textBase, renderingMode: .alwaysOriginal)
      else { return }
      image.draw(
        at: CGPoint(x: bounds.midX - image.size.width / 2, y: bounds.midY - image.size.height / 2))
    } else if let title {
      let attributes: [NSAttributedString.Key: Any] = [
        .font: UIFont.systemFont(ofSize: isCompact ? 14.5 : 15.5),
        .foregroundColor: palette.textBase,
      ]
      let size = (title as NSString).size(withAttributes: attributes)
      (title as NSString).draw(
        at: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
        withAttributes: attributes)
    }
  }
}
