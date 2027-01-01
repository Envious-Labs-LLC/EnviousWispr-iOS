import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

/// Everything that is set once, in six panels.
struct SettingsView: View {
  var openPlace: (AppTabs.Place) -> Void = { _ in }

  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.appearanceControl) private var appearanceControl
  @State private var path: [SettingsSearchDestination] = []
  @State private var search = ""
  @State private var pendingScrollTarget: String?
  private let languages = LanguageList.app

  private var trimmedSearch: String {
    search.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var searchResults: [SettingsSearchEntry] {
    SettingsSearchCatalog.search(search)
  }

  var body: some View {
    NavigationStack(path: $path) {
      ScrollViewReader { reader in
        ScrollView {
          if !trimmedSearch.isEmpty {
            SettingsSearchResultsView(results: searchResults) { entry in
              handleSearchSelection(entry, reader: reader)
            }
          } else {
            bentoGrid(reader: reader)
          }
        }
        .overlay {
          if !trimmedSearch.isEmpty, searchResults.isEmpty {
            ContentUnavailableView.search(text: search)
          }
        }
        .searchable(
          text: $search,
          placement: .navigationBarDrawer(displayMode: .always),
          prompt: "Search settings"
        )
        .autocorrectionDisabled()
        .background(Wall())
        .foregroundStyle(Color(Palette.text))
        .navigationTitle("Settings")
        .toolbarTitleDisplayMode(.inlineLarge)
        .announcing(appearanceControl.problem)
        .navigationDestination(for: SettingsSearchDestination.self) { destination in
          destinationView(for: destination)
        }
      }
    }
    .task { await languages.refresh() }
  }

  private func bentoGrid(reader: ScrollViewProxy) -> some View {
    VStack(spacing: 10) {
      anywhere
      let pair =
        textSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
      pair {
        panel(
          "Speech language", symbol: "character.bubble",
          note: Text(verbatim: languages.current.nameInApp),
          destination: .language
        )
        panel(
          "Typing", symbol: "keyboard",
          note: Text("Autocorrect and vibration"),
          destination: .typing
        )
      }
      .fixedSize(horizontal: false, vertical: true)
      appearanceCard
        .id("appearance")
      pair {
        panel(
          "Words it learns", symbol: "character.book.closed",
          note: Text("Names you fix on the keyboard"),
          destination: .selfLearning
        )
        panel(
          "Help and privacy", symbol: "questionmark.circle",
          note: Text("Your audio is never sent anywhere."),
          destination: .help
        )
      }
      .fixedSize(horizontal: false, vertical: true)
      NavigationLink(value: SettingsSearchDestination.acknowledgements) {
        Text("Acknowledgements")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(Color(Palette.accent))
          .frame(maxWidth: .infinity, minHeight: 44)
          .contentShape(.rect)
      }
    }
    .padding(16)
    .onAppear {
      guard let target = pendingScrollTarget else { return }
      pendingScrollTarget = nil
      Task { @MainActor in
        await Task.yield()
        withAnimation { reader.scrollTo(target, anchor: .center) }
      }
    }
  }

  private func handleSearchSelection(_ entry: SettingsSearchEntry, reader: ScrollViewProxy) {
    switch entry.destination {
    case .tabHome:
      search = ""
      openPlace(.home)
    case .tabDictionary:
      search = ""
      openPlace(.dictionary)
    case .tabAIPolish:
      search = ""
      openPlace(.polish)
    case .appearance:
      pendingScrollTarget = "appearance"
      search = ""
    case .anywhere, .language, .typing, .selfLearning, .help, .acknowledgements:
      search = ""
      path.append(entry.destination)
    }
  }

  @ViewBuilder private func destinationView(
    for destination: SettingsSearchDestination
  ) -> some View {
    switch destination {
    case .anywhere:
      WhenOpened { AnywhereView() }
    case .language:
      WhenOpened { LanguageView() }
    case .typing:
      WhenOpened { TypingView() }
    case .selfLearning:
      WhenOpened { SelfLearningView() }
    case .help:
      WhenOpened { HelpView() }
    case .acknowledgements:
      WhenOpened { AcknowledgementsView() }
    case .appearance, .tabHome, .tabDictionary, .tabAIPolish:
      EmptyView()
    }
  }

  /// The largest of them, with a picture of where the button is.
  private var anywhere: some View {
    NavigationLink(value: SettingsSearchDestination.anywhere) {
      Card {
        if !textSize.isAccessibilitySize { ControlCenterDrawing() }
        Text("Dictate from anywhere").font(.headline(20, like: .title3))
        Group {
          if UIDevice.hasActionButton {
            Text("With the Action button, Control Center, or a widget.")
          } else {
            Text("With Control Center or a widget.")
          }
        }
        .font(.subheadline)
        .multilineTextAlignment(.leading)
        .foregroundStyle(Color(Palette.secondaryText))
      }
      .contentShape(.rect)
    }
    .accessibilityIdentifier("Dictate from anywhere")
  }

  private func panel(
    _ title: LocalizedStringResource, symbol: String, note: Text,
    destination: SettingsSearchDestination
  ) -> some View {
    NavigationLink(value: destination) {
      Card(spacing: 8) {
        if !textSize.isAccessibilitySize { CardSymbol(name: symbol) }
        Text(title).font(.headline)
        note.font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
        Spacer(minLength: 0)
      }
      .multilineTextAlignment(.leading)
      .contentShape(.rect)
    }
    .accessibilityIdentifier(title.key)
  }

  private var appearanceCard: some View {
    Card(spacing: 10) {
      HStack(spacing: CardSymbol.gap) {
        if !textSize.isAccessibilitySize { CardSymbol(name: "circle.lefthalf.filled") }
        VStack(alignment: .leading, spacing: 2) {
          Text("Appearance").font(.headline)
          Text("App and keyboard look")
            .font(.subheadline)
            .foregroundStyle(Color(Palette.secondaryText))
        }
      }
      Picker(
        "Appearance",
        selection: Binding(
          get: { appearanceControl.preference },
          set: { appearanceControl.select($0) }
        )
      ) {
        Text("System").tag(AppearancePreference.system)
        Text("Light").tag(AppearancePreference.light)
        Text("Dark").tag(AppearancePreference.dark)
      }
      .pickerStyle(.segmented)
      .accessibilityIdentifier("Appearance")
      if let problem = appearanceControl.problem {
        Text(problem)
          .font(.footnote)
          .foregroundStyle(Color(Palette.problem))
      }
    }
  }
}

/// Keep it: a page made along with its link can show choices that were saved before a change.
private struct WhenOpened<Page: View>: View {
  let page: () -> Page

  var body: some View { page() }
}

#Preview { SettingsView() }
