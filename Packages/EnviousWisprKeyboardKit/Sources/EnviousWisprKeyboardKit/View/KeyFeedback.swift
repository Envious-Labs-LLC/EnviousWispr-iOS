import UIKit

/// The keys' clicks and haptics. iOS plays a keyboard's haptics only with Full Access, so none are
/// asked for without it, nor with the person's key vibration off, as it starts. Clicks follow iOS
/// Settings.
@MainActor
final class KeyFeedback {
  private let isAllowed: () -> Bool
  /// The person's choice on the app's Typing page.
  var vibrates = false {
    didSet { if !vibrates { tearDown() } }
  }
  private var playsHaptics: Bool { vibrates && isAllowed() }
  /// The system's key click, the only sound a keyboard may play. Tests count it.
  var playClick: () -> Void = { UIDevice.current.playInputClick() }
  private(set) var ticks: KeyTickHaptics?
  private let selection = UISelectionFeedbackGenerator()
  let trackpad: TrackpadHapticFeedback

  init(isAllowed: @escaping () -> Bool) {
    self.isAllowed = isAllowed
    trackpad = TrackpadHapticFeedback(
      driver: UIKitTrackpadHapticDriver(selectionGenerator: selection))
    trackpad.allowsHaptics = { [weak self] in self?.playsHaptics ?? false }
  }

  /// A key went down, or a held delete repeated.
  func keyDown() {
    playClick()
    if playsHaptics { readyTicks().tick() }
  }

  /// The finger moved to another accent, or a slide on delete took another word.
  func selectionChanged() {
    guard playsHaptics else { return }
    selection.selectionChanged()
    selection.prepare()
  }

  func prepare() {
    guard playsHaptics else { return }
    readyTicks().prepare()
    selection.prepare()
  }

  func tearDown() {
    trackpad.tearDown()
    ticks?.tearDown()
    ticks = nil
  }

  private func readyTicks() -> KeyTickHaptics {
    let ticks = ticks ?? KeyTickHaptics()
    self.ticks = ticks
    return ticks
  }
}
