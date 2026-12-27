import UIKit

extension TypingKeyboardView {
  /// Puts the keyboard at the bottom of `view`, at its own height, and asks iOS for that height.
  /// Returns the two constraints whose constant has to follow `preferredHeight`.
  ///
  /// While a keyboard comes up, iOS gives its view other heights before the one asked for: the
  /// whole screen, then about 200 points too many (iOS 26.5, coming from another keyboard). Keys
  /// pinned to the top as well were drawn up there for a few frames, four rows too high. The
  /// bottom of the view is the bottom of the keyboard at every one of those heights, so nothing is
  /// drawn above the keyboard's own height and nothing moves. Where iOS gives less than asked for,
  /// the keyboard takes what there is and fits its rows into it.
  public func holdToBottom(of view: UIView) -> [NSLayoutConstraint] {
    translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(self)
    let asked = view.heightAnchor.constraint(equalToConstant: preferredHeight)
    asked.priority = .init(999)
    // Under `asked`, so the view still takes the height the keyboard wants where iOS lets it.
    let own = heightAnchor.constraint(equalToConstant: preferredHeight)
    own.priority = .init(998)
    NSLayoutConstraint.activate([
      leadingAnchor.constraint(equalTo: view.leadingAnchor),
      trailingAnchor.constraint(equalTo: view.trailingAnchor),
      bottomAnchor.constraint(equalTo: view.bottomAnchor),
      topAnchor.constraint(greaterThanOrEqualTo: view.topAnchor),
      asked,
      own,
    ])
    return [asked, own]
  }
}
