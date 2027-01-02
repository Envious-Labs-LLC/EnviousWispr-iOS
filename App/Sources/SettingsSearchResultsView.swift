import EnviousWisprCore
import SwiftUI

/// Matching settings pages and tabs shown while searching in Settings.
struct SettingsSearchResultsView: View {
  let results: [SettingsSearchEntry]
  let onSelect: (SettingsSearchEntry) -> Void

  @Environment(\.dismissSearch) private var dismissSearch
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    VStack(spacing: 10) {
      ForEach(results) { entry in
        Button {
          dismissSearch()
          onSelect(entry)
        } label: {
          Card(spacing: 8) {
            HStack(alignment: .center, spacing: CardSymbol.gap) {
              if !textSize.isAccessibilitySize {
                CardSymbol(name: entry.symbol)
              }
              VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: entry.title)
                  .font(.headline)
                  .foregroundStyle(Color(Palette.text))
                Text(verbatim: entry.subtitle)
                  .font(.subheadline)
                  .foregroundStyle(Color(Palette.secondaryText))
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              Image(systemName: chevronSymbol(for: entry.destination))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(Palette.secondaryText))
                .accessibilityHidden(true)
            }
          }
          .frame(minHeight: 44)
          .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .multilineTextAlignment(.leading)
        .accessibilityIdentifier(entry.title)
      }
    }
    .screenScrollPadding()
  }

  private func chevronSymbol(for destination: SettingsSearchDestination) -> String {
    if destination.inlineScrollID != nil {
      return "arrow.down.circle"
    }
    switch destination {
    case .tabHome, .tabDictionary, .tabAIPolish:
      return "arrow.up.right"
    case .anywhere, .language, .typing, .selfLearning, .setupCheck, .bluetoothGuide,
      .whatsNew, .transcribeFile, .vocabularyPacks, .help, .acknowledgements,
      .appearance, .otherAudio, .silenceStop:
      return "chevron.right"
    }
  }
}
