import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

/// The switches on the app's AI polish page for cleanup, spoken emoji, spoken punctuation, and
/// Casual mode. Each choice is saved as it is flipped, and the next words written follow it, in the
/// app and in the keyboard.
struct CleanupSection: View {
  @Environment(\.dynamicTypeSize) private var textSize
  private let store: CleanupSettingsStore?
  private let languages = LanguageList.app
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
        "Clean up my words", \.isOn,
        note: String(
          localized:
            "Takes out um and uh, and writes numbers, times and money the usual way. Turn it off to keep your words as your iPhone heard them. Your dictionary still applies."
        )
      )
      choice(
        "Spoken emoji", \.spokenEmoji,
        note: String(
          localized:
            "Turns phrases like \"thumbs up emoji\" into 👍. Ordinary words never become emoji."
        )
      )
      choice("Spoken punctuation", \.spokenPunctuation, note: spokenPunctuationNote)
      choice(
        "Casual mode", \.casualMode,
        note: String(
          localized:
            "Leaves off the period at the end. Question marks and exclamation marks stay."
        )
      )
      if let problem {
        Text(problem).foregroundStyle(Color(Palette.problem))
      }
    }
    .listRowBackground(Color(Palette.surface))
    .onAppear { settings = store?.read() ?? CleanupSettings() }
    .announcing(problem)
  }

  private var spokenPunctuationNote: String {
    let base = String(
      localized: "Say \"comma\" or \"new line\" to type it. \"Slash\" always works.")
    guard let code = languages.current.language.languageCode?.identifier.lowercased(),
      let startWord = TextCleanup.defaultSpokenPunctuationStartWord(for: code)
    else { return base }
    let languageName =
      Locale.current.localizedString(forLanguageCode: code) ?? languages.current.nameInApp
    let line = String(localized: "In \(languageName), say \"\(startWord)\" before each mark.")
    return base + "\n" + line
  }

  @ViewBuilder private func choice(
    _ title: LocalizedStringResource, _ key: WritableKeyPath<CleanupSettings, Bool>,
    note: String
  ) -> some View {
    let words = VStack(alignment: .leading, spacing: 3) {
      Text(title).foregroundStyle(Color(Palette.text))
      Text(note).font(.footnote).foregroundStyle(Color(Palette.secondaryText))
    }
    .padding(.vertical, 4)
    let isOn = Binding(get: { settings[keyPath: key] }, set: { save($0, to: key) })
    let toggle = Toggle(isOn: isOn) { words }
      .tint(Color(Palette.on))
      .accessibilityIdentifier(title.key)
    // Beside the switch, the largest text breaks a word in two, so the switch goes below.
    if textSize.isAccessibilitySize {
      VStack(alignment: .leading, spacing: 8) {
        words.accessibilityHidden(true)
        toggle.labelsHidden()
      }
    } else {
      toggle
    }
  }

  /// A switch stays where it was when the choice can't be saved.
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
