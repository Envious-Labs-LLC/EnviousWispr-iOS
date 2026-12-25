import CoreGraphics
import Foundation

/// Which iOS this runs on, for the few places Apple's keyboard was measured to differ between
/// versions. Tests set it.
enum SystemVersion {
  nonisolated(unsafe) static var major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
}

/// Which of Apple's iPhone key planes a screen gets, by its height in points: Apple's keycaps
/// and rows differ with it (iOS 27.2).
enum KeyboardPhoneSize: Sendable {
  /// A Home-button iPhone (the SE, 667 pt).
  case homeButton
  /// 844 to 874 pt (the 17e, 16, 17 and 17 Pro), and anything else under 900 pt.
  case regular
  /// 900 pt and taller (the Air, the Plus and Pro Max sizes).
  case large

  static func current(screenSize: CGSize) -> KeyboardPhoneSize {
    let tall = max(screenSize.width, screenSize.height)
    if tall < 700 { return .homeButton }
    return tall < 900 ? .regular : .large
  }
}

/// Where the keyboard is shown. Every iPhone is `.phone`. The iPhone Duo, a foldable, sets
/// third-party keyboards in an inset platter with iOS's own band above them, and Apple sizes
/// its keys there for each screen.
enum KeyboardPosture: Sendable {
  case phone
  /// The Duo folded: its 466 × 678 pt cover screen, either way up.
  case cover
  /// The Duo unfolded and held upright: the inner screen is wider than tall (951 × 669 pt).
  case unfoldedWide
  /// The Duo unfolded and turned: the inner screen is taller than wide (669 × 951 pt).
  case unfoldedTall

  /// The Duo's model identifier (the simulator's too).
  static let foldableModels: Set<String> = ["iPhone19,4"]

  /// The posture for a screen of `screenSize` points, as it is turned now.
  static func current(screenSize: CGSize, isFoldable: Bool) -> KeyboardPosture {
    guard isFoldable else { return .phone }
    guard min(screenSize.width, screenSize.height) >= 600 else { return .cover }
    return screenSize.width > screenSize.height ? .unfoldedWide : .unfoldedTall
  }

  /// Apple splits its keyboard on the Duo unfolded and held upright, so ours does too. Apple's
  /// Split Keyboard preference can't be read.
  var splitsKeyboard: Bool { self == .unfoldedWide }

  /// How far in from the screen's side Apple's keycaps start on the Duo; nil on an iPhone,
  /// where the keyboard has the whole width.
  var appleKeyInset: CGFloat? {
    switch self {
    case .phone: nil
    // Folded: 18.5 pt in on the 466 pt cover screen.
    case .cover: 18.5
    // Unfolded: 86 pt in on the 951 pt split screen, 19 pt turned (iOS 27.3).
    case .unfoldedWide: 86
    case .unfoldedTall: 19
    }
  }
}
