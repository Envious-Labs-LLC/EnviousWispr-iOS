import UIKit

/// What a pop-up is drawn on, no larger than the pop-up. Drawn on a view as large as the keyboard,
/// it would hold a picture of that size, close to 4 MB, filled again for each key.
@MainActor
final class PopUpCanvas: UIView {
  /// Room for the widest shadow around a pop-up.
  private static let shadowRoom: CGFloat = 24
  private let drawPopUp: () -> Void

  /// `drawPopUp` draws in the coordinates of the view this one is in.
  init(drawPopUp: @escaping () -> Void) {
    self.drawPopUp = drawPopUp
    super.init(frame: .zero)
    isOpaque = false
    backgroundColor = .clear
    isUserInteractionEnabled = false
    contentMode = .redraw
    isHidden = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  /// Covers `popUp`, as far as the view this one is in reaches, or lets its picture go.
  func show(_ popUp: CGRect?) {
    guard let popUp, let superview else {
      isHidden = true
      layer.contents = nil
      return
    }
    // From a whole point, so that nothing is drawn between two pixels.
    let area = popUp.insetBy(dx: -Self.shadowRoom, dy: -Self.shadowRoom).integral
      .intersection(superview.bounds)
    frame = area
    bounds.origin = area.origin
    isHidden = false
    setNeedsDisplay()
  }

  override func draw(_ rect: CGRect) { drawPopUp() }
}
