import SwiftUI

/// The rounded panel each part of the first screen sits on.
struct Card<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 10) { content }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(16)
      .background(Color(Palette.surface), in: .rect(cornerRadius: 16))
  }
}
