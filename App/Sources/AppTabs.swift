import EnviousWisprDictation
import SwiftUI

/// The app after its first run: four pages, with iOS's own bar at the bottom.
struct AppTabs: View {
  enum Place: Hashable { case home, dictionary, polish, settings }

  /// The note that a tap on the widget asks for. Nil once it is on screen.
  @Binding var wantedNote: UUID?

  @State private var place = Place.home
  /// What lies over the first page.
  @State private var home: [HomePlace] = []

  var body: some View {
    TabView(selection: $place) {
      Tab("Home", systemImage: "house", value: Place.home) {
        HomeView(path: $home) { place = .polish }
      }
      Tab("Dictionary", systemImage: "character.book.closed", value: Place.dictionary) {
        NavigationStack { DictionaryView() }.dictationBar()
      }
      Tab("AI polish", systemImage: "sparkles", value: Place.polish) {
        NavigationStack { PolishView() }.dictationBar()
      }
      Tab("Settings", systemImage: "gearshape", value: Place.settings) {
        SettingsView().dictationBar()
      }
    }
    .tint(Color(Palette.accent))
    .task(id: wantedNote) {
      guard let id = wantedNote else { return }
      place = .home
      let past = PastDictations.app
      await past.refresh()
      guard !Task.isCancelled else { return }
      // One that was deleted meanwhile has no page.
      home = past.all?.contains { $0.id == id } == true ? [.dictation(id)] : []
      wantedNote = nil
    }
  }

  /// The pages' large titles in our own letters. They grow with the text size, up to what still
  /// fits across the smallest iPhone.
  static func setTitleLetters() {
    guard let letters = UIFont(name: "PlusJakartaSans-Bold", size: 32) else { return }
    UINavigationBar.appearance().largeTitleTextAttributes = [
      .font: UIFontMetrics(forTextStyle: .largeTitle)
        .scaledFont(for: letters, maximumPointSize: 40),
      .foregroundColor: Palette.text,
    ]
  }
}
