import SwiftUI

/// The app after its first run: four pages, with iOS's own bar at the bottom.
struct AppTabs: View {
  enum Place: Hashable { case home, dictionary, polish, settings }

  @State private var place = Place.home
  private let incoming = IncomingAudioFile.shared

  var body: some View {
    TabView(selection: $place) {
      Tab("Home", systemImage: "house", value: Place.home) {
        HomeView { place = .polish }
      }
      Tab("Dictionary", systemImage: "character.book.closed", value: Place.dictionary) {
        NavigationStack { DictionaryView() }.dictationBar()
      }
      Tab("AI polish", systemImage: "sparkles", value: Place.polish) {
        NavigationStack { PolishView() }.dictationBar()
      }
      Tab("Settings", systemImage: "gearshape", value: Place.settings) {
        SettingsView { place = $0 }.dictationBar()
      }
    }
    .tint(Color(Palette.accent))
    .onAppear {
      incoming.setFirstRunFinished(true)
      if incoming.deliverableID != nil {
        place = .home
      }
    }
    .onChange(of: incoming.deliverableID) { _, deliverableID in
      if deliverableID != nil {
        place = .home
      }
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
