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
          element.accessibilityValue = String(localized: "Caps lock", bundle: .module)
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
    case .shift: String(localized: "Shift", bundle: .module)
    case .layerSwitch(.letters): String(localized: "Letters", bundle: .module)
    case .layerSwitch(.numbers): String(localized: "Numbers", bundle: .module)
    case .layerSwitch(.symbols): String(localized: "Symbols", bundle: .module)
    case .delete: String(localized: "Delete", bundle: .module)
    case .space: String(localized: "Space", bundle: .module)
    case .returnKey: returnStyle.accessibilityLabel
    case .emoji: String(localized: "Emoji", bundle: .module)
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
    ".": String(localized: "Period", bundle: .module),
    ",": String(localized: "Comma", bundle: .module),
    "?": String(localized: "Question mark", bundle: .module),
    "!": String(localized: "Exclamation mark", bundle: .module),
    "'": String(localized: "Apostrophe", bundle: .module),
    "\"": String(localized: "Quotation mark", bundle: .module),
    "-": String(localized: "Hyphen", bundle: .module),
    "/": String(localized: "Slash", bundle: .module),
    ":": String(localized: "Colon", bundle: .module),
    ";": String(localized: "Semicolon", bundle: .module),
    "(": String(localized: "Left parenthesis", bundle: .module),
    ")": String(localized: "Right parenthesis", bundle: .module),
    "[": String(localized: "Left bracket", bundle: .module),
    "]": String(localized: "Right bracket", bundle: .module),
    "{": String(localized: "Left brace", bundle: .module),
    "}": String(localized: "Right brace", bundle: .module),
    "\\": String(localized: "Backslash", bundle: .module),
    "|": String(localized: "Vertical bar", bundle: .module),
    "_": String(localized: "Underscore", bundle: .module),
    "~": String(localized: "Tilde", bundle: .module),
    "^": String(localized: "Caret", bundle: .module),
    "*": String(localized: "Asterisk", bundle: .module),
    "<": String(localized: "Less than", bundle: .module),
    ">": String(localized: "Greater than", bundle: .module),
    "•": String(localized: "Bullet", bundle: .module),
  ]
}
