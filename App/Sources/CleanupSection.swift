import EnviousWisprCore
import SwiftUI

/// The cleanup switches. Each choice is saved as it is flipped, and the next words written follow
/// it, in the app and in the keyboard.
struct CleanupSection: View {
  @Environment(\.dynamicTypeSize) private var textSize
  private let store: CleanupSettingsStore?
  @State private var settings: CleanupSettings
  @State private var problem: String?

  init() {
    let store = CleanupSettingsStore(appGroup: appGroup)
    self.store = store
    _settings = State(initialValue: store?.read() ?? CleanupSettings())
  }

  var body: some View {
    Section {
      choice(
        "Clean up my words",
        to: \.isOn,
        note: "Removes um and uh, and tidies numbers."
      )
      if settings.isOn {
        choice(
          "Say punctuation",
          to: \.spokenPunctuation,
          note: "Turns spoken punctuation like comma into marks."
        )
        choice(
          "Casual mode",
          to: \.casualMode,
          note: "Leaves off the final period."
        )
        choice(
          "Spoken emoji",
          to: \.spokenEmoji,
          note: "Turns spoken phrases like thumbs up emoji into emoji."
        )
      }
      if let problem {
        Text(problem).foregroundStyle(Color(Palette.problem))
      }
    }
    .listRowBackground(Color(Palette.surface))
    .announcing(problem)
  }

  @ViewBuilder private func choice(
    _ title: LocalizedStringResource,
    to key: WritableKeyPath<CleanupSettings, Bool>,
    note: LocalizedStringKey
  ) -> some View {
    let isOn = Binding(get: { settings[keyPath: key] }, set: { save($0, to: key) })
    if textSize.isAccessibilitySize {
      let words = VStack(alignment: .leading, spacing: 3) {
        Text(title).foregroundStyle(Color(Palette.text))
        Text(note).font(.footnote).foregroundStyle(Color(Palette.secondaryText))
      }
      .padding(.vertical, 4)
      VStack(alignment: .leading, spacing: 8) {
        words.accessibilityHidden(true)
        Toggle(isOn: isOn) { words }
          .tint(Color(Palette.on))
          .labelsHidden()
          .accessibilityIdentifier(title.key)
      }
    } else {
      VStack(alignment: .leading, spacing: 4) {
        Toggle(title, isOn: isOn)
          .tint(Color(Palette.on))
          .accessibilityIdentifier(title.key)
        Text(note)
          .font(.footnote)
          .foregroundStyle(Color(Palette.secondaryText))
      }
    }
  }

  /// The switch stays where it was when the choice can't be saved.
  private func save(_ isOn: Bool, to key: WritableKeyPath<CleanupSettings, Bool>) {
    do {
      guard let store else { throw CocoaError(.fileNoSuchFile) }
      settings = try store.save(isOn, to: key)
      problem = nil
    } catch {
      problem = String(localized: "Could not save. Try again.")
    }
  }
}
