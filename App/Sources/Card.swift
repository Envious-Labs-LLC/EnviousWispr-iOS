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

/// The first line of a panel. In large text the note goes under the title.
struct CardTitle<Icon: View>: View {
  let title: Text
  let note: LocalizedStringKey?
  @ViewBuilder let icon: Icon

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack {
        name
        Spacer()
        remark
        icon.accessibilityHidden(true)
      }
      HStack {
        VStack(alignment: .leading) {
          name
          remark
        }
        Spacer()
        icon.accessibilityHidden(true)
      }
    }
    .accessibilityElement(children: .combine)
  }

  private var name: some View { title.font(.headline) }

  private var remark: some View {
    note.map { Text($0).foregroundStyle(Color(Palette.secondaryText)) }
  }
}
