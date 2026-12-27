import UIKit

/// A drawn key as VoiceOver finds it.
@MainActor
final class KeyAccessibilityElement: UIAccessibilityElement {
  let kind: KeyKind
  private let press: (KeyAccessibilityElement) -> Void

  init(container: KeyboardKeyPlaneView, kind: KeyKind) {
    self.kind = kind
    press = { [weak container] in container?.press($0) }
    super.init(accessibilityContainer: container)
  }

  override func accessibilityActivate() -> Bool {
    press(self)
    return true
  }
}

/// The key plane draws its keys, so VoiceOver gets one element for each. The microphone and globe
/// keys are controls of their own.
extension KeyboardKeyPlaneView {
  func refreshedKeyElements(_ current: [KeyAccessibilityElement]) -> [KeyAccessibilityElement] {
    let keys = engine.layout.keys.filter { $0.kind != .microphone && $0.kind != .globe }
    let kinds = keys.map(\.kind)
    let elements =
      current.map(\.kind) == kinds
      ? current : kinds.map { KeyAccessibilityElement(container: self, kind: $0) }
    for (element, key) in zip(elements, keys) {
      element.accessibilityFrameInContainerSpace = key.frame
      element.accessibilityLabel = accessibilityLabel(for: key)
      element.accessibilityTraits = .keyboardKey
      element.accessibilityValue = nil
      if key.kind == .shift {
        switch engine.shift.state {
        case .off: break
        case .on: element.accessibilityTraits.insert(.selected)
        case .locked:
          element.accessibilityTraits.insert(.selected)
          element.accessibilityValue = String(localized: "Caps lock")
        }
      }
      if key.kind == .returnKey && !returnIsEnabled || key.kind == .emoji && !emojiIsEnabled {
        element.accessibilityTraits.insert(.notEnabled)
      }
    }
    return elements
  }

  private func accessibilityLabel(for key: KeyboardKey) -> String {
    switch key.kind {
    case .character(let text): Self.spokenSymbols[text] ?? engine.displayLabel(for: key)
    case .shift: String(localized: "Shift")
    case .layerSwitch(.letters): String(localized: "Letters")
    case .layerSwitch(.numbers): String(localized: "Numbers")
    case .layerSwitch(.symbols): String(localized: "Symbols")
    case .delete: String(localized: "Delete")
    case .space: String(localized: "Space")
    case .returnKey: returnStyle.accessibilityLabel
    case .emoji: String(localized: "Emoji")
    case .microphone, .globe: key.label
    }
  }

  /// A press where the key is, down and up: what a finger does.
  fileprivate func press(_ element: KeyAccessibilityElement) {
    let frame = element.accessibilityFrameInContainerSpace
    let sample = TouchSample(
      point: CGPoint(x: frame.midX, y: frame.midY), timestamp: engine.clock())
    began(id: Self.voiceOverTouch, sample: sample)
    ended(id: Self.voiceOverTouch, sample: sample)
  }

  /// No finger's: theirs count up from 0.
  static let voiceOverTouch = -1

  /// Marks VoiceOver reads as a pause, or not at all, when they stand alone.
  private static let spokenSymbols: [String: String] = [
    ".": String(localized: "Period"), ",": String(localized: "Comma"),
    "?": String(localized: "Question mark"), "!": String(localized: "Exclamation mark"),
    "'": String(localized: "Apostrophe"), "\"": String(localized: "Quotation mark"),
    "-": String(localized: "Hyphen"), "/": String(localized: "Slash"),
    ":": String(localized: "Colon"), ";": String(localized: "Semicolon"),
    "(": String(localized: "Left parenthesis"), ")": String(localized: "Right parenthesis"),
    "[": String(localized: "Left bracket"), "]": String(localized: "Right bracket"),
    "{": String(localized: "Left brace"), "}": String(localized: "Right brace"),
    "\\": String(localized: "Backslash"), "|": String(localized: "Vertical bar"),
    "_": String(localized: "Underscore"), "~": String(localized: "Tilde"),
    "^": String(localized: "Caret"), "*": String(localized: "Asterisk"),
    "<": String(localized: "Less than"), ">": String(localized: "Greater than"),
    "•": String(localized: "Bullet"),
  ]
}
