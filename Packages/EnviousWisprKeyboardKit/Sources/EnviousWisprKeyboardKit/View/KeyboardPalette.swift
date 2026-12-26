import UIKit

/// The keyboard's colours, light and dark, calibrated against Apple's iOS 26 Liquid Glass
/// keyboard. Dark follows the keyboard's trait collection, which iOS sets from the field's
/// `keyboardAppearance` and the host's current style, as it does the system platter behind the
/// keys. The document proxy's `keyboardAppearance` can't decide it: the host resolves a default
/// field to light or dark when it sends its traits and doesn't send them again when only its style
/// changes, so after switching apps it could still say light in dark mode.
struct KeyboardPalette: Equatable {
  let isDark: Bool
  /// The app's accent, for keys that act (send, go, search) and the microphone.
  let accent: UIColor
  let onAccent: UIColor

  init(isDark: Bool, style: KeyboardStyle = KeyboardStyle()) {
    let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
    self.isDark = isDark
    accent = style.accent.resolvedColor(with: traits)
    onAccent = style.onAccent.resolvedColor(with: traits)
  }

  static func isDark(traits: UITraitCollection) -> Bool {
    traits.userInterfaceStyle == .dark
  }

  private static func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> UIColor {
    UIColor(
      red: CGFloat((hex >> 16) & 0xFF) / 255,
      green: CGFloat((hex >> 8) & 0xFF) / 255,
      blue: CGFloat(hex & 0xFF) / 255,
      alpha: alpha
    )
  }

  /// Text and marks on the glass: the strip and the emoji panel.
  var textBase: UIColor { isDark ? .white : .black }
  var textMuted: UIColor { isDark ? UIColor(white: 1, alpha: 0.56) : Self.rgb(0x525763) }

  /// A label or symbol on a key, its pop-up or the accent callout.
  var keyText: UIColor { textBase }

  /// Unified iOS 26 Liquid Glass keycap fill across letters and modifiers: `white @ 0.16`
  /// composites to `(61,61,63)` on dark `(23,24,26)` and `(94,94,96)` on dark-field `(64,64,66)`.
  var keyFill: UIColor { isDark ? UIColor(white: 1, alpha: 0.16) : .white }
  /// What's pressed on the glass rather than on a key: an emoji, the emoji panel's ABC.
  var pressedFill: UIColor { isDark ? UIColor(white: 1, alpha: 0.28) : Self.rgb(0xD8DCE4) }
  /// A held key on the key plane, under its pop-up: Apple's grey (222 on white keys; 105 on
  /// dark ones, iOS 27.2).
  var keyHeldFill: UIColor { isDark ? UIColor(white: 1, alpha: 0.32) : Self.rgb(0xDEDEDE) }
  /// A held shift, delete, globe, emoji or return key: Apple's darker grey (197, 197, 201;
  /// 131 on dark keys).
  var functionHeldFill: UIColor { isDark ? UIColor(white: 1, alpha: 0.44) : Self.rgb(0xC5C5C9) }
  /// A held space bar: only a shade darker (242, 242, 247; 56 on dark keys).
  var spaceHeldFill: UIColor { isDark ? UIColor(white: 1, alpha: 0.1) : Self.rgb(0xF2F2F7) }
  /// Opaque so balloons and menus float cleanly over the strip and neighbouring keys.
  var popupFill: UIColor { isDark ? Self.rgb(0x4E5056) : .white }
  /// The key pop-up's and the accent callout's bubble: white, or in dark Apple's neutral grey
  /// (63 at its top, lightening downward).
  var bubbleFill: UIColor { isDark ? Self.rgb(0x3F3F41) : .white }
  var bubbleShadow: UIColor { UIColor(white: 0, alpha: isDark ? 0.3 : 0.1) }
  /// The accent callout's selected option: a grey square behind it (227, 227, 230; 87 in dark).
  var accentSelectFill: UIColor { isDark ? Self.rgb(0x57575A) : Self.rgb(0xE3E3E6) }
  var popupBorder: UIColor {
    isDark ? UIColor(white: 1, alpha: 0.14) : UIColor(white: 0, alpha: 0.08)
  }
  var popupShadow: UIColor { UIColor(white: 0, alpha: isDark ? 0.42 : 0.18) }

  var chipFill: UIColor {
    isDark ? UIColor(white: 1, alpha: 0.11) : UIColor(white: 0, alpha: 0.065)
  }
  var separator: UIColor {
    isDark ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 0, alpha: 0.10)
  }

  /// Apple's predictive bar, measured on its platter (dark (34,34,35), light (226,227,232),
  /// iOS 27.2): words (163,163,164) / (74,74,76), dividers (50,50,53) / (211,212,217), and the
  /// pending autocorrection's and a pressed word's capsule (115,115,115) under white words /
  /// (235,237,240) under (44,46,49).
  var stripText: UIColor {
    isDark ? UIColor(white: 1, alpha: 0.58) : UIColor(white: 0, alpha: 0.67)
  }
  var stripDivider: UIColor {
    isDark ? UIColor(white: 1, alpha: 0.075) : UIColor(white: 0, alpha: 0.066)
  }
  /// A pending autocorrection's or pressed word's capsule.
  var stripPillFill: UIColor {
    isDark ? UIColor(white: 1, alpha: 0.37) : UIColor(white: 1, alpha: 0.33)
  }
  var stripPillText: UIColor { isDark ? .white : UIColor(white: 0, alpha: 0.81) }

  /// Return as send, go or search, where Apple's is its blue, and that key held.
  var actionFill: UIColor { accent }
  var actionPressedFill: UIColor { accent.withAlphaComponent(0.75) }
  /// That key while it's off because the field is empty: Apple's grey (191, 192, 197; 121 on
  /// dark, iOS 27.2).
  var actionDisabledFill: UIColor { isDark ? UIColor(white: 1, alpha: 0.39) : Self.rgb(0xBFC0C5) }
  /// An off return key's glyph: barely there (10% of the label colour on Apple's, light or dark).
  var returnDisabledInk: UIColor { keyText.withAlphaComponent(0.1) }

  /// The keyboard's name on the space bar, in the grey Apple's writes its language there.
  var spaceNameInk: UIColor { textMuted }

  static let cornerRadius: CGFloat = 8.5
}

extension CGContext {
  /// A flat keycap, as iOS 26 draws them.
  func fillKeycap(_ rect: CGRect, fill: UIColor, radius: CGFloat = KeyboardPalette.cornerRadius) {
    let path = UIBezierPath(roundedRect: rect, cornerRadius: radius).cgPath
    saveGState()
    addPath(path)
    setFillColor(fill.cgColor)
    fillPath()
    restoreGState()
  }
}
