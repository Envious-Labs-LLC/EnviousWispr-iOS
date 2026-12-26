import SwiftUI

/// A place to try the keyboard: in the first run, and on the Typing page.
struct PracticeField: View {
  @Binding var text: String
  var prompt: LocalizedStringKey = "Your words appear here"
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    TextField(prompt, text: $text, axis: .vertical)
      // Fewer lines in large text, so that the page above stays in sight.
      .lineLimit(1...(textSize.isAccessibilitySize ? 2 : 4))
      .accessibilityIdentifier("practice")
  }
}
