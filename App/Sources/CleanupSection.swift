import EnviousWisprCore
import SwiftUI

/// The "Clean up my words" switch. It is saved as it is flipped, and the next words written follow
/// it, in the app and in the keyboard.
struct CleanupSection: View {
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
      Toggle("Clean up my words", isOn: Binding(get: { settings.isOn }, set: { save($0) }))
        .tint(Color(Palette.on))
        .listRowSeparator(.hidden)
      Text(
        "Takes out um and uh, and writes numbers, times and money the usual way. Turn it off to keep your words as your iPhone heard them. Your dictionary still applies."
      )
      .font(.footnote)
      .foregroundStyle(Color(Palette.secondaryText))
      if let problem {
        Text(problem).foregroundStyle(Color(Palette.problem))
      }
    }
    .listRowBackground(Color(Palette.surface))
    .announcing(problem)
  }

  /// The switch stays where it was when the choice can't be saved.
  private func save(_ isOn: Bool) {
    var next = settings
    next.isOn = isOn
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
