import UIKit

/// What the microphone key shows. The app decides it: the key only reports touches.
public enum MicrophoneKeyState: Equatable, Sendable {
  /// Dictation can't start here. A tap is still reported, so the app can say why.
  case unavailable
  case ready
  case starting
  case listening
  /// Turning the recording into text.
  case working
}

/// The microphone key at the trailing end of the strip. Tap it to start and again to finish, or
/// hold it while speaking.
@MainActor
final class MicrophoneKey: UIControl {
  /// A press this long lasts as long as the dictation. It is iOS's own long press.
  static let holdTime: TimeInterval = 0.5

  var onTap: (() -> Void)?
  /// The finger that started dictation has lifted after a hold, slid away, or was lost.
  var onHoldEnd: (() -> Void)?
  /// Whether a new touch at this point belongs to the keys under the strip.
  var yieldsTouch: ((CGPoint) -> Bool)?
  var dictation = MicrophoneKeyState.ready { didSet { if dictation != oldValue { refresh() } } }
  var palette = KeyboardPalette(isDark: false) { didSet { if palette != oldValue { refresh() } } }
  /// The drawn circle inside the control's larger touch target.
  var keycapFrame: CGRect = .zero { didSet { if keycapFrame != oldValue { setNeedsLayout() } } }

  /// When the press that started dictation began.
  private var holdBegan: TimeInterval?
  let disc = UIView()
  let symbol = UIImageView()
  private let spinner = UIActivityIndicatorView(style: .medium)

  override init(frame: CGRect) {
    super.init(frame: frame)
    disc.isUserInteractionEnabled = false
    symbol.contentMode = .center
    spinner.hidesWhenStopped = true
    spinner.isUserInteractionEnabled = false
    for view in [disc, symbol, spinner] { addSubview(view) }
    isAccessibilityElement = true
    accessibilityIdentifier = "microphone"
    addTarget(self, action: #selector(pressed(_:event:)), for: .touchDown)
    addTarget(self, action: #selector(lifted(_:event:)), for: .touchUpInside)
    addTarget(self, action: #selector(lost), for: [.touchUpOutside, .touchCancel])
    refresh()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  /// Dictation starts under the finger, so a hold misses no words. Everything else waits for the
  /// finger to lift, and can be slid away from.
  func press(at time: TimeInterval) {
    wasOffAtPress = isOff
    guard dictation == .ready else { return }
    holdBegan = time
    onTap?()
  }

  /// While the words are being written there is nothing for the key to do, so it is off: no
  /// light, click or vibration.
  private var isOff: Bool { dictation == .working }
  /// A finger that came down on the key while it was off starts nothing when it lifts, though the
  /// key has come back meanwhile.
  private var wasOffAtPress = false

  func lift(at time: TimeInterval) {
    guard let began = holdBegan else {
      if !isOff, !wasOffAtPress { onTap?() }
      return
    }
    holdBegan = nil
    if time - began >= Self.holdTime { onHoldEnd?() }
  }

  @objc func lost() {
    guard holdBegan != nil else { return }
    holdBegan = nil
    onHoldEnd?()
  }

  @objc private func pressed(_ key: MicrophoneKey, event: UIEvent) { press(at: event.timestamp) }
  @objc private func lifted(_ key: MicrophoneKey, event: UIEvent) { lift(at: event.timestamp) }

  override var isHighlighted: Bool { didSet { if isHighlighted != oldValue { refresh() } } }

  override func accessibilityActivate() -> Bool {
    guard !isOff else { return false }
    onTap?()
    return true
  }

  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    super.point(inside: point, with: event) && (isTracking || yieldsTouch?(point) != true)
  }

  var isRecording: Bool {
    switch dictation {
    case .starting, .listening: true
    case .unavailable, .ready, .working: false
    }
  }

  private func refresh() {
    let isFilled = isRecording || dictation == .ready
    symbol.image = UIImage(systemName: isRecording ? "checkmark" : "mic.fill")
    symbol.preferredSymbolConfiguration = .init(
      pointSize: 18, weight: isRecording ? .bold : .medium)
    symbol.tintColor = isFilled ? palette.onAccent : palette.accent
    symbol.alpha = dictation == .unavailable ? 0.4 : 1
    symbol.isHidden = dictation == .working
    disc.backgroundColor =
      isFilled
      ? palette.accent : isHighlighted && !isOff ? palette.pressedFill : palette.chipFill
    disc.alpha = isFilled && isHighlighted ? 0.75 : 1
    spinner.color = palette.textBase
    if dictation == .working { spinner.startAnimating() } else { spinner.stopAnimating() }
    // The tap that starts it quiets VoiceOver, or the microphone would hear it.
    accessibilityTraits = dictation == .ready ? [.button, .startsMediaSession] : .button
    if isOff { accessibilityTraits.insert(.notEnabled) }
    accessibilityLabel =
      isRecording
      ? String(localized: "Finish dictation", bundle: .module)
      : String(localized: "Start dictation", bundle: .module)
    accessibilityValue =
      switch dictation {
      case .unavailable: String(localized: "Unavailable", bundle: .module)
      case .working: String(localized: "Writing", bundle: .module)
      case .ready, .starting, .listening: nil
      }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let center = CGPoint(x: keycapFrame.midX, y: keycapFrame.midY)
    disc.bounds.size = keycapFrame.size
    disc.center = center
    disc.layer.cornerRadius = keycapFrame.height / 2
    symbol.bounds.size = keycapFrame.size
    symbol.center = center
    spinner.center = center
  }
}
