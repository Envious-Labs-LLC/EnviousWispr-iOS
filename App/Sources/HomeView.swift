import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI
import UniformTypeIdentifiers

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
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var isKeyboardReady = KeyboardSetup.isDone
  @State private var setupRefreshToken = 0
  @State private var path: [HomePlace] = []
  @State private var search = ""
  @State private var isSearching = false
  @State private var filter: DictationHistoryFilter = .all
  @State private var isDeletingAll = false
  @State private var isExportingHistory = false
  @State private var exportDocument: HistoryExportDocument?
  @State private var couldNotExport = false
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
          // Nothing to search or filter before the first one.
          if past.all?.isEmpty == false {
            VStack(spacing: 0) {
              filterBar
                .padding(.top, 4)
                .padding(.bottom, 6)
              list
            }
            .searchable(
              text: $search, isPresented: $isSearching,
              placement: .navigationBarDrawer(displayMode: .always),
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
        case .transcribeFile: TranscribeFileView(acceptsIncomingDelivery: true)
        }
      }
    }
    .onChange(of: IncomingAudioFile.shared.deliverableID, initial: true) { _, id in
      guard id != nil, path.last != .transcribeFile else { return }
      path.append(.transcribeFile)
    }
    .dictationBar(isOn: !path.isEmpty)
    .closesForDictation($isDeletingAll)
    .closesForDictation($couldNotDelete)
    .closesForDictation($couldNotExport)
    .alert("Not everything could be deleted", isPresented: $couldNotDelete) {
    } message: {
      Text("Your iPhone may be full. Free up some space, then try again.")
    }
    .alert("Could not export history", isPresented: $couldNotExport) {
    } message: {
      Text("Your iPhone may be full or the file could not be saved. Try again.")
    }
    .fileExporter(
      isPresented: $isExportingHistory,
      document: exportDocument,
      contentType: exportDocument?.contentType ?? .plainText,
      defaultFilename: "EnviousWispr-History"
    ) { result in
      exportDocument = nil
      if case .failure(let error) = result,
        (error as NSError).code != CocoaError.userCancelled.rawValue
      {
        couldNotExport = true
      }
    }
    .onChange(of: isExportingHistory) { _, isPresented in
      if !isPresented { exportDocument = nil }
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
      #if targetEnvironment(simulator)
        _ = Self.simulatorSeededHistoryOnce
      #endif
      refresh()
      Task { await past.refresh() }
    }
    // A search or filter would hide the words that are about to come.
    .onChange(of: dictation.page) { _, now in
      if now == .running { resetHistoryScope() }
    }
    .onChange(of: AppDictation.shared.session.isWriting) { _, isWriting in
      if !isWriting { Task { await past.refresh() } }
    }
    .onChange(of: past.all?.isEmpty) { _, isEmpty in
      if isEmpty == true { resetHistoryScope() }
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

  private var visibleItems: [DictationHistoryItem] {
    DictationHistoryFilter.filter(past.all ?? [], by: filter, query: search)
  }

  private var list: some View {
    let found = visibleItems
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

  private static let filterOptions: [DictationHistoryFilter] = [
    .all, .app, .keyboard, .needsAttention,
  ]

  @ViewBuilder private var filterBar: some View {
    if textSize.isAccessibilitySize {
      Wrap(spacing: 8) {
        filterPills
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 16)
      .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    } else {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          filterPills
        }
      }
      .contentMargins(.horizontal, 16, for: .scrollContent)
    }
  }

  private var filterPills: some View {
    ForEach(Self.filterOptions, id: \.self) { option in
      let isSelected = filter == option
      Button {
        filter = option
      } label: {
        Text(option.title)
          .font(.subheadline.weight(.semibold))
          .lineLimit(textSize.isAccessibilitySize ? nil : 1)
          .multilineTextAlignment(.center)
          .foregroundStyle(Color(isSelected ? Palette.onButton : Palette.text))
          .padding(.horizontal, 14)
          .frame(minWidth: 44, minHeight: 44)
          .background(
            Color(isSelected ? Palette.button : Palette.surface),
            in: .capsule
          )
          .overlay {
            if !isSelected {
              Capsule().strokeBorder(
                Color(contrast == .increased ? Palette.secondaryText : Palette.line))
            }
          }
          .contentShape(.capsule)
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("historyFilter.\(option.rawValue)")
      .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
  }

  private var emptyFilterMessage: LocalizedStringKey {
    if !search.isEmpty {
      return "Try another search or show all dictations."
    }
    switch filter {
    case .all:
      return "Nothing matches right now."
    case .app:
      return "Nothing dictated in the app yet."
    case .keyboard:
      return "Nothing dictated with the keyboard yet."
    case .needsAttention:
      return "Every dictation is already turned into text."
    }
  }

  private func rows(of found: [DictationHistoryItem]) -> some View {
    List {
      if filter == .all, search.isEmpty, !hasTrouble {
        NextStep(
          isKeyboardReady: isKeyboardReady, refreshToken: setupRefreshToken,
          deliveredItems: deliveredItems, openPolish: openPolish)
      }
      if past.all?.isEmpty == true {
        FirstWords(isKeyboardReady: isKeyboardReady)
      } else if past.all != nil, found.isEmpty {
        if filter != .all {
          VStack(spacing: 12) {
            if !textSize.isAccessibilitySize {
              Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(Color(Palette.accent))
                .frame(width: 56, height: 56)
                .background(Color(Palette.tint), in: .circle)
                .accessibilityHidden(true)
            }
            Text("No matching dictations")
              .font(.headline)
              .accessibilityAddTraits(.isHeader)
            if !textSize.isAccessibilitySize {
              Text(emptyFilterMessage)
                .font(.subheadline)
                .foregroundStyle(Color(Palette.secondaryText))
            }
            Button("Show all") {
              resetHistoryScope()
            }
            .buttonStyle(.main)
            .accessibilityIdentifier("show all dictations")
          }
          .multilineTextAlignment(.center)
          .frame(maxWidth: .infinity)
          .padding(.vertical, textSize.isAccessibilitySize ? 0 : 8)
          .dynamicTypeSize(...DynamicTypeSize.accessibility1)
          .cardListRow()
        } else if !search.isEmpty {
          ContentUnavailableView.search(text: search)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .bareListRow()
        }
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
          if visibleItems.isEmpty {
            Button("Export history", systemImage: "square.and.arrow.up") {}
              .disabled(true)
          } else {
            Menu("Export history", systemImage: "square.and.arrow.up") {
              Button("Markdown (.md)", systemImage: "doc.richtext") {
                exportHistory(format: .markdown)
              }
              Button("Plain text (.txt)", systemImage: "doc.plaintext") {
                exportHistory(format: .plainText)
              }
              Divider()
              Button("Copy all", systemImage: "doc.on.doc") {
                copyVisibleHistory()
              }
            }
          }
          Divider()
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

  private func resetHistoryScope() {
    search = ""
    isSearching = false
    filter = .all
  }

  private func exportHistory(format: HistoryExportFormat) {
    guard let data = HistoryExporter.export(visibleItems, format: format) else { return }
    exportDocument = HistoryExportDocument(data: data, format: format)
    isExportingHistory = true
  }

  private func copyVisibleHistory() {
    guard let markdown = HistoryExporter.exportText(visibleItems, format: .markdown) else { return }
    UIPasteboard.general.string = markdown
    UIAccessibility.announce(String(localized: "Copied"))
  }

  #if targetEnvironment(simulator)
    private static let simulatorSeededHistoryOnce: Void = {
      guard UserDefaults.standard.bool(forKey: "simulatorSeedFilterHistory") else { return }
      guard let store = DictationStore(appGroup: appGroup) else { return }
      guard (try? store.allRecords())?.contains(where: { $0.owner.instanceID == "sim-kb" }) != true
      else { return }
      let kbOwner = DictationOwner(kind: .keyboard, instanceID: "sim-kb")
      if let claim = try? store.begin(owner: kbOwner, language: "en-US") {
        try? store.finishCapture(claim: claim)
        try? store.saveText(
          raw: "keyboard raw cafe notes",
          final: "From keyboard: meeting notes.",
          claim: claim
        )
        try? store.finishDelivery(claim: claim)
      }
    }()
  #endif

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

private struct HistoryExportDocument: FileDocument {
  static var readableContentTypes: [UTType] { [markdownType, .plainText] }
  static let markdownType = UTType(filenameExtension: "md") ?? .plainText

  let data: Data
  let contentType: UTType

  init(data: Data, format: HistoryExportFormat) {
    self.data = data
    self.contentType = format == .markdown ? Self.markdownType : .plainText
  }

  init(configuration: ReadConfiguration) throws {
    self.data = configuration.file.regularFileContents ?? Data()
    self.contentType = configuration.contentType
  }

  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}

extension DictationHistoryFilter {
  fileprivate var title: LocalizedStringKey {
    switch self {
    case .all: "All"
    case .keyboard: "Keyboard"
    case .app: "App"
    case .needsAttention: "Needs attention"
    }
  }
}

#Preview { HomeView {} }
