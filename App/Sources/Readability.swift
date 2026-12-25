import SwiftUI

extension Text {
  /// For the title and the note of a section: iOS's own gray is too light on our background.
  func quiet() -> Text { foregroundStyle(Color(Palette.secondaryText)) }
}

extension View {
  /// Tells someone using VoiceOver about a message that appears away from where they are.
  func announcing(_ message: String?) -> some View {
    onChange(of: message) { if let message { UIAccessibility.announce(message) } }
  }
}
