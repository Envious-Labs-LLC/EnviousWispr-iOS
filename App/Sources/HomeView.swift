import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

/// A page that opens over the first one.
enum HomePlace: Hashable {
  case dictation(UUID)
  case languages
  case transcribeFile
}

/// The first page: what was dictated, day by day, the button that dictates, and at most one thing
/// that is still to be done.
struct HomeView: View {
  let openPolish: () -> Void

  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.dynamicTypeSize) private var textSize
  @State private var isKeyboardReady = KeyboardSetup.isDone
  @State private var setupRefreshToken = 0
  @State private var path: [HomePlace] = []
  @State private var search = ""
  @State private var isDeletingAll = false
  /// The one whose row asks whether it should go.
  @State private var asking: UUID?
  @State private var couldNotDelete = false
  /// The one copied a moment ago.
  @State private var copied: UUID?
  private let past = PastDictations.app
  private let dictation = AppDictation.shared
  private let languages = LanguageList.app

  var body: some View {
    NavigationStack(path: $path) {
      VStack(spacing: 0) {
        Group {
          // Nothing to search before the first one.
          if past.all?.isEmpty == false {
            list.searchable(
              text: $search, placement: .navigationBarDrawer(displayMode: .always),
              prompt: "Search your history")
          } else {
            list
          }
        }
        // The words fade out above Dictate, and none show behind it or the tabs.
        .mask {
          VStack(spacing: 0) {
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
              .frame(height: 24)
          }
          .ignoresSafeArea(edges: .top)
        }
        // Within reach of the thumb, whatever the page is scrolled to.
        DictationBar(isHome: true)
      }
      .background(Wall())
      .foregroundStyle(Color(Palette.text))
      .navigationTitle("EnviousWispr")
      .toolbarTitleDisplayMode(.inlineLarge)
      .toolbar { more }
      .navigationDestination(for: HomePlace.self) { place in
        switch place {
        case .dictation(let id): PastDictationView(id: id, past: past)
        case .languages: LanguageView()
        case .transcribeFile: TranscribeFileView()
        }
      }
    }
    .dictationBar(isOn: !path.isEmpty)
    .closesForDictation($isDeletingAll)
    .closesForDictation($couldNotDelete)
    .alert("Not everything could be deleted", isPresented: $couldNotDelete) {
    } message: {
      Text("Your iPhone may be full. Free up some space, then try again.")
    }
    .task {
      for await _ in Announcement.keyboardChanged.posts { refresh() }
    }
    .task { await languages.refresh() }
    // The keyboard adds to the history while the app is away, and on the app's own pages.
    .task(id: scenePhase) {
      if scenePhase == .active { await past.refresh() }
    }
    .onAppear {
      refresh()
      Task { await past.refresh() }
    }
    // A search would hide the words that are about to come.
    .onChange(of: dictation.page) { _, now in
      if now == .running { search = "" }
    }
    .onChange(of: AppDictation.shared.session.isWriting) { _, isWriting in
      if !isWriting { Task { await past.refresh() } }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active {
        refresh()
        // Apple may have finished a download meanwhile, or thrown the files away.
        Task { await languages.refresh() }
      }
    }
    .task(id: copied) {
      guard copied != nil else { return }
      try? await Task.sleep(for: .seconds(2))
      if !Task.isCancelled { copied = nil }
    }
  }

  private var list: some View {
    let found = past.matching(search)
    return ScrollViewReader { reader in
      rows(of: found)
        // The new words slide in at the top, and the page goes there to show them.
        .animation(.snappy, value: found.first?.id)
        .onChange(of: past.all?.first(where: isNew)?.id) { _, new in
          if let new { withAnimation { reader.scrollTo(new, anchor: .center) } }
        }
    }
  }

  /// Dictated a moment ago, here in the app.
  private func isNew(_ item: DictationHistoryItem) -> Bool {
    guard case .words(let said) = dictation.page else { return false }
    return item.id == past.all?.first?.id && item.displayText == said
  }

  /// The bar already says what is missing, and offers it.
  private var hasTrouble: Bool {
    if case .failed = dictation.page { true } else { false }
  }

  /// Nil until `past.refresh()` has finished reading history.
  private var deliveredItems: [DictationHistoryItem]? {
    past.all?.filter { $0.status == .delivered }
  }

  private func rows(of found: [DictationHistoryItem]) -> some View {
    List {
      if search.isEmpty, !hasTrouble {
        NextStep(
          isKeyboardReady: isKeyboardReady, refreshToken: setupRefreshToken,
          deliveredItems: deliveredItems, openPolish: openPolish)
      }
      if past.all?.isEmpty == true {
        FirstWords(isKeyboardReady: isKeyboardReady)
      }
      ForEach(days(of: found), id: \.first?.id) { day in
        if let date = day.first?.record.createdAt {
          Text(Self.day.string(from: date))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color(Palette.secondaryText))
            .accessibilityAddTraits(.isHeader)
            .bareListRow()
        }
        ForEach(day) { row($0) }
      }
    }
    .listStyle(.plain)
    .environment(\.defaultMinListRowHeight, 1)
    .scrollContentBackground(.hidden)
    .contentMargins(.bottom, 20, for: .scrollContent)
    .overlay {
      if past.all != nil, !search.isEmpty, found.isEmpty {
        ContentUnavailableView.search(text: search)
      }
    }
  }

  private func row(_ item: DictationHistoryItem) -> some View {
    HStack(alignment: .top, spacing: 4) {
      Button {
        path.append(.dictation(item.id))
      } label: {
        VStack(alignment: .leading, spacing: 6) {
          if item.isWritten {
            Text(verbatim: item.displayText)
              .lineLimit(textSize.isAccessibilitySize ? 4 : 3)
          } else {
            Label("Not turned into text yet", systemImage: "arrow.clockwise")
              .foregroundStyle(Color(Palette.accent))
          }
          Group {
            if isNew(item), let place = dictation.place {
              Text(place)
                .fontWeight(.semibold)
                .foregroundStyle(Color(Palette.accent))
                .accessibilityIdentifier("dictation status")
            } else if item.status == .readyToInsert, !isNew(item) {
              Text("\(item.time), waiting in the keyboard")
            } else {
              Text(item.time)
            }
            if isNew(item), let remark = dictation.remark {
              Text(remark).accessibilityIdentifier("dictation remark")
            }
          }
          .font(.footnote)
          .foregroundStyle(Color(Palette.secondaryText))
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
      }
      .buttonStyle(.borderless)
      .foregroundStyle(Color(Palette.text))
      .accessibilityIdentifier("dictation")
      if item.isWritten {
        Button {
          UIPasteboard.general.string = item.displayText
          copied = item.id
          UIAccessibility.announce(String(localized: "Copied"))
        } label: {
          Image(systemName: copied == item.id || isNew(item) ? "checkmark" : "doc.on.doc")
            .frame(width: 44, height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Color(Palette.accent))
        .accessibilityLabel("Copy")
        // The button's own room is the panel's edge.
        .padding(.trailing, -12)
        .padding(.top, -10)
      }
    }
    .cardListRow(isNew: isNew(item))
    // No destructive role: that takes the row away before the question is answered.
    .swipeActions {
      Button("Delete", systemImage: "trash") { asking = item.id }.tint(.red)
    }
    .asksBeforeDeleting(
      Binding(get: { asking == item.id }, set: { if !$0 { asking = nil } })
    ) { delete([item.id]) }
  }

  private var more: some ToolbarContent {
    ToolbarItem(placement: .topBarTrailing) {
      Menu("More", systemImage: "ellipsis") {
        Button("Transcribe a file", systemImage: "waveform") {
          path.append(.transcribeFile)
        }
        if past.all?.isEmpty == false {
          Button("Delete all", systemImage: "trash", role: .destructive) { isDeletingAll = true }
        }
      }
      .confirmationDialog(
        "Delete everything you dictated from this iPhone?", isPresented: $isDeletingAll,
        titleVisibility: .visible
      ) {
        Button("Delete all", role: .destructive) { delete(past.all?.map(\.id) ?? []) }
      }
    }
  }

  private static let day = {
    let format = DateFormatter()
    format.dateStyle = .long
    format.doesRelativeDateFormatting = true
    return format
  }()

  private func days(of items: [DictationHistoryItem]) -> [[DictationHistoryItem]] {
    items.reduce(into: []) { days, item in
      if let last = days.last?.last,
        Calendar.current.isDate(last.record.createdAt, inSameDayAs: item.record.createdAt)
      {
        days[days.count - 1].append(item)
      } else {
        days.append([item])
      }
    }
  }

  private func delete(_ ids: [UUID]) {
    Task { couldNotDelete = await !past.delete(ids) }
  }

  private func refresh() {
    #if targetEnvironment(simulator)
      if let ready = UserDefaults.standard.string(forKey: "simulatorKeyboardReady") {
        if (ready as NSString).boolValue {
          KeyboardSetup.markDone()
        } else {
          KeyboardSetup.clear()
        }
      }
    #endif
    isKeyboardReady = KeyboardSetup.isDone
    setupRefreshToken += 1
  }
}

/// The first page before the first dictation: where the words will be, and how to talk elsewhere.
private struct FirstWords: View {
  let isKeyboardReady: Bool
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    VStack(spacing: 10) {
      if !textSize.isAccessibilitySize {
        Image(systemName: "waveform")
          .font(.system(size: 30, weight: .semibold))
          .foregroundStyle(Color(Palette.accent))
          .frame(width: 68, height: 68)
          .background(Color(Palette.tint), in: .circle)
          .accessibilityHidden(true)
          .padding(.bottom, 4)
      }
      Text("Nothing dictated yet")
        .font(.headline(22, like: .title2))
        .accessibilityAddTraits(.isHeader)
      Text("Tap Dictate and talk. Your words land here, ready to copy.")
        .foregroundStyle(Color(Palette.secondaryText))
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity)
    .padding(.vertical, 12)
    .cardListRow()
    if isKeyboardReady {
      VStack(alignment: .leading, spacing: 14) {
        Text("In your other apps").font(.headline).accessibilityAddTraits(.isHeader)
        step("globe", "Hold the globe key")
        step("keyboard", "Choose EnviousWispr")
        step("mic.fill", "Tap the microphone")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .cardListRow()
    }
  }

  private func step(_ symbol: String, _ words: LocalizedStringKey) -> some View {
    HStack(spacing: CardSymbol.gap) {
      if !textSize.isAccessibilitySize { CardSymbol(name: symbol) }
      Text(words)
    }
    .accessibilityElement(children: .combine)
  }
}

#Preview { HomeView {} }
