import EnviousWisprCore
import SwiftUI
import UniformTypeIdentifiers

/// The person's snippets, each drawn as what they say and what they get.
struct SnippetsList: View {
  @State private var store = OwnSnippetList()
  /// The words a new snippet begins with, while its page is open.
  @State private var adding: NewSnippet?
  @State private var isChangingKeyword = false
  @State private var isImportingFile = false
  @State private var isPasting = false
  @State private var isExportingFile = false
  @State private var exportFile: SnippetsExportFile?
  @State private var fileImportCandidate: PendingFileImport?
  @State private var fileImportTask: Task<Void, Never>?
  @State private var problem: String?
  @Environment(\.dynamicTypeSize) private var textSize

  private struct NewSnippet: Identifiable {
    let trigger: String
    var id: String { trigger }
  }

  private struct PendingFileImport: Identifiable, Sendable {
    let id = UUID()
    let fileName: String
    let parsed: SnippetTransferParseResult
  }

  var body: some View {
    VStack(spacing: 0) {
      if let problem, !store.isBlocked {
        Text(problem)
          .foregroundStyle(Color(Palette.problem))
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 20)
          .padding(.vertical, 8)
      }
      list
    }
    .onChange(of: store.snippets) { problem = nil }
    .onAppear { store.reload(seedIfMissing: true) }
    .onDisappear {
      exportFile = nil
      fileImportTask?.cancel()
      fileImportTask = nil
    }
    .toolbar {
      if !store.isBlocked {
        ToolbarItemGroup(placement: .topBarTrailing) {
          Menu("Import or export", systemImage: "square.and.arrow.up.on.square") {
            Button("Import file", systemImage: "doc") { isImportingFile = true }
            Button("Paste snippets", systemImage: "doc.on.clipboard") { isPasting = true }
            Button("Export snippets", systemImage: "square.and.arrow.up") { prepareExport() }
              .disabled(store.snippets.isEmpty)
          }
          Button("Add snippet", systemImage: "plus") { adding = NewSnippet(trigger: "") }
        }
      }
    }
    .sheet(item: $adding) { new in
      ClosableSheet { SnippetEditView(store: store, snippet: nil, trigger: new.trigger) }
        .dictationBar()
    }
    .sheet(isPresented: $isChangingKeyword) {
      ClosableSheet { SnippetKeywordView(store: store) }
        .dictationBar()
        .presentationDetents([.medium, .large])
    }
    .sheet(isPresented: $isPasting) {
      ClosableSheet { PasteSnippetsView(store: store) }
        .dictationBar()
    }
    .sheet(item: $fileImportCandidate) { pending in
      ClosableSheet {
        FileImportPreviewView(
          store: store,
          fileName: pending.fileName,
          parsed: pending.parsed
        )
      }
      .dictationBar()
    }
    .fileImporter(
      isPresented: $isImportingFile,
      allowedContentTypes: [.json, .commaSeparatedText, .plainText],
      allowsMultipleSelection: false
    ) { result in
      handlePickedFile(result)
    }
    .fileExporter(
      isPresented: $isExportingFile,
      document: exportFile,
      contentType: .json,
      defaultFilename: "EnviousWispr Snippets"
    ) { result in
      exportFile = nil
      if case .failure = result {
        let message = String(localized: "Your snippets could not be exported. Try again.")
        problem = message
        UIAccessibility.announce(message)
      }
    }
  }

  private var list: some View {
    List {
      switch store.readIssue {
      case .corrupted:
        corruptedRecovery
      case .newerVersion(let version):
        newerVersionNotice(version)
      case nil:
        ForEach(store.snippets) { snippet in
          ZStack {
            // The whole card opens it, without the arrow of a plain row.
            NavigationLink {
              SnippetEditView(store: store, snippet: snippet)
            } label: {
              EmptyView()
            }
            .opacity(0)
            SnippetCard(keyword: store.keyword, snippet: snippet)
          }
          .cardListRow()
        }
        .onDelete { offsets in
          problem = store.remove(offsets.map { store.snippets[$0].id })
        }
        if !ideas.isEmpty { starters }
        Button("Change \u{201C}\(store.keyword)\u{201D}") { isChangingKeyword = true }
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Color(Palette.accent))
          .buttonStyle(.borderless)
          .frame(maxWidth: .infinity, minHeight: 44)
          .bareListRow()
      }
    }
    .listStyle(.plain)
    .environment(\.defaultMinListRowHeight, 1)
  }

  // MARK: Ones to begin with

  /// What most people type often, less what they have.
  private var ideas: [String] {
    let have = Set(store.snippets.map { $0.trigger.lowercased() })
    return ["my email", "my address", "my number", "my calendar link"].filter { !have.contains($0) }
  }

  private var starters: some View {
    Wrap(spacing: 8) {
      ForEach(ideas, id: \.self) { idea in
        Button {
          adding = NewSnippet(trigger: idea)
        } label: {
          // Not a `Label`: a list gives the picture of one a column of its own.
          HStack(spacing: 7) {
            Image(systemName: "plus").accessibilityHidden(true)
            Text(verbatim: idea)
          }
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Color(Palette.accent))
          .padding(.horizontal, 14)
          .frame(minHeight: 44)
          .background {
            Capsule().strokeBorder(
              Color(Palette.accent).opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])
            )
          }
          .contentShape(.capsule)
        }
        .buttonStyle(.borderless)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .bareListRow()
  }

  // MARK: When the file cannot be read

  @ViewBuilder private var corruptedRecovery: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Your snippets could not be read.")
      Button("Start a new list") { problem = store.startOver() }.buttonStyle(.borderless)
    }
    .cardListRow()
    Text("The old file is kept on this iPhone.")
      .font(.footnote)
      .foregroundStyle(Color(Palette.secondaryText))
      .bareListRow()
  }

  private func newerVersionNotice(_ version: Int) -> some View {
    Group {
      Text("These snippets were saved by a newer version of EnviousWispr (\(version)).")
        .cardListRow()
      Text("Update EnviousWispr to edit them. Your file has not been changed.")
        .font(.footnote)
        .foregroundStyle(Color(Palette.secondaryText))
        .bareListRow()
    }
  }

  private func prepareExport() {
    do {
      let data = try SnippetTransfer.exportJSON(snippets: store.snippets, keyword: store.keyword)
      exportFile = SnippetsExportFile(data: data)
      isExportingFile = true
      problem = nil
    } catch {
      let message = String(localized: "Your snippets could not be exported. Try again.")
      problem = message
      UIAccessibility.announce(message)
    }
  }

  private func handlePickedFile(_ result: Result<[URL], Error>) {
    switch result {
    case .failure:
      let message = String(localized: "That file could not be opened.")
      problem = message
      UIAccessibility.announce(message)
    case .success(let urls):
      guard let url = urls.first else { return }
      fileImportTask?.cancel()
      fileImportTask = Task {
        let outcome = await Task.detached(priority: .userInitiated) {
          Self.readAndParsePickedFile(at: url)
        }.value
        guard !Task.isCancelled else { return }
        switch outcome {
        case .success(let pending):
          problem = nil
          fileImportCandidate = pending
        case .failure(let error):
          let message = error.message
          problem = message
          UIAccessibility.announce(message)
        }
      }
    }
  }

  private struct PickedFileReadError: Error, Sendable {
    let message: String
  }

  private nonisolated static func readAndParsePickedFile(at url: URL)
    -> Result<PendingFileImport, PickedFileReadError>
  {
    let didStartAccessing = url.startAccessingSecurityScopedResource()
    defer {
      if didStartAccessing {
        url.stopAccessingSecurityScopedResource()
      }
    }
    do {
      let ext = url.pathExtension.lowercased()
      let contentType = UTType(filenameExtension: ext)
      let format: SnippetTransfer.FormatHint
      let byteLimit: Int
      if ext == "json" || contentType?.conforms(to: .json) == true {
        format = .json
        byteLimit = SnippetTransferLimits.maxJSONBytes
      } else if ext == "csv" || contentType?.conforms(to: .commaSeparatedText) == true {
        format = .csv
        byteLimit = SnippetTransferLimits.maxBytes
      } else {
        format = .auto
        byteLimit = SnippetTransferLimits.maxBytes
      }

      let resourceValues = try? url.resourceValues(forKeys: [.fileSizeKey])
      if let fileSize = resourceValues?.fileSize, fileSize > byteLimit {
        throw SnippetTransferError.tooLarge
      }
      let handle = try FileHandle(forReadingFrom: url)
      defer { try? handle.close() }
      let data = try handle.read(upToCount: byteLimit + 1) ?? Data()
      let parsed = try SnippetTransfer.parse(data: data, format: format)
      return .success(PendingFileImport(fileName: url.lastPathComponent, parsed: parsed))
    } catch let error as SnippetTransferError {
      return .failure(
        PickedFileReadError(
          message: error.errorDescription ?? String(localized: "That file could not be read.")
        )
      )
    } catch {
      return .failure(
        PickedFileReadError(message: String(localized: "That file could not be read."))
      )
    }
  }
}

/// What to say, as if just said, and under it what gets typed.
private struct SnippetCard: View {
  @Environment(\.dynamicTypeSize) private var textSize
  let keyword: String
  let snippet: Snippet

  private var typed: String { SnippetPlaceholder.resolve(snippet.expansion, using: .current()) }
  private var isExample: Bool { SnippetStarters.isUneditedExample(snippet) }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Image(systemName: "waveform").font(.subheadline).accessibilityHidden(true)
        Text(
          "\(Text(verbatim: keyword).fontWeight(.regular)) \(Text(verbatim: snippet.trigger).bold())"
        )
        // A row that has just come in can measure this one line short.
        .fixedSize(horizontal: false, vertical: true)
      }
      .foregroundStyle(Color(Palette.accent))
      .padding(.horizontal, 14)
      .padding(.vertical, 8)
      .background(Color(Palette.tint), in: .rect(cornerRadius: 20, style: .continuous))
      let row =
        textSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
      row {
        Text(verbatim: typed)
          .lineLimit(3)
          .frame(maxWidth: .infinity, alignment: .leading)
        if isExample { Chip(text: "Example") }
      }
      .padding(.leading, 4)
    }
    .foregroundStyle(Color(Palette.text))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Say \(keyword) \(snippet.trigger), get \(typed)")
    .accessibilityValue(isExample ? Text("Example") : Text(verbatim: ""))
    .accessibilityAddTraits(.isButton)
  }
}

/// Lays small things side by side and goes on below when a line is full.
struct Wrap: Layout {
  var spacing: CGFloat = 8

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    place(subviews, in: proposal.width ?? .infinity).size
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    let places = place(subviews, in: bounds.width).places
    for (view, place) in zip(subviews, places) {
      view.place(
        at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY),
        proposal: ProposedViewSize(place.size))
    }
  }

  private func place(_ views: Subviews, in width: CGFloat) -> (size: CGSize, places: [CGRect]) {
    var places: [CGRect] = []
    var corner = CGPoint.zero
    var lineHeight: CGFloat = 0
    var widest: CGFloat = 0
    for view in views {
      var size = view.sizeThatFits(.unspecified)
      if size.width > width {
        size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
      }
      if corner.x > 0, corner.x + size.width > width {
        corner = CGPoint(x: 0, y: corner.y + lineHeight + spacing)
        lineHeight = 0
      }
      places.append(CGRect(origin: corner, size: size))
      corner.x += size.width + spacing
      lineHeight = max(lineHeight, size.height)
      widest = max(widest, corner.x - spacing)
    }
    return (CGSize(width: widest, height: corner.y + lineHeight), places)
  }
}

/// One snippet: what is said, and what is typed for it.
private struct SnippetEditView: View {
  let store: OwnSnippetList
  let snippet: Snippet?

  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var textSize
  @State private var trigger: String
  @State private var expansion: AttributedString
  @State private var selection = AttributedTextSelection()
  @State private var problem: String?
  @FocusState private var typing: Field?

  private enum Field { case trigger, expansion }

  init(store: OwnSnippetList, snippet: Snippet?, trigger: String = "") {
    self.store = store
    self.snippet = snippet
    _trigger = State(initialValue: snippet?.trigger ?? trigger)
    var text = SnippetDraft.text(of: snippet?.expansion ?? "", using: .current())
    Self.tidy(&text)
    _expansion = State(initialValue: text)
  }

  private var written: String { SnippetDraft.expansion(of: expansion) }

  private var canSave: Bool {
    !trigger.allSatisfy(\.isWhitespace) && !written.allSatisfy(\.isWhitespace)
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        heading("Say")
        say
        if let problem {
          Text(problem).foregroundStyle(Color(Palette.problem)).padding(.horizontal, 6)
        }
        heading("Get").padding(.top, 18)
        get
        if snippet != nil {
          Button(role: .destructive, action: delete) {
            Text("Delete").foregroundStyle(Color(Palette.problem))
          }
          .buttonStyle(.second)
          .padding(.top, 24)
        }
      }
      .padding(20)
    }
    .autocorrectionDisabled()
    .scrollDismissesKeyboard(.interactively)
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save", action: save).disabled(!canSave)
      }
    }
    .onAppear {
      if snippet == nil { typing = trigger.isEmpty ? .trigger : .expansion }
    }
    .onChange(of: trigger) { problem = nil }
    .onChange(of: expansion) { _, now in
      problem = nil
      var tidied = now
      Self.tidy(&tidied)
      guard tidied != now else { return }
      // With the selection, or the cursor would jump to the end.
      expansion.transform(updating: &selection) { Self.tidy(&$0) }
    }
  }

  private func heading(_ words: LocalizedStringKey) -> some View {
    Text(words)
      .font(.headline(22, like: .title2))
      .accessibilityAddTraits(.isHeader)
      .padding(.horizontal, 6)
  }

  /// The word that goes first is already in it, and is not for changing here.
  private var say: some View {
    // Side by side, the largest text has no room for the words.
    let row =
      textSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
      : AnyLayout(HStackLayout(spacing: 10))
    return row {
      Text(verbatim: store.keyword)
        .foregroundStyle(Color(Palette.accent))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(Palette.tint), in: .capsule)
        .fixedSize()
      TextField(
        "my email", text: $trigger,
        prompt: Text("my email").foregroundStyle(Color(Palette.secondaryText).opacity(0.7))
      )
      .textInputAutocapitalization(.never)
      .submitLabel(.next)
      .onSubmit { typing = .expansion }
      .focused($typing, equals: .trigger)
      .accessibilityLabel("Say")
      .accessibilityIdentifier("snippet trigger")
    }
    .font(.headline)
    .padding(.leading, 12)
    .padding(.trailing, 18)
    .padding(.vertical, textSize.isAccessibilitySize ? 14 : 0)
    .frame(minHeight: 56)
    .background(Color(Palette.field), in: RoundedRectangle.card)
    .contentShape(.rect)
    .onTapGesture { typing = .trigger }
  }

  private var get: some View {
    VStack(alignment: .leading, spacing: 12) {
      TextEditor(text: $expansion, selection: $selection)
        .frame(minHeight: 120)
        .scrollContentBackground(.hidden)
        .focused($typing, equals: .expansion)
        .accessibilityLabel("Get")
        .accessibilityIdentifier("snippet expansion")
      Wrap(spacing: 8) {
        fillIn("Date", .date)
        fillIn("Time", .time)
        fillIn("Day", .day)
        fillIn("Month", .month)
        fillIn("Year", .year)
      }
    }
    .padding(16)
    .background(Color(Palette.field), in: RoundedRectangle.card)
  }

  private func fillIn(_ title: LocalizedStringKey, _ placeholder: SnippetPlaceholder) -> some View {
    let symbol: String
    switch placeholder {
    case .date: symbol = "calendar"
    case .time: symbol = "clock"
    case .day: symbol = "calendar.day.timeline.left"
    case .month: symbol = "calendar"
    case .year: symbol = "calendar"
    }
    return Button {
      let one = SnippetDraft.fillIn(placeholder, using: .current())
      expansion.replaceSelection(&selection, with: one + AttributedString(" "))
    } label: {
      Label(title, systemImage: symbol)
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .foregroundStyle(Color(Palette.accent))
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(Color(Palette.tint), in: .capsule)
        .contentShape(.capsule)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("snippet fill-in \(placeholder.rawValue)")
  }

  /// A date and a time stand out from the words around them, and are there whole or not at all.
  private static func tidy(_ text: inout AttributedString) {
    SnippetDraft.removeBroken(from: &text)
    for (fillIn, range) in text.runs[SnippetDraft.Key.self] {
      text[range].foregroundColor = fillIn == nil ? nil : Color(Palette.accent)
      text[range].backgroundColor = fillIn == nil ? nil : Color(Palette.tint)
    }
  }

  private func save() {
    typing = nil
    if let snippet {
      problem = store.update(snippet, trigger: trigger, expansion: written)
    } else {
      problem = store.add(trigger: trigger, expansion: written)
    }
    if problem == nil { dismiss() }
  }

  private func delete() {
    guard let snippet else { return }
    problem = store.remove([snippet.id])
    if problem == nil { dismiss() }
  }
}

/// The word that goes before every snippet.
private struct SnippetKeywordView: View {
  let store: OwnSnippetList

  @Environment(\.dismiss) private var dismiss
  @State private var keyword: String
  @State private var problem: String?
  @FocusState private var isTyping: Bool

  init(store: OwnSnippetList) {
    self.store = store
    _keyword = State(initialValue: store.keyword)
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        Text("Say your keyword, then a snippet")
          .font(.headline(22, like: .title2))
          .accessibilityAddTraits(.isHeader)
          .padding(.horizontal, 6)
        TextField(
          SnippetVocabulary.defaultKeyword, text: $keyword,
          prompt: Text(verbatim: SnippetVocabulary.defaultKeyword)
            .foregroundStyle(Color(Palette.secondaryText))
        )
        .font(.headline)
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .focused($isTyping)
        .submitLabel(.done)
        .onSubmit(save)
        .accessibilityLabel("Keyword")
        .accessibilityIdentifier("snippet keyword")
        .padding(.horizontal, 20)
        .frame(minHeight: 56)
        .background(Color(Palette.field), in: .rect(cornerRadius: 28, style: .continuous))
        if let problem {
          Text(problem).foregroundStyle(Color(Palette.problem)).padding(.horizontal, 6)
        }
      }
      .padding(20)
    }
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) } }
    .onAppear { isTyping = true }
  }

  private func save() {
    problem = store.setKeyword(keyword)
    if problem == nil { dismiss() }
  }
}

@MainActor @Observable final class OwnSnippetList {
  enum ReadIssue: Equatable {
    case corrupted
    case newerVersion(Int)
  }

  @ObservationIgnored private let store = SnippetStore(appGroup: appGroup)

  private(set) var snippets: [Snippet] = []
  private(set) var keyword: String = SnippetVocabulary.defaultKeyword
  private(set) var readIssue: ReadIssue?

  var isBlocked: Bool { readIssue != nil }

  init() { reload(seedIfMissing: true) }

  func add(trigger: String, expansion: String) -> String? {
    save { _ = try $0.add(trigger: trigger, expansion: expansion) }
  }

  func update(_ snippet: Snippet, trigger: String, expansion: String) -> String? {
    save { _ = try $0.update(id: snippet.id, trigger: trigger, expansion: expansion) }
  }

  func remove(_ ids: [UUID]) -> String? {
    save { store in for id in ids { try store.remove(id: id) } }
  }

  func setKeyword(_ keyword: String) -> String? {
    save { _ = try $0.setKeyword(keyword) }
  }

  func previewImport(_ parsed: SnippetTransferParseResult) -> SnippetTransferImportPreview {
    SnippetTransfer.preview(parsed, against: snippets)
  }

  func importSnippets(
    _ entries: [SnippetTransferEntry],
    policy: SnippetStore.DuplicatePolicy
  ) -> (result: SnippetImportResult?, problem: String?) {
    var imported: SnippetImportResult?
    let problem = save { store in
      imported = try store.importSnippets(entries, policy: policy)
    }
    return (imported, problem)
  }

  func startOver() -> String? {
    save { try $0.quarantineCorruptedFile() }
  }

  func reload(seedIfMissing: Bool = false) {
    guard let store else {
      snippets = []
      keyword = SnippetVocabulary.defaultKeyword
      readIssue = nil
      return
    }
    do {
      let vocabulary =
        seedIfMissing ? try store.loadOrSeedStarters() : try store.readVocabulary()
      snippets = vocabulary.snippets
      keyword = vocabulary.keyword.isEmpty ? SnippetVocabulary.defaultKeyword : vocabulary.keyword
      readIssue = nil
    } catch SnippetStoreError.unsupportedVersion(let version) {
      snippets = []
      readIssue = .newerVersion(version)
    } catch SnippetStoreError.busy {
      return
    } catch {
      snippets = []
      readIssue = .corrupted
    }
  }

  private func save(_ change: (SnippetStore) throws -> Void) -> String? {
    var problem: String?
    do {
      guard let store else { throw SnippetStoreError.busy }
      try change(store)
    } catch SnippetValidationError.triggerEmpty {
      problem = String(localized: "Enter the words you want to say.")
    } catch SnippetValidationError.expansionEmpty {
      problem = String(localized: "Enter the text to paste.")
    } catch SnippetValidationError.duplicateTrigger(let existing) {
      problem = String(
        localized:
          "You already have a snippet for those words: \"\(existing)\". Change one of them."
      )
    } catch SnippetValidationError.keywordNotOneWord {
      problem = String(localized: "Choose a single word for the keyword.")
    } catch SnippetStoreError.unsupportedVersion(let version) {
      problem = String(
        localized: "These snippets were saved by a newer version of EnviousWispr (\(version)).")
    } catch SnippetStoreError.unreadable {
      problem = String(localized: "Your snippets could not be read.")
    } catch SnippetStoreError.libraryLimitReached {
      problem = String(localized: "Your snippet library is full (up to 5,000 snippets or 8 MB).")
    } catch {
      problem = String(localized: "That could not be saved. Try again.")
    }
    if let problem { UIAccessibility.announce(problem) }
    reload(seedIfMissing: false)
    return problem
  }
}

private struct SnippetsExportFile: FileDocument, Sendable {
  static let readableContentTypes: [UTType] = [.json]
  let data: Data

  init(data: Data) {
    self.data = data
  }

  init(configuration: ReadConfiguration) throws {
    self.data = configuration.file.regularFileContents ?? Data()
  }

  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}

private struct PasteSnippetsView: View {
  let store: OwnSnippetList

  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var textSize
  @FocusState private var isEditingText: Bool
  @State private var text = ""
  @State private var formatHint: SnippetTransfer.FormatHint = .auto
  @State private var duplicatePolicy: SnippetStore.DuplicatePolicy = .skipExisting
  @State private var cachedEvaluation: Result<SnippetTransferImportPreview, SnippetTransferError>?
  @State private var importProblem: String?
  @State private var parseTask: Task<Void, Never>?

  private var preview: SnippetTransferImportPreview? {
    guard case .success(let preview) = cachedEvaluation else { return nil }
    return preview
  }

  private var parseError: SnippetTransferError? {
    guard case .failure(let error) = cachedEvaluation else { return nil }
    return error
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        Text("Paste snippets")
          .font(.headline(22, like: .title2))
          .accessibilityAddTraits(.isHeader)
          .padding(.horizontal, 6)
        Text("Paste an exported file, CSV, or one line per snippet (trigger => expansion).")
          .font(.subheadline)
          .foregroundStyle(Color(Palette.secondaryText))
          .padding(.horizontal, 6)

        TextEditor(text: $text)
          .frame(minHeight: 160)
          .scrollContentBackground(.hidden)
          .autocorrectionDisabled()
          .textInputAutocapitalization(.never)
          .focused($isEditingText)
          .accessibilityLabel("Snippets text")
          .accessibilityIdentifier("paste snippets editor")
          .padding(14)
          .background(Color(Palette.field), in: RoundedRectangle.card)

        let formatRow =
          textSize.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
          : AnyLayout(HStackLayout())
        formatRow {
          Text("Format")
            .font(.subheadline)
            .foregroundStyle(Color(Palette.secondaryText))
          if !textSize.isAccessibilitySize {
            Spacer()
          }
          Picker("Format", selection: $formatHint) {
            Text("Automatic").tag(SnippetTransfer.FormatHint.auto)
            Text("JSON").tag(SnippetTransfer.FormatHint.json)
            Text("CSV").tag(SnippetTransfer.FormatHint.csv)
            Text("Plain list").tag(SnippetTransfer.FormatHint.plainText)
          }
          .pickerStyle(.menu)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityLabel("Import format")
          .accessibilityIdentifier("import format picker")
        }
        .padding(.horizontal, 6)

        SnippetImportControls(
          store: store,
          preview: preview,
          parseError: parseError,
          showDuplicatePicker: true,
          showsSummary: true,
          duplicatePolicy: $duplicatePolicy,
          importProblem: $importProblem,
          pasteAction: pasteFromClipboard,
          onImported: { dismiss() }
        )
      }
      .padding(20)
    }
    .scrollDismissesKeyboard(.interactively)
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItemGroup(placement: .keyboard) {
        Spacer()
        Button("Done") { isEditingText = false }
      }
    }
    .onAppear { updatePreview() }
    .onDisappear {
      parseTask?.cancel()
      parseTask = nil
    }
    .onChange(of: text) {
      importProblem = nil
      updatePreview()
    }
    .onChange(of: formatHint) {
      importProblem = nil
      updatePreview()
    }
    .onChange(of: store.snippets) { updatePreview() }
  }

  private func updatePreview() {
    parseTask?.cancel()
    let currentText = text
    let currentFormat = formatHint
    let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      cachedEvaluation = nil
      return
    }
    let existingSnippets = store.snippets
    if currentText.utf8.count <= 8_192 {
      cachedEvaluation = Self.evaluatePreview(
        text: currentText,
        format: currentFormat,
        existing: existingSnippets
      )
      return
    }
    // Clear any stale preview immediately so Import disables while the debounced parse runs.
    cachedEvaluation = nil
    parseTask = Task {
      try? await Task.sleep(for: .milliseconds(120))
      guard !Task.isCancelled else { return }
      let result = await Task.detached(priority: .userInitiated) {
        Self.evaluatePreview(
          text: currentText,
          format: currentFormat,
          existing: existingSnippets
        )
      }.value
      guard !Task.isCancelled else { return }
      cachedEvaluation = result
    }
  }

  private nonisolated static func evaluatePreview(
    text: String,
    format: SnippetTransfer.FormatHint,
    existing: [Snippet]
  ) -> Result<SnippetTransferImportPreview, SnippetTransferError> {
    do {
      let parsed = try SnippetTransfer.parse(text: text, format: format)
      return .success(SnippetTransfer.preview(parsed, against: existing))
    } catch let error as SnippetTransferError {
      return .failure(error)
    } catch {
      return .failure(.malformed)
    }
  }

  private func pasteFromClipboard() {
    guard let pasted = UIPasteboard.general.string, !pasted.isEmpty else {
      let message = String(localized: "Nothing on the clipboard to paste.")
      importProblem = message
      UIAccessibility.announce(message)
      return
    }
    text = pasted
    importProblem = nil
  }
}

private struct FileImportPreviewView: View {
  let store: OwnSnippetList
  let fileName: String
  let parsed: SnippetTransferParseResult

  @Environment(\.dismiss) private var dismiss
  @State private var duplicatePolicy: SnippetStore.DuplicatePolicy = .skipExisting
  @State private var cachedPreview: SnippetTransferImportPreview
  @State private var importProblem: String?

  init(store: OwnSnippetList, fileName: String, parsed: SnippetTransferParseResult) {
    self.store = store
    self.fileName = fileName
    self.parsed = parsed
    _cachedPreview = State(initialValue: store.previewImport(parsed))
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        Text("Import snippets")
          .font(.headline(22, like: .title2))
          .accessibilityAddTraits(.isHeader)
          .padding(.horizontal, 6)
        Card(spacing: 8) {
          Text(verbatim: fileName)
            .font(.headline)
          Text(snippetPreviewSummary(cachedPreview))
            .font(.subheadline)
            .foregroundStyle(Color(Palette.secondaryText))
        }
        SnippetImportControls(
          store: store,
          preview: cachedPreview,
          parseError: nil,
          showDuplicatePicker: cachedPreview.duplicateCount > 0,
          showsSummary: false,
          duplicatePolicy: $duplicatePolicy,
          importProblem: $importProblem,
          pasteAction: nil,
          onImported: { dismiss() }
        )
      }
      .padding(20)
    }
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationBarTitleDisplayMode(.inline)
    .onChange(of: store.snippets) { cachedPreview = store.previewImport(parsed) }
  }
}

private struct SnippetImportControls: View {
  let store: OwnSnippetList
  let preview: SnippetTransferImportPreview?
  let parseError: SnippetTransferError?
  let showDuplicatePicker: Bool
  let showsSummary: Bool
  @Binding var duplicatePolicy: SnippetStore.DuplicatePolicy
  @Binding var importProblem: String?
  let pasteAction: (() -> Void)?
  let onImported: () -> Void
  @Environment(\.dynamicTypeSize) private var textSize

  private var canImport: Bool {
    guard let preview else { return false }
    switch duplicatePolicy {
    case .skipExisting:
      return preview.newCount > 0
    case .replaceExisting:
      return preview.totalImportableCount > 0
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if showDuplicatePicker {
        duplicatePicker
      }

      statusView

      if let pasteAction {
        ButtonPair {
          Button("Paste", action: pasteAction)
            .buttonStyle(.second)
        } main: {
          Button("Import", action: performImport)
            .buttonStyle(.main)
            .disabled(!canImport)
        }
      } else {
        Button("Import", action: performImport)
          .buttonStyle(.main)
          .disabled(!canImport)
      }
    }
    .onChange(of: duplicatePolicy) { importProblem = nil }
  }

  @ViewBuilder private var duplicatePicker: some View {
    if textSize.isAccessibilitySize {
      VStack(alignment: .leading, spacing: 8) {
        duplicateChoiceRow(
          title: "Skip duplicates",
          policy: .skipExisting
        )
        duplicateChoiceRow(
          title: "Replace existing",
          policy: .replaceExisting
        )
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Duplicate handling")
    } else {
      Picker("Duplicates", selection: $duplicatePolicy) {
        Text("Skip duplicates").tag(SnippetStore.DuplicatePolicy.skipExisting)
        Text("Replace existing").tag(SnippetStore.DuplicatePolicy.replaceExisting)
      }
      .pickerStyle(.segmented)
      .accessibilityLabel("Duplicate handling")
    }
  }

  private func duplicateChoiceRow(
    title: LocalizedStringKey,
    policy: SnippetStore.DuplicatePolicy
  ) -> some View {
    let isChosen = duplicatePolicy == policy
    return Button {
      duplicatePolicy = policy
    } label: {
      HStack(spacing: 12) {
        Text(title)
          .font(.body)
          .foregroundStyle(Color(Palette.text))
          .frame(maxWidth: .infinity, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
        ChoiceMark(isChosen: isChosen)
          .animation(nil, value: isChosen)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .frame(minHeight: 44)
      .background(Color(Palette.surface), in: RoundedRectangle.card)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isChosen ? .isSelected : [])
  }

  @ViewBuilder private var statusView: some View {
    if let importProblem {
      Text(importProblem)
        .font(.subheadline)
        .foregroundStyle(Color(Palette.problem))
        .padding(.horizontal, 6)
    } else if let parseError {
      Text(parseError.errorDescription ?? String(localized: "That text could not be read."))
        .font(.subheadline)
        .foregroundStyle(Color(Palette.problem))
        .padding(.horizontal, 6)
    } else if showsSummary, let preview {
      Text(snippetPreviewSummary(preview))
        .font(.subheadline)
        .foregroundStyle(Color(Palette.secondaryText))
        .padding(.horizontal, 6)
    }
  }

  private func performImport() {
    guard let preview else { return }
    importProblem = nil
    let outcome = store.importSnippets(preview.entries, policy: duplicatePolicy)
    if let problem = outcome.problem {
      importProblem = problem
      return
    }
    if let result = outcome.result {
      let count = result.added + result.updated
      UIAccessibility.announce(String(localized: "Imported \(count) snippets."))
    }
    onImported()
  }
}

private func snippetPreviewSummary(_ preview: SnippetTransferImportPreview) -> String {
  var parts: [String] = []
  if preview.newCount > 0 {
    parts.append(String(localized: "\(preview.newCount) new"))
  }
  if preview.duplicateCount > 0 {
    parts.append(String(localized: "\(preview.duplicateCount) already in your list"))
  }
  if parts.isEmpty {
    parts.append(String(localized: "No snippets found"))
  }
  if preview.skippedCount > 0 {
    parts.append(String(localized: "\(preview.skippedCount) skipped"))
  }
  return parts.joined(separator: ", ")
}

#Preview {
  NavigationStack {
    SnippetsList()
      .background(Wall())
      .navigationTitle("Dictionary")
  }
}
