import SwiftUI
import UIKit

/// EnviousWispr's colours in light and dark, shared by the app and the keyboard.
enum Palette {
  static let accent = dynamic(light: 0x7C3AED, dark: 0xA78BFA)
  static let onAccent = dynamic(light: 0xFFFFFF, dark: 0x1A1028)
  static let background = dynamic(light: 0xF8F5FF, dark: 0x120D1C)
  static let surface = dynamic(light: 0xFFFFFF, dark: 0x1F1830)
  static let text = dynamic(light: 0x0F0A1A, dark: 0xF4F0FF)
  static let secondaryText = dynamic(light: 0x5B5470, dark: 0xB5ABC9)
  /// iOS's own red is too light to read on these backgrounds.
  static let problem = dynamic(light: 0xC4161C, dark: 0xFF7B7D)

  private static func dynamic(light: UInt32, dark: UInt32) -> UIColor {
    UIColor { $0.userInterfaceStyle == .dark ? colour(dark) : colour(light) }
  }

  private static func colour(_ hex: UInt32) -> UIColor {
    UIColor(
      red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
      blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
  }
}
