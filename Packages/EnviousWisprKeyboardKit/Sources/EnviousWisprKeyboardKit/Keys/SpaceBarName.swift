import UIKit

/// The keyboard's name on the space bar as it comes up, as Apple's shows its language there, so a
/// person sees which keyboard they are on. It fades by itself and goes at once with the first key.
/// VoiceOver goes on reading the key as the space bar.
final class SpaceBarName: UILabel {
  /// How long it stays once the keyboard is up, and how long it takes to go: about a second in all,
  /// with letters of this size, as Apple's on iOS 27.
  static let hold: TimeInterval = 0.75
  static let fade: TimeInterval = 0.2
  private static let pointSize: CGFloat = 17
  /// Letters are no smaller than this share of that size.
  private static let smallestScale: CGFloat = 0.75
  private static let margin: CGFloat = 6

  init() {
    super.init(frame: .zero)
    text = "EnviousWispr"
    textAlignment = .center
    isAccessibilityElement = false
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  /// Lies on the space bar, in smaller letters where the bar is narrow. Where it is too narrow for
  /// those, or the page has no space bar, the name is not shown: it is never cut off.
  func place(on space: CGRect?) {
    let base = UIFont.systemFont(ofSize: Self.pointSize)
    let width = (text! as NSString).size(withAttributes: [.font: base]).width
    let scale = space.map { min(1, ($0.width - 2 * Self.margin) / width) } ?? 0
    isHidden = scale < Self.smallestScale
    guard let space, !isHidden else { return }
    font = base.withSize(Self.pointSize * scale)
    frame = space
  }
}
