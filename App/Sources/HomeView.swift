import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

/// The first page: what was dictated, day by day, the button that dictates, and at most one thing
/// that is still to be done.
struct HomeView: View {
  let openPolish: () -> Void

  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.dynamicTypeSize) private var textSize
  @State private var isKeyboardReady = KeyboardSetup.isDone
  @State private var path: [UUID] = []
  @State private var search = ""
  @State private var isDeletingAll = false
  /// The one whose row asks whether it should go.
  @State private var asking: UUID?
  @State private var couldNotDelete = false
  /// The one copied a moment ago.
  @State private var copied: UUID?
  private let past = PastDictations.app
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
        dictate
      }
      .background(Wall())
      .foregroundStyle(Color(Palette.text))
      .navigationTitle("EnviousWispr")
      .toolbarTitleDisplayMode(.inlineLarge)
      .toolbar { if past.all?.isEmpty == false { more } }
      .navigationDestination(for: UUID.self) { PastDictationView(id: $0, past: past) }
    }
    .closesForDictation($isDeletingAll)
    .closesForDictation($couldNotDelete)
    .alert("Not everything could be deleted", isPresented: $couldNotDelete) {
    } message: {
      Text("Your iPhone may be full. Free up some space, then try again.")
    }
    .task {
      for await _ in Announcement.keyboardIsReady.posts { refresh() }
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
    return List {
      if search.isEmpty { NextStep(isKeyboardReady: isKeyboardReady, openPolish: openPolish) }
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
      // Said on the empty page too, so that it is read before the first one.
      if search.isEmpty, past.all != nil {
        Text(
          "Your dictations are kept on this iPhone. If you back it up, the backup includes their text and your dictionary. EnviousWispr asks iOS to leave your recordings out."
        )
        .font(.footnote)
        .foregroundStyle(Color(Palette.secondaryText))
        .padding(.top, 8)
        .bareListRow()
      }
    }
    .listStyle(.plain)
    .environment(\.defaultMinListRowHeight, 1)
    .scrollContentBackground(.hidden)
    .overlay {
      if past.all != nil, !search.isEmpty, found.isEmpty {
        ContentUnavailableView.search(text: search)
      }
    }
  }

  private func row(_ item: DictationHistoryItem) -> some View {
    HStack(alignment: .top, spacing: 4) {
      Button {
        path.append(item.id)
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
            if item.status == .readyToInsert {
              Text("\(item.time), waiting in the keyboard")
            } else {
              Text(item.time)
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
      if item.isWritten {
        Button {
          UIPasteboard.general.string = item.displayText
          copied = item.id
          UIAccessibility.announce(String(localized: "Copied"))
        } label: {
          Image(systemName: copied == item.id ? "checkmark" : "doc.on.doc")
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
    .cardListRow()
    // No destructive role: that takes the row away before the question is answered.
    .swipeActions {
      Button("Delete", systemImage: "trash") { asking = item.id }.tint(.red)
    }
    .asksBeforeDeleting(
      Binding(get: { asking == item.id }, set: { if !$0 { asking = nil } })
    ) { delete([item.id]) }
  }

  /// Within reach of the thumb, whatever the page is scrolled to.
  private var dictate: some View {
    Button {
      Task { try? await AppDictation.shared.toggle() }
    } label: {
      Label("Dictate", systemImage: "mic.fill")
        .font(.title3.weight(.bold))
        .padding(.vertical, 5)
    }
    .buttonStyle(.main)
    // Or the microphone hears VoiceOver.
    .accessibilityAddTraits(.startsMediaSession)
    .accessibilityIdentifier("Dictate")
    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
  }

  private var more: some ToolbarContent {
    ToolbarItem(placement: .topBarTrailing) {
      Menu("More", systemImage: "ellipsis") {
        Button("Delete all", systemImage: "trash", role: .destructive) { isDeletingAll = true }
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
    isKeyboardReady = KeyboardSetup.isDone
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
