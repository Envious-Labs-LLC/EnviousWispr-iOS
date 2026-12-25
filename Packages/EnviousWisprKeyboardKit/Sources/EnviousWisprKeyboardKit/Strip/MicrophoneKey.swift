import UIKit

/// What the microphone key shows. The app decides it: the key only reports taps.
public enum MicrophoneKeyState: Equatable, Sendable {
  /// Dictation can't start here. A tap is still reported, so the app can say why.
  case unavailable
  case ready
  case starting
  /// `level`: how loud the person is, 0 to 1.
  case listening(level: Float)
  /// Turning the recording into text.
  case working
}

/// The microphone key at the trailing end of the strip.
@MainActor
final class MicrophoneKey: UIControl {
  var onTap: (() -> Void)?
  /// Whether a new touch at this point belongs to the keys under the strip.
  var yieldsTouch: ((CGPoint) -> Bool)?
  var dictation = MicrophoneKeyState.ready { didSet { if dictation != oldValue { refresh() } } }
  var palette = KeyboardPalette(isDark: false) { didSet { if palette != oldValue { refresh() } } }
  /// The drawn capsule inside the control's larger touch target.
  var keycapFrame: CGRect = .zero { didSet { if keycapFrame != oldValue { setNeedsLayout() } } }

  private let capsule = UIView()
  private let symbol = UIImageView()
  private let spinner = UIActivityIndicatorView(style: .medium)

  override init(frame: CGRect) {
    super.init(frame: frame)
    capsule.isUserInteractionEnabled = false
    symbol.contentMode = .center
    symbol.preferredSymbolConfiguration = .init(pointSize: 18, weight: .medium)
    spinner.hidesWhenStopped = true
    spinner.isUserInteractionEnabled = false
    for view in [capsule, symbol, spinner] { addSubview(view) }
    isAccessibilityElement = true
    accessibilityTraits = .button
    accessibilityIdentifier = "microphone"
    addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .touchUpInside)
    refresh()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override var isHighlighted: Bool { didSet { if isHighlighted != oldValue { refresh() } } }

  override func accessibilityActivate() -> Bool {
    onTap?()
    return true
  }

  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    super.point(inside: point, with: event) && (isTracking || yieldsTouch?(point) != true)
  }

  private var isRecording: Bool {
    switch dictation {
    case .starting, .listening: true
    case .unavailable, .ready, .working: false
    }
  }

  private func refresh() {
    symbol.image = UIImage(systemName: isRecording ? "stop.fill" : "mic.fill")
    symbol.tintColor = isRecording ? palette.onAccent : palette.accent
    symbol.alpha = dictation == .unavailable ? 0.4 : 1
    symbol.isHidden = dictation == .working
    capsule.backgroundColor =
      isRecording ? palette.accent : isHighlighted ? palette.pressedFill : palette.chipFill
    capsule.alpha = isRecording && isHighlighted ? 0.75 : 1
    spinner.color = palette.textBase
    if dictation == .working { spinner.startAnimating() } else { spinner.stopAnimating() }
    // The capsule swells a little with the voice, inside the strip.
    var level: CGFloat = 0
    if case .listening(let loudness) = dictation { level = CGFloat(min(max(loudness, 0), 1)) }
    let swell = 1 + 0.12 * level
    capsule.transform = CGAffineTransform(scaleX: swell, y: swell)
    accessibilityLabel =
      isRecording ? String(localized: "Finish dictation") : String(localized: "Start dictation")
    accessibilityValue =
      switch dictation {
      case .unavailable: String(localized: "Unavailable")
      case .working: String(localized: "Writing")
      case .ready, .starting, .listening: nil
      }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let center = CGPoint(x: keycapFrame.midX, y: keycapFrame.midY)
    capsule.bounds.size = keycapFrame.size
    capsule.center = center
    capsule.layer.cornerRadius = keycapFrame.height / 2
    symbol.bounds.size = keycapFrame.size
    symbol.center = center
    spinner.center = center
  }
}
