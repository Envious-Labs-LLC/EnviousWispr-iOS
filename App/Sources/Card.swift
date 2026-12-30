import SwiftUI

/// The rounded panel each part of a page sits on.
struct Card<Content: View>: View {
  @Environment(\.colorSchemeContrast) private var contrast
  var spacing: CGFloat = 10
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: spacing) { content }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(18)
      .background(Color(Palette.surface), in: shape)
      .overlay {
        if contrast == .increased { shape.strokeBorder(Color(Palette.secondaryText)) }
      }
  }

  private var shape: RoundedRectangle { .card }
}

extension RoundedRectangle {
  /// The corner of every panel in the app, as round as the groups of iOS's own forms.
  static var card: RoundedRectangle { .rect(cornerRadius: 26, style: .continuous) }
}

/// A row of a list that stands as a panel of its own, and can still be swiped.
private struct CardListRow: ViewModifier {
  @Environment(\.colorSchemeContrast) private var contrast
  /// Just come, and tinted for a moment.
  let isNew: Bool

  func body(content: Content) -> some View {
    content
      // 16 to the panel, and 16 more to what is in it.
      .listRowInsets(EdgeInsets(top: 17, leading: 32, bottom: 17, trailing: 32))
      .listRowSeparator(.hidden)
      .listRowBackground(
        RoundedRectangle.card
          .fill(Color(Palette.surface))
          .overlay { RoundedRectangle.card.fill(Color(Palette.tint)).opacity(isNew ? 1 : 0) }
          .overlay {
            if contrast == .increased {
              RoundedRectangle.card.strokeBorder(Color(Palette.secondaryText))
            }
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 5))
  }
}

/// A row of such a list with nothing behind it: a heading, or a note.
private struct BareListRow: ViewModifier {
  func body(content: Content) -> some View {
    content
      .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 4, trailing: 20))
      .listRowSeparator(.hidden)
      .listRowBackground(Color.clear)
  }
}

extension View {
  func cardListRow(isNew: Bool = false) -> some View { modifier(CardListRow(isNew: isNew)) }
  func bareListRow() -> some View { modifier(BareListRow()) }
}

/// A symbol on a tinted square, in front of a name.
struct CardSymbol: View {
  static let side: CGFloat = 34
  static let gap: CGFloat = 12
  let name: String

  /// How far the names stand in. The largest text needs that room for the words.
  static func inset(in textSize: DynamicTypeSize) -> CGFloat {
    textSize.isAccessibilitySize ? 0 : side + gap
  }

  var body: some View {
    Image(systemName: name)
      .font(.system(size: 17, weight: .medium))
      .foregroundStyle(Color(Palette.accent))
      .frame(width: Self.side, height: Self.side)
      .background(Color(Palette.tint), in: .rect(cornerRadius: 9, style: .continuous))
      .accessibilityHidden(true)
  }
}

/// The round mark at the end of a row that can be chosen.
struct ChoiceMark: View {
  let isChosen: Bool

  var body: some View {
    Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
      .font(.title3)
      .foregroundStyle(Color(isChosen ? Palette.accent : Palette.secondaryText))
      .accessibilityHidden(true)
  }
}

/// A page shown over another, with a button to close it: sideways it fills the screen, and no swipe
/// takes it away.
struct ClosableSheet<Content: View>: View {
  @ViewBuilder let content: Content
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      content.toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", systemImage: "xmark") { dismiss() }
        }
      }
    }
    .tint(Color(Palette.accent))
  }
}
