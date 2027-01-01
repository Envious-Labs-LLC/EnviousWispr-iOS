import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

/// Everything that is set once, in five panels.
struct SettingsView: View {
  @Environment(\.dynamicTypeSize) private var textSize
  private let languages = LanguageList.app
  private let appearanceStore = AppearanceSettingsStore(appGroup: appGroup)
  @State private var appearance =
    AppearanceSettingsStore(appGroup: appGroup)?.read().preference ?? .system
  @State private var appearanceProblem: String?

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 10) {
          anywhere
          let pair =
            textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
          pair {
            panel(
              "Speech language", symbol: "character.bubble",
              note: Text(verbatim: languages.current.nameInApp)
            ) { LanguageView() }
            panel("Typing", symbol: "keyboard", note: Text("Autocorrect and vibration")) {
              TypingView()
            }
          }
          .fixedSize(horizontal: false, vertical: true)
          appearanceCard
          panel(
            "Help and privacy", symbol: "questionmark.circle",
            note: Text("Your audio is never sent anywhere.")
          ) { HelpView() }
          NavigationLink {
            AcknowledgementsView()
          } label: {
            Text("Acknowledgements")
              .font(.footnote.weight(.semibold))
              .foregroundStyle(Color(Palette.accent))
              .frame(maxWidth: .infinity, minHeight: 44)
              .contentShape(.rect)
          }
        }
        .padding(16)
      }
      .background(Wall())
      .foregroundStyle(Color(Palette.text))
      .navigationTitle("Settings")
      .toolbarTitleDisplayMode(.inlineLarge)
      .announcing(appearanceProblem)
    }
    .task {
      appearance = appearanceStore?.read().preference ?? .system
      await languages.refresh()
    }
  }

  /// The largest of them, with a picture of where the button is.
  private var anywhere: some View {
    NavigationLink {
      AnywhereView()
    } label: {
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
    @ViewBuilder destination: @escaping () -> some View
  ) -> some View {
    NavigationLink {
      WhenOpened(page: destination)
    } label: {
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
          get: { appearance },
          set: { saveAppearance($0) }
        )
      ) {
        Text("System").tag(AppearancePreference.system)
        Text("Light").tag(AppearancePreference.light)
        Text("Dark").tag(AppearancePreference.dark)
      }
      .pickerStyle(.segmented)
      .accessibilityIdentifier("Appearance")
      if let appearanceProblem {
        Text(appearanceProblem)
          .font(.footnote)
          .foregroundStyle(Color(Palette.problem))
      }
    }
  }

  private func saveAppearance(_ next: AppearancePreference) {
    guard next != appearance else { return }
    do {
      guard let appearanceStore else { throw CocoaError(.fileNoSuchFile) }
      try appearanceStore.write(AppearanceSettings(preference: next))
      appearance = next
      appearanceProblem = nil
      Announcement.appearanceChanged.post()
    } catch {
      appearanceProblem = String(localized: "Could not save. Try again.")
    }
  }
}

/// Keep it: a page made along with its link can show choices that were saved before a change.
private struct WhenOpened<Page: View>: View {
  let page: () -> Page

  var body: some View { page() }
}

#Preview { SettingsView() }
