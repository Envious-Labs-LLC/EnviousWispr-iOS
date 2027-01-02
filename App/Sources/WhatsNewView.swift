import EnviousWisprCore
import SwiftUI

/// Release highlights for the current app version, marked seen when opened.
struct WhatsNewView: View {
  @Environment(\.dynamicTypeSize) private var textSize

  let version: String
  let store: WhatsNewStore

  private var entries: [WhatsNewEntry] {
    WhatsNewContent.entries(for: version)
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        if !version.isEmpty {
          Text("Version \(version)")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color(Palette.secondaryText))
            .padding(.horizontal, 6)
        }
        if entries.isEmpty {
          Card {
            Text("No highlights for this version.")
              .font(.subheadline)
              .foregroundStyle(Color(Palette.secondaryText))
              .fixedSize(horizontal: false, vertical: true)
          }
        } else {
          ForEach(entries) { entry in
            Card(spacing: 8) {
              HStack(alignment: .top, spacing: CardSymbol.gap) {
                if CardSymbol.inset(in: textSize) > 0 {
                  CardSymbol(name: entry.symbol)
                }
                VStack(alignment: .leading, spacing: 4) {
                  Text(entry.title)
                    .font(.headline)
                    .foregroundStyle(Color(Palette.text))
                    .accessibilityAddTraits(.isHeader)
                  Text(entry.summary)
                    .font(.subheadline)
                    .foregroundStyle(Color(Palette.secondaryText))
                    .fixedSize(horizontal: false, vertical: true)
                }
              }
            }
            .accessibilityElement(children: .combine)
          }
        }
        if let releasesURL = URL(string: WhatsNewContent.releasesURLString) {
          Link(destination: releasesURL) {
            Card {
              HStack(spacing: CardSymbol.gap) {
                if CardSymbol.inset(in: textSize) > 0 {
                  CardSymbol(name: "arrow.up.right.square")
                }
                Text("All releases on GitHub")
                  .font(.body.weight(.semibold))
                  .foregroundStyle(Color(Palette.accent))
                  .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                  .font(.footnote.weight(.semibold))
                  .foregroundStyle(Color(Palette.secondaryText))
                  .accessibilityHidden(true)
              }
            }
          }
          .accessibilityIdentifier("All releases on GitHub")
        }
      }
      .screenScrollPadding()
    }
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationTitle("What's new")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear {
      store.markSeen(currentVersion: version)
    }
  }
}

#Preview {
  NavigationStack {
    WhatsNewView(version: WhatsNewContent.currentVersion, store: WhatsNewStore())
  }
}
