import UIKit

/// The keys' clicks and haptics. iOS plays a keyboard's haptics only with Full Access, so none are
/// asked for without it.
@MainActor
final class KeyFeedback {
  private let isAllowed: () -> Bool
  /// The system's key click, the only sound a keyboard may play. Tests count it.
  var playClick: () -> Void = { UIDevice.current.playInputClick() }
  private(set) var ticks: KeyTickHaptics?
  private let selection = UISelectionFeedbackGenerator()
  let trackpad: TrackpadHapticFeedback

  init(isAllowed: @escaping () -> Bool) {
    self.isAllowed = isAllowed
    trackpad = TrackpadHapticFeedback(
      driver: UIKitTrackpadHapticDriver(selectionGenerator: selection))
    trackpad.allowsHaptics = isAllowed
  }

  /// A key went down, or a held delete repeated.
  func keyDown() {
    playClick()
    if isAllowed() { readyTicks().tick() }
  }

  /// The finger moved to another accent, or a slide on delete took another word.
  func selectionChanged() {
    guard isAllowed() else { return }
    selection.selectionChanged()
    selection.prepare()
  }

  func prepare() {
    guard isAllowed() else { return }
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
