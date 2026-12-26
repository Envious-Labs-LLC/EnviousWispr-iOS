import SwiftUI
import UIKit

/// EnviousWispr's colours in light and dark, shared by the app and the keyboard.
enum Palette {
  /// Words and symbols. The keyboard also fills its buttons with it, under `onAccent`.
  static let accent = dynamic(light: 0x6C22EB, dark: 0xA78BFA)
  static let onAccent = dynamic(light: 0xFFFFFF, dark: 0x1A1028)
  /// The app's filled buttons, always under white words.
  static let button = dynamic(light: 0x7C3AED, dark: 0x8B46F0)
  static let onButton = colour(0xFFFFFF)
  /// A switch that is on.
  static let on = dynamic(light: 0x00A366, dark: 0x5CC99A)
  /// The wall. By day the app lays a picture over it.
  static let background = dynamic(light: 0xDCD5F0, dark: 0x0D0B14)
  /// Cards and lists on the wall, which shows through a little.
  static let surface = dynamic(light: 0xFFFBFD, dark: 0x201B2B, opacity: (0.74, 0.92))
  /// What is typed or read inside a card.
  static let field = dynamic(light: 0xFFFFFF, dark: 0x2B2539)
  static let text = dynamic(light: 0x0F0A1A, dark: 0xECE9F4)
  static let secondaryText = dynamic(light: 0x4A3D60, dark: 0xAAA2BF)
  /// iOS's own red is too light to read on these backgrounds.
  static let problem = dynamic(light: 0xB3261E, dark: 0xFF8A80)
  /// Behind a symbol or an example, inside a card.
  static let tint = dynamic(light: 0x7C3AED, dark: 0xA78BFA, opacity: (0.12, 0.16))
  static let line = dynamic(light: 0x4A3D60, dark: 0xAAA2BF, opacity: (0.16, 0.18))
  /// For a shape that has stepped back, never for words.
  static let quiet = dynamic(light: 0xA39CB0, dark: 0x6C657C)

  private static func dynamic(
    light: UInt32, dark: UInt32, opacity: (light: CGFloat, dark: CGFloat) = (1, 1)
  ) -> UIColor {
    UIColor {
      $0.userInterfaceStyle == .dark
        ? colour(dark).withAlphaComponent(opacity.dark)
        : colour(light).withAlphaComponent(opacity.light)
    }
  }

  static func colour(_ hex: UInt32) -> UIColor {
    UIColor(
      red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
      blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
  }
}
