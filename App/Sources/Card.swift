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

  private var shape: RoundedRectangle { .rect(cornerRadius: 26, style: .continuous) }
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

/// One of several rows in a card: a symbol, a name, and what is chosen. What does not fit beside
/// the name goes under it, never cut off.
struct CardRow: View {
  @Environment(\.dynamicTypeSize) private var textSize
  let symbol: String
  let title: Text
  var value: Text?

  var body: some View {
    HStack(spacing: CardSymbol.gap) {
      if CardSymbol.inset(in: textSize) > 0 { CardSymbol(name: symbol) }
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 12) {
          title
          Spacer(minLength: 0)
          value.foregroundStyle(Color(Palette.secondaryText))
        }
        .lineLimit(1)
        VStack(alignment: .leading, spacing: 2) {
          title
          value.font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .foregroundStyle(Color(Palette.text))
      Image(systemName: "chevron.right")
        .font(.footnote.weight(.semibold))
        .foregroundStyle(Color(Palette.secondaryText))
        .accessibilityHidden(true)
    }
    .frame(minHeight: 52)
    .contentShape(.rect)
  }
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

/// Between two rows, under their names.
struct CardLine: View {
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    Color(Palette.line)
      .frame(height: 1)
      .padding(.leading, CardSymbol.inset(in: textSize))
  }
}
