import EnviousWisprCore
import SwiftUI

/// Lets the person opt into bundled domain vocabulary packs. All packs start off.
struct VocabularyPacksView: View {
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.scenePhase) private var scenePhase

  private let settingsStore: VocabularyPackSettingsStore?
  private let packStore = VocabularyPackStore()
  private let onChange: () -> Void

  @State private var settings: VocabularyPackSettings
  @State private var browsingPack: VocabularyPackID?
  @State private var problem: String?

  private var availablePacks: [VocabularyPackID] {
    packStore.availablePackIDs()
  }

  init(onChange: @escaping () -> Void = {}) {
    let settingsStore = VocabularyPackSettingsStore(appGroup: appGroup)
    self.settingsStore = settingsStore
    self.onChange = onChange
    _settings = State(initialValue: settingsStore?.read() ?? VocabularyPackSettings())
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text("Boost words for specific topics. Your own words always take priority.")
          .font(.subheadline)
          .foregroundStyle(Color(Palette.secondaryText))
          .padding(.horizontal, 6)
          .padding(.vertical, 2)

        if let problem {
          Card {
            Text(problem)
              .font(.subheadline)
              .foregroundStyle(Color(Palette.problem))
              .fixedSize(horizontal: false, vertical: true)
          }
        }

        ForEach(availablePacks) { pack in
          packCard(for: pack)
        }
      }
      .screenScrollPadding()
    }
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationTitle("Vocabulary packs")
    .navigationBarTitleDisplayMode(.inline)
    .announcing(problem)
    .onAppear { refresh() }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { refresh() }
    }
    .sheet(item: $browsingPack) { pack in
      ClosableSheet {
        VocabularyPackBrowseSheet(pack: pack, entries: packStore.entries(for: pack))
      }
      .dictationBar()
    }
  }

  private func packCard(for pack: VocabularyPackID) -> some View {
    let entries = packStore.entries(for: pack)
    let isOn = Binding(
      get: { settings.isEnabled(pack) },
      set: { setEnabled(pack, isOn: $0) }
    )
    let examplesText = pack.exampleTerms.joined(separator: ", ")
    let countText =
      entries.count == 1
      ? String(localized: "1 word")
      : String(localized: "\(entries.count) words")

    return Card(spacing: 10) {
      if textSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 8) {
          packHeader(pack: pack, countText: countText)
          Toggle(pack.displayName, isOn: isOn)
            .tint(Color(Palette.on))
            .labelsHidden()
            .accessibilityIdentifier(pack.displayName)
        }
      } else {
        HStack(alignment: .top, spacing: CardSymbol.gap) {
          if CardSymbol.inset(in: textSize) > 0 {
            CardSymbol(name: pack.symbol)
          }
          packHeader(pack: pack, countText: countText)
          Spacer(minLength: 8)
          Toggle(pack.displayName, isOn: isOn)
            .tint(Color(Palette.on))
            .labelsHidden()
            .accessibilityIdentifier(pack.displayName)
        }
      }

      Text("Examples: \(examplesText)")
        .font(.footnote)
        .foregroundStyle(Color(Palette.secondaryText))
        .fixedSize(horizontal: false, vertical: true)

      Divider().overlay(Color(Palette.line))

      Button {
        browsingPack = pack
      } label: {
        HStack {
          Text("Browse words")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color(Palette.accent))
            .multilineTextAlignment(.leading)
          Spacer(minLength: 8)
          Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color(Palette.secondaryText))
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
      }
      .buttonStyle(.borderless)
      .accessibilityLabel("Browse \(pack.displayName) words")
      .accessibilityIdentifier("browse \(pack.rawValue) pack")
    }
  }

  private func packHeader(pack: VocabularyPackID, countText: String) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          packTitleAndCount(pack: pack, countText: countText)
        }
        .lineLimit(1)
        VStack(alignment: .leading, spacing: 2) {
          packTitleAndCount(pack: pack, countText: countText)
        }
      }
      Text(pack.summary)
        .font(.subheadline)
        .foregroundStyle(Color(Palette.secondaryText))
        .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private func packTitleAndCount(
    pack: VocabularyPackID, countText: String
  ) -> some View {
    Text(pack.displayName)
      .font(.headline)
      .foregroundStyle(Color(Palette.text))
      .accessibilityAddTraits(.isHeader)
    Text(countText)
      .font(.footnote.weight(.medium))
      .foregroundStyle(Color(Palette.secondaryText))
  }

  private func refresh() {
    guard let settingsStore else { return }
    settings = settingsStore.read()
  }

  private func setEnabled(_ pack: VocabularyPackID, isOn: Bool) {
    do {
      guard let settingsStore else { throw CocoaError(.fileNoSuchFile) }
      settings = try settingsStore.setEnabled(pack, isOn: isOn)
      problem = nil
      onChange()
    } catch {
      problem = String(localized: "Could not save. Try again.")
    }
  }
}

private struct VocabularyPackBrowseSheet: View {
  let pack: VocabularyPackID
  let entries: [CustomWordEntry]

  @State private var query = ""

  private var trimmedQuery: String {
    query.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var filteredEntries: [CustomWordEntry] {
    guard !trimmedQuery.isEmpty else { return entries }
    return entries.filter { entry in
      entry.word.localizedCaseInsensitiveContains(trimmedQuery)
        || entry.aliases.contains { $0.localizedCaseInsensitiveContains(trimmedQuery) }
    }
  }

  var body: some View {
    List {
      if filteredEntries.isEmpty {
        Text("No matching words.")
          .foregroundStyle(Color(Palette.secondaryText))
          .frame(maxWidth: .infinity, alignment: .leading)
          .cardListRow()
      } else {
        ForEach(filteredEntries, id: \.word) { entry in
          VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: entry.word)
              .font(.headline)
              .foregroundStyle(Color(Palette.text))
            if !entry.aliases.isEmpty {
              Text("Instead of \(entry.aliases.formatted(.list(type: .or)))")
                .font(.subheadline)
                .foregroundStyle(Color(Palette.secondaryText))
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .cardListRow()
        }
      }
    }
    .listStyle(.plain)
    .environment(\.defaultMinListRowHeight, 1)
    .scrollContentBackground(.hidden)
    .background(Wall())
    .navigationTitle(pack.displayName)
    .navigationBarTitleDisplayMode(.inline)
    .searchable(
      text: $query,
      placement: .navigationBarDrawer(displayMode: .always),
      prompt: "Search pack words"
    )
  }
}

#Preview {
  NavigationStack {
    VocabularyPacksView()
  }
}
