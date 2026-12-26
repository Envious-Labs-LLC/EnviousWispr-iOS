import SwiftUI

/// A place to try the keyboard: in the first run, and on the Typing page.
struct PracticeField: View {
  @Binding var text: String
  var prompt: LocalizedStringKey = "Your words appear here"
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    // In large text the longer words would be cut off. VoiceOver keeps them.
    let shown: LocalizedStringKey = textSize.isAccessibilitySize ? "Type here" : prompt
    TextField(
      text: $text,
      prompt: Text(shown).foregroundStyle(Color(Palette.secondaryText)),
      axis: .vertical
    ) {
      Text(prompt)
    }
    .lineLimit(1...4)
    .accessibilityLabel(Text(prompt))
    .accessibilityIdentifier("practice")
  }
}
