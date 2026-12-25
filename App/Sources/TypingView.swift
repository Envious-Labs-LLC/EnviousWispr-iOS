import EnviousWisprCore
import SwiftUI

/// How the keyboard types. Each switch is saved as it is flipped, and the keyboard follows them the
/// next time it opens.
struct TypingView: View {
  private let store: TypingSettingsStore?
  @State private var settings: TypingSettings
  @State private var problem: String?

  init() {
    let store = TypingSettingsStore(appGroup: appGroup)
    self.store = store
    _settings = State(initialValue: store?.read() ?? TypingSettings())
  }

  var body: some View {
    Form {
      if let problem {
        Text(problem).foregroundStyle(Color(Palette.problem))
          .listRowBackground(Color(Palette.surface))
      }
      choice(
        "Autocorrect", \.autocorrect,
        note:
          "Fixes mistakes as you type. When off, suggestions still show and your text replacements still work."
      )
      choice(
        "Automatic capitals", \.automaticCapitals,
        note: "Capitals at the start of a sentence.")
      choice(
        "Double space period", \.doubleSpacePeriod,
        note: "Two quick spaces type a period.")
      choice(
        "Key vibration", \.keyVibration,
        note: "iOS allows vibration only with Allow Full Access.")
      Text("The keyboard follows these the next time it opens.")
        .foregroundStyle(Color(Palette.secondaryText))
        .listRowBackground(Color.clear)
    }
    .scrollContentBackground(.hidden)
    .background(Color(Palette.background))
    .navigationTitle("Typing")
    .navigationBarTitleDisplayMode(.inline)
    .announcing(problem)
  }

  private func choice(
    _ title: LocalizedStringKey, _ key: WritableKeyPath<TypingSettings, Bool>,
    note: LocalizedStringKey
  ) -> some View {
    Section {
      Toggle(
        title,
        isOn: Binding(get: { settings[keyPath: key] }, set: { save($0, to: key) }))
    } footer: {
      Text(note).quiet()
    }
    .listRowBackground(Color(Palette.surface))
  }

  /// A switch stays where it was when the choice can't be saved.
  private func save(_ isOn: Bool, to key: WritableKeyPath<TypingSettings, Bool>) {
    var next = settings
    next[keyPath: key] = isOn
    do {
      guard let store else { throw CocoaError(.fileNoSuchFile) }
      try store.write(next)
      settings = next
      problem = nil
    } catch {
      problem = String(localized: "Could not save. Try again.")
    }
  }
}

#Preview { NavigationStack { TypingView() } }
