import EnviousWisprDictation
import SwiftUI

/// The first page: how to talk in any app, what was said last, and how it works.
struct HomeView: View {
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.dynamicTypeSize) private var textSize
  @AppStorage(FirstRun.key) private var firstRun = FirstRun.finished
  @State private var isKeyboardReady = KeyboardSetup.isDone
  private let languages = LanguageList.app
  /// Who polishes the next dictation, by name. Read as this page comes back and as EG-1 takes
  /// over: nothing else tells of what another page saved.
  @State private var polisher: String?

  var body: some View {
    NavigationStack {
      content
        .background(Wall())
        .foregroundStyle(Color(Palette.text))
        .navigationTitle("EnviousWispr")
        .navigationBarTitleDisplayMode(.inline)
    }
    .tint(Color(Palette.accent))
    .task {
      for await _ in Announcement.keyboardChanged.posts { refresh() }
    }
    .task { await languages.refresh() }
    // The keyboard adds to the history while the app is away.
    .task(id: scenePhase) {
      if scenePhase == .active { await PastDictations.app.refresh() }
    }
    .onChange(of: AppDictation.shared.session.isWriting) { _, isWriting in
      if !isWriting { Task { await PastDictations.app.refresh() } }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active {
        refresh()
        // Apple may have finished a download meanwhile, or thrown the files away.
        Task { await languages.refresh() }
      }
    }
  }

  private var content: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        top
        if !isKeyboardReady { keyboardCard }
        EG1SetupCard()
        if languages.need != .nothing { LanguageStep() }
        // Until then the history is a row below.
        if PastDictations.app.all?.isEmpty == false { RecentCard() }
        pages
      }
      .padding(16)
    }
  }

  private var top: some View {
    VStack(spacing: 0) {
      GlowingLips().frame(width: textSize.isAccessibilitySize ? 130 : 200)
      Text("Speak anywhere you can type.")
        .font(.headline(23, like: .title2))
        .accessibilityAddTraits(.isHeader)
        .padding(.top, 22)
      if isKeyboardReady {
        Text("In any app, hold the globe key, choose EnviousWispr and tap the microphone.")
          .foregroundStyle(Color(Palette.secondaryText))
          .padding(.top, 8)
      }
      Button("Dictate", systemImage: "mic.fill") {
        Task { try? await AppDictation.shared.toggle() }
      }
      .buttonStyle(.main)
      // Or the microphone hears VoiceOver.
      .accessibilityAddTraits(.startsMediaSession)
      .padding(.top, 18)
      Group {
        if isKeyboardReady {
          Text("Or talk here, then paste your words anywhere.")
        } else {
          Text("Talk here, then paste your words anywhere.")
        }
      }
      .font(.footnote)
      .foregroundStyle(Color(Palette.secondaryText))
      .padding(.top, 10)
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity)
    .padding(.horizontal, 8)
    .padding(.vertical, 10)
  }

  /// For someone who said "Not now": the way back to the keyboard page.
  private var keyboardCard: some View {
    Card {
      Text("Speak in your other apps").font(.headline).accessibilityAddTraits(.isHeader)
      Text("Turn on the EnviousWispr keyboard to talk instead of type.")
        .font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
      Button("Turn on the keyboard") { firstRun = .pending }
        .buttonStyle(.second)
        .padding(.top, 6)
    }
  }

  private var pages: some View {
    Card(spacing: 0) {
      if PastDictations.app.all?.isEmpty != false {
        page("History", symbol: "clock.arrow.circlepath") { HistoryView() }
        CardLine()
      }
      page(
        "Cleanup and AI polish", symbol: "sparkles",
        value: polisher.map { Text(verbatim: $0) } ?? Text("Off")
      ) { PolishView() }
      CardLine()
      page(
        "Speech language", symbol: "character.bubble",
        value: Text(verbatim: languages.current.nameInApp)
      ) { LanguageView() }
      CardLine()
      page("Dictionary", symbol: "character.book.closed") { DictionaryView() }
      CardLine()
      page("Typing", symbol: "keyboard") { TypingView() }
      CardLine()
      page("Help and privacy", symbol: "questionmark.circle") { HelpView() }
    }
    .onAppear {
      readPolisher()
      // Our keyboard adds to the history on the app's own pages too.
      if PastDictations.app.all != nil { Task { await PastDictations.app.refresh() } }
    }
    .onChange(of: OnDevicePolish.choice.choice) { readPolisher() }
  }

  /// EG-1 once it is on, else the company that has a key, a model and a yes.
  private func readPolisher() {
    let settings = PolishSettings(appGroup: appGroup)
    polisher = settings?.onDevice == .on ? "EG-1" : settings?.chosenModel?.provider.name
  }

  private func page(
    _ title: LocalizedStringResource, symbol: String, value: Text? = nil,
    @ViewBuilder destination: @escaping () -> some View
  ) -> some View {
    NavigationLink {
      WhenOpened(page: destination)
    } label: {
      CardRow(symbol: symbol, title: Text(title), value: value)
    }
    .accessibilityIdentifier(title.key)
  }

  private func refresh() {
    isKeyboardReady = KeyboardSetup.isDone
  }
}

/// Keep it: a page made along with its link can show choices that were saved before a change.
private struct WhenOpened<Page: View>: View {
  let page: () -> Page

  var body: some View { page() }
}
