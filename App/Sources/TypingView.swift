import EnviousWisprCore
import SwiftUI

/// How the keyboard types. Each switch is saved as it is flipped, and the keyboard follows them
/// right away.
struct TypingView: View {
  @Environment(\.dynamicTypeSize) private var textSize
  private let store: TypingSettingsStore?
  @State private var settings: TypingSettings
  @State private var problem: String?
  @State private var practice = ""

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
      Section {
        PracticeField(text: $practice, prompt: "Type or speak here")
      } header: {
        Text("Try the keyboard").quiet()
      }
      .listRowBackground(Color(Palette.surface))
      Section {
        choice(
          "Autocorrect", \.autocorrect,
          note: "Fixes typos as you type. Suggestions and text replacements stay on."
        )
        choice(
          "Automatic capitals", \.automaticCapitals,
          note: "Capitals at the start of a sentence.")
        choice(
          "Double space period", \.doubleSpacePeriod,
          note: "Two quick spaces type a period.")
        choice(
          "Swipe typing", \.swipeTyping,
          note: "Slide your finger across letters to type a word.")
        choice(
          "Smart punctuation", \.smartPunctuation,
          note: "Turns straight quotes and double hyphens into smart ones.")
        choice(
          "Key vibration", \.keyVibration,
          note: "Haptic tap on each key. Needs Allow Full Access."
        )
      } footer: {
        Text("Applies right away to your keyboard.").quiet()
      }
      .listRowBackground(Color(Palette.surface))
    }
    .scrollContentBackground(.hidden)
    .contentMargins(.bottom, 16, for: .scrollContent)
    .background(Wall())
    .navigationTitle("Typing")
    .navigationBarTitleDisplayMode(.inline)
    .announcing(problem)
  }

  @ViewBuilder private func choice(
    _ title: LocalizedStringResource, _ key: WritableKeyPath<TypingSettings, Bool>,
    note: LocalizedStringKey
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
        words.accessibilityHidden(true)  // the switch says them
        toggle.labelsHidden()
      }
    } else {
      toggle
    }
  }

  /// A switch stays where it was when the choice can't be saved.
  private func save(_ isOn: Bool, to key: WritableKeyPath<TypingSettings, Bool>) {
    do {
      guard let store else { throw CocoaError(.fileNoSuchFile) }
      settings = try store.save(isOn, to: key)
      problem = nil
      Announcement.typingChanged.post()
    } catch {
      problem = String(localized: "Could not save. Try again.")
    }
  }
}

#Preview { NavigationStack { TypingView() } }
