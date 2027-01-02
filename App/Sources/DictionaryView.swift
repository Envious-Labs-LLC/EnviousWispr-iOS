import EnviousWisprCore
import SwiftUI
import Synchronization
import UniformTypeIdentifiers

#if targetEnvironment(simulator)
  import notify
#endif

/// The Dictionary tab: its title, its wall, and the switch between words and snippets.
struct DictionaryView: View {
  private enum EntryKind: String, CaseIterable, Hashable {
    case words
    case snippets
  }

  @State private var entryKind: EntryKind = .words

  var body: some View {
    VStack(spacing: 0) {
      Picker("Dictionary entries", selection: $entryKind) {
        Text("Words").tag(EntryKind.words)
        Text("Snippets").tag(EntryKind.snippets)
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .padding(.horizontal, 16)
      .padding(.top, 8)
      .padding(.bottom, 4)

      switch entryKind {
      case .words:
        WordList()
      case .snippets:
        SnippetsList()
      }
    }
    .scrollContentBackground(.hidden)
    .background(Wall())
    .navigationTitle("Dictionary")
    .toolbarTitleDisplayMode(.inlineLarge)
  }
}

/// The person's own names and words. Each change is saved as it is made, and the next dictation
/// uses it.
struct WordList: View {
  @State private var words = OwnWordList()
  @State private var newWord = ""
  @State private var query = ""
  @State private var isSelecting = false
  @State private var selectedIDs: Set<UUID> = []
  @State private var isConfirmingBulkDelete = false
  @State private var problem: String?
  @State private var transferNotice: String?
  @State private var isImportingFile = false
  @State private var isPastingWords = false
  @State private var isQuickAdding = false
  @State private var isExportingFile = false
  @State private var exportDocument: DictionaryExportDocument?
  @State private var exportFilename = "EnviousWispr Words.json"
  @State private var contactsImport = ContactsImportCoordinator()
  @State private var enabledPackCount =
    VocabularyPackSettingsStore(appGroup: appGroup)?.read().enabled.count ?? 0
  @FocusState private var isAdding: Bool
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.scenePhase) private var scenePhase

  private var isBlank: Bool { newWord.allSatisfy(\.isWhitespace) }

  private var trimmedQuery: String {
    query.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var filteredRecords: [CustomWordRecord] {
    guard !trimmedQuery.isEmpty else { return words.records }
    return words.records.filter { record in
      record.word.localizedCaseInsensitiveContains(trimmedQuery)
        || record.aliases.contains { $0.localizedCaseInsensitiveContains(trimmedQuery) }
    }
  }

  private var visibleIDs: Set<UUID> {
    Set(filteredRecords.map(\.id))
  }

  private var areAllVisibleSelected: Bool {
    !visibleIDs.isEmpty && visibleIDs.isSubset(of: selectedIDs)
  }

  var body: some View {
    searchableContent
      // It may have been about a word that was changed or deleted on its page.
      .onChange(of: words.records) {
        problem = nil
        let validIDs = Set(words.records.map(\.id))
        selectedIDs = selectedIDs.intersection(validIDs)
        if selectedIDs.isEmpty {
          isConfirmingBulkDelete = false
        }
        if words.records.isEmpty {
          isSelecting = false
          query = ""
        }
      }
      // Or iOS brings the keyboard back up when the person returns from a word.
      .onAppear {
        words.refresh()
        refreshPackCount()
      }
      .onChange(of: scenePhase) { _, phase in
        if phase == .active {
          words.refresh()
          refreshPackCount()
        }
      }
      .onDisappear {
        isAdding = false
        isSelecting = false
        isConfirmingBulkDelete = false
        selectedIDs.removeAll()
      }
      .toolbar {
        if !words.isUnreadable {
          if isSelecting {
            ToolbarItem(placement: .topBarTrailing) {
              Button("Done") {
                exitSelection()
              }
            }
          } else {
            ToolbarItemGroup(placement: .topBarTrailing) {
              if !words.records.isEmpty {
                Button("Select") {
                  enterSelection()
                }
              }
              Menu("Import or export", systemImage: "ellipsis.circle") {
                Button("Add with heard as...", systemImage: "plus.bubble") {
                  problem = nil
                  transferNotice = nil
                  isAdding = false
                  UIApplication.shared.sendAction(
                    #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                  isQuickAdding = true
                }
                Divider()
                Button("Import file", systemImage: "square.and.arrow.down") {
                  problem = nil
                  transferNotice = nil
                  isImportingFile = true
                }
                Button("Paste words", systemImage: "doc.on.clipboard") {
                  problem = nil
                  transferNotice = nil
                  isPastingWords = true
                }
                Button("Import from contacts", systemImage: "person.crop.circle.badge.plus") {
                  problem = nil
                  transferNotice = nil
                  isAdding = false
                  UIApplication.shared.sendAction(
                    #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                  contactsImport.pickContacts(existing: words.records)
                }
                Divider()
                Button("Export dictionary", systemImage: "square.and.arrow.up") {
                  prepareJSONExport()
                }
                .disabled(words.records.isEmpty)
                Button("Export plain text", systemImage: "doc.plaintext") {
                  prepareTextExport()
                }
                .disabled(words.records.isEmpty)
              }
              .accessibilityIdentifier("dictionary transfer menu")
            }
          }
        }
      }
      .alert(
        selectedIDs.count == 1 ? "Delete 1 word?" : "Delete \(selectedIDs.count) words?",
        isPresented: $isConfirmingBulkDelete
      ) {
        Button("Delete", role: .destructive) {
          performBulkDelete()
        }
        Button("Cancel", role: .cancel) {}
      }
      .closesForDictation($isConfirmingBulkDelete)
      .sheet(isPresented: $isPastingWords) {
        ClosableSheet {
          PasteWordsSheet(words: words) { message in
            transferNotice = message
          }
        }
        .dictationBar()
      }
      .sheet(isPresented: $isQuickAdding) {
        ClosableSheet {
          QuickAddWordSheet(existingRecords: words.records) { outcome in
            words.refresh()
            switch outcome {
            case .added(let record):
              transferNotice = String(localized: "Added \(record.word).")
            case .mergedAliases(let record):
              transferNotice = String(localized: "Updated \(record.word).")
            case .alreadyPresent(let record):
              transferNotice = String(localized: "\(record.word) is already in your dictionary.")
            }
          }
        }
        .dictationBar()
      }
      .sheet(item: $contactsImport.preview) { preview in
        ClosableSheet {
          ContactsPickerSheet(
            preview: preview,
            onImport: { entries in
              words.importWords(entries)
            },
            onImported: { message in
              transferNotice = message
            }
          )
        }
        .dictationBar()
      }
      .fileImporter(
        isPresented: $isImportingFile,
        allowedContentTypes: [.json, .commaSeparatedText, .plainText]
      ) { result in
        handleFileImport(result)
      }
      .fileExporter(
        isPresented: $isExportingFile,
        document: exportDocument,
        contentType: exportDocument?.contentType ?? .json,
        defaultFilename: exportFilename
      ) { result in
        handleFileExport(result)
      }
  }

  @ViewBuilder private var searchableContent: some View {
    if !words.records.isEmpty, !words.isUnreadable {
      mainContent
        .searchable(
          text: $query,
          placement: .navigationBarDrawer(displayMode: .always),
          prompt: "Search words"
        )
    } else {
      mainContent
    }
  }

  private var mainContent: some View {
    VStack(spacing: 0) {
      ScrollViewReader { page in
        list
          .onKeyboardGrowth {
            // In the largest text the row is stacked, and its field is at the top of it.
            let anchor: UnitPoint = textSize.isAccessibilitySize ? .top : .bottom
            if isAdding { withAnimation { page.scrollTo("new word", anchor: anchor) } }
          }
          .onChange(of: transferNotice) { _, notice in
            if notice != nil {
              withAnimation { page.scrollTo("transfer notice", anchor: .top) }
            }
          }
          .onChange(of: isPastingWords) { _, isPresented in
            if !isPresented, transferNotice != nil {
              withAnimation { page.scrollTo("transfer notice", anchor: .top) }
            }
          }
          .onChange(of: isQuickAdding) { _, isPresented in
            if !isPresented, transferNotice != nil {
              withAnimation { page.scrollTo("transfer notice", anchor: .top) }
            }
          }
          .onChange(of: contactsImport.preview == nil) { _, isClosed in
            if isClosed, transferNotice != nil {
              withAnimation { page.scrollTo("transfer notice", anchor: .top) }
            }
          }
          .onAppear {
            if transferNotice != nil {
              page.scrollTo("transfer notice", anchor: .top)
            }
          }
      }
      selectionBar
    }
  }

  private var list: some View {
    let visibleRecords = filteredRecords
    return List {
      about
      if let transferNotice {
        HStack(spacing: 10) {
          Text(transferNotice)
            .font(.subheadline)
            .foregroundStyle(Color(Palette.text))
            .frame(maxWidth: .infinity, alignment: .leading)
          Button("Dismiss", systemImage: "xmark.circle.fill") {
            self.transferNotice = nil
          }
          .labelStyle(.iconOnly)
          .foregroundStyle(Color(Palette.secondaryText))
          .buttonStyle(.borderless)
        }
        .id("transfer notice")
        .cardListRow()
      }
      if words.isUnreadable {
        startOver
      } else {
        if isSelecting, let problem {
          Text(problem)
            .foregroundStyle(Color(Palette.problem))
            .cardListRow()
        }
        if !isSelecting {
          addRow
        }
        if words.records.isEmpty {
          example
        }
        if !isSelecting, trimmedQuery.isEmpty {
          vocabularyPacksRow
        }
        if !words.records.isEmpty, visibleRecords.isEmpty {
          noSearchResults
        }
        ForEach(visibleRecords) { record in
          wordRow(for: record)
        }
        .onDelete { rows in problem = words.remove(rows.map { visibleRecords[$0].id }) }
        .deleteDisabled(isSelecting)
      }
    }
    .listStyle(.plain)
    .environment(\.defaultMinListRowHeight, 1)
  }

  private var vocabularyPacksRow: some View {
    NavigationLink {
      VocabularyPacksView {
        refreshPackCount()
      }
    } label: {
      HStack(spacing: CardSymbol.gap) {
        if CardSymbol.inset(in: textSize) > 0 {
          CardSymbol(name: "books.vertical")
        }
        VStack(alignment: .leading, spacing: 2) {
          Text("Vocabulary packs")
            .font(.headline)
            .foregroundStyle(Color(Palette.text))
          Text(vocabularyPacksSubtitle)
            .font(.subheadline)
            .foregroundStyle(Color(Palette.secondaryText))
        }
      }
      .frame(minHeight: 44)
    }
    .accessibilityIdentifier("Vocabulary packs")
    .cardListRow()
  }

  private var vocabularyPacksSubtitle: String {
    switch enabledPackCount {
    case 0:
      String(localized: "Off by default")
    case 1:
      String(localized: "1 pack on")
    default:
      String(localized: "\(enabledPackCount) packs on")
    }
  }

  private func refreshPackCount() {
    enabledPackCount =
      VocabularyPackSettingsStore(appGroup: appGroup)?.read().enabled.count ?? 0
  }

  @ViewBuilder private func wordRow(for record: CustomWordRecord) -> some View {
    if isSelecting {
      let isSelected = selectedIDs.contains(record.id)
      Button {
        toggleSelection(record.id)
      } label: {
        HStack(spacing: 12) {
          ChoiceMark(isChosen: isSelected)
          rowSummary(for: record)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(isSelected ? .isSelected : [])
      .cardListRow(isNew: isSelected)
    } else {
      NavigationLink {
        WordView(record: record, words: words)
      } label: {
        rowSummary(for: record)
      }
      .cardListRow()
    }
  }

  private func rowSummary(for record: CustomWordRecord) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        // Smaller before broken: a hyphen here would look like part of the word. Only one
        // too long for the smallest of these wraps, so that none is ever cut off.
        ViewThatFits(in: .horizontal) {
          wholeWord(record.word, atMost: .accessibility5)
          wholeWord(record.word, atMost: .accessibility3)
          wholeWord(record.word, atMost: .accessibility1)
          wholeWord(record.word, atMost: .xxxLarge)
          Text(verbatim: record.word).font(.headline)
        }
        if record.learned == true {
          Image(systemName: "sparkles")
            .foregroundStyle(Color(Palette.accent))
            .accessibilityLabel("Learned from your correction")
        }
      }
      if !record.aliases.isEmpty {
        Text("Instead of \(record.aliases.formatted(.list(type: .or)))")
          .font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
      }
    }
  }

  private var noSearchResults: some View {
    Text("No matching words.")
      .foregroundStyle(Color(Palette.secondaryText))
      .frame(maxWidth: .infinity, alignment: .leading)
      .cardListRow()
  }

  @ViewBuilder private var selectionBar: some View {
    if isSelecting {
      VStack(spacing: 8) {
        if !selectedIDs.isEmpty {
          Text(
            selectedIDs.count == 1
              ? "1 word selected" : "\(selectedIDs.count) words selected"
          )
          .font(.footnote.weight(.semibold))
          .foregroundStyle(Color(Palette.secondaryText))
        }
        ButtonPair {
          Button(areAllVisibleSelected ? "Deselect all" : "Select all") {
            if areAllVisibleSelected {
              selectedIDs.subtract(visibleIDs)
            } else {
              selectedIDs.formUnion(visibleIDs)
            }
          }
          .buttonStyle(.second)
          .disabled(visibleIDs.isEmpty)
        } main: {
          Button(role: .destructive) {
            isConfirmingBulkDelete = true
          } label: {
            Text("Delete (\(selectedIDs.count))")
              .foregroundStyle(Color(Palette.problem))
          }
          .buttonStyle(.second)
          .disabled(selectedIDs.isEmpty)
        }
      }
      .padding(.horizontal, 16)
      .padding(.top, 8)
      .padding(.bottom, 10)
    }
  }

  private func enterSelection() {
    problem = nil
    transferNotice = nil
    isAdding = false
    UIApplication.shared.sendAction(
      #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    selectedIDs.removeAll()
    isSelecting = true
  }

  private func exitSelection() {
    isSelecting = false
    isConfirmingBulkDelete = false
    selectedIDs.removeAll()
  }

  private func toggleSelection(_ id: UUID) {
    if selectedIDs.contains(id) {
      selectedIDs.remove(id)
    } else {
      selectedIDs.insert(id)
    }
  }

  private func performBulkDelete() {
    let idsToDelete = Array(selectedIDs)
    guard !idsToDelete.isEmpty else { return }
    transferNotice = nil
    let deleteProblem = words.remove(idsToDelete)
    problem = deleteProblem
    if deleteProblem == nil {
      selectedIDs.removeAll()
      isSelecting = false
    }
  }

  private var addRow: some View {
    VStack(alignment: .leading, spacing: 8) {
      // Side by side, large text leaves no room to see what is typed.
      let row =
        textSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
      row {
        TextField(
          "Name or word", text: $newWord,
          // The system's own grey is too pale on the card.
          prompt: Text("Name or word").foregroundStyle(Color(Palette.secondaryText))
        )
        .focused($isAdding)
        .autocorrectionDisabled()
        .submitLabel(.done)
        .onSubmit(add)
        .frame(minHeight: 44)
        Button("Add", action: add)
          .buttonStyle(.borderedProminent)
          .buttonBorderShape(.capsule)
          .tint(Color(Palette.button))
          .fontWeight(.semibold)
          .disabled(isBlank)
      }
      if let problem { Text(problem).foregroundStyle(Color(Palette.problem)) }
    }
    .id("new word")
    .cardListRow()
  }

  /// Before the first word: what one does.
  private var example: some View {
    VStack(spacing: 10) {
      if !textSize.isAccessibilitySize {
        Image(systemName: "character.book.closed")
          .font(.system(size: 28, weight: .semibold))
          .foregroundStyle(Color(Palette.accent))
          .frame(width: 68, height: 68)
          .background(Color(Palette.tint), in: .circle)
          .accessibilityHidden(true)
          .padding(.bottom, 4)
      }
      Text("No words yet")
        .font(.headline(22, like: .title2))
        .accessibilityAddTraits(.isHeader)
      Text("Add a name that comes out wrong, such as Siobhan written as Shivon.")
        .foregroundStyle(Color(Palette.secondaryText))
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity)
    .padding(.vertical, 12)
    .cardListRow()
  }

  private func wholeWord(_ word: String, atMost size: DynamicTypeSize) -> some View {
    // The font is named here, or the row's own ignores the limit.
    Text(verbatim: word).font(.headline).lineLimit(1).dynamicTypeSize(...size)
  }

  private var about: some View {
    Text(
      "Names and words spelled your way, when you speak and when you type."
    )
    .foregroundStyle(Color(Palette.secondaryText))
    .bareListRow()
  }

  @ViewBuilder private var startOver: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Your dictionary could not be read.")
      Button("Start a new one") { problem = words.startOver() }.buttonStyle(.borderless)
    }
    .cardListRow()
    Text("The old file is kept on this iPhone.")
      .font(.footnote).foregroundStyle(Color(Palette.secondaryText))
      .bareListRow()
  }

  /// The field stays open, because names seldom come alone. With nothing in it, done closes it.
  private func add() {
    guard !isBlank else { return }
    transferNotice = nil
    problem = words.add(newWord)
    if problem == nil { newWord = "" }
    isAdding = true
  }

  private func prepareJSONExport() {
    problem = nil
    transferNotice = nil
    do {
      let data = try CustomWordsTransfer.exportJSON(records: words.records)
      exportDocument = DictionaryExportDocument(data: data, contentType: .json)
      exportFilename = "EnviousWispr Words.json"
      isExportingFile = true
    } catch {
      problem = String(localized: "Could not export your dictionary.")
    }
  }

  private func prepareTextExport() {
    problem = nil
    transferNotice = nil
    let text = CustomWordsTransfer.exportText(records: words.records)
    exportDocument = DictionaryExportDocument(data: Data(text.utf8), contentType: .plainText)
    exportFilename = "EnviousWispr Words.txt"
    isExportingFile = true
  }

  private func handleFileImport(_ result: Result<URL, any Error>) {
    switch result {
    case .failure(let error):
      if (error as NSError).code == CocoaError.userCancelled.rawValue { return }
      problem = String(localized: "Could not open that file.")
    case .success(let url):
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }

      do {
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        if let size = values.fileSize, size > CustomWordsTransfer.maximumBytes {
          throw CustomWordsTransferError.tooLarge(limit: CustomWordsTransfer.maximumWords)
        }
        let data = try Data(contentsOf: url)
        let hint: CustomWordsTransfer.FormatHint =
          switch url.pathExtension.lowercased() {
          case "json": .json
          case "csv": .csv
          case "txt": .plainText
          default: .auto
          }
        let preview = try CustomWordsTransfer.parse(
          data: data, existing: words.records, hint: hint)
        if preview.toAdd.isEmpty {
          if preview.duplicatesWithExisting > 0 {
            transferNotice = String(localized: "All of those words are already in your dictionary.")
          } else {
            transferNotice = String(localized: "No words found in that file.")
          }
          return
        }
        let outcome = words.importWords(preview.toAdd)
        if let errorMessage = outcome.problem {
          problem = errorMessage
        } else {
          transferNotice = Self.importSummary(
            added: outcome.result?.added ?? 0,
            skipped: (outcome.result?.skippedExisting ?? 0) + preview.duplicatesWithExisting
          )
        }
      } catch let error as CustomWordsTransferError {
        problem = error.errorDescription
      } catch {
        problem = String(localized: "Could not import that file.")
      }
    }
  }

  private func handleFileExport(_ result: Result<URL, any Error>) {
    switch result {
    case .success:
      transferNotice = String(localized: "Dictionary exported.")
    case .failure(let error):
      if (error as NSError).code == CocoaError.userCancelled.rawValue { return }
      problem = String(localized: "Could not export your dictionary.")
    }
  }

  static func importSummary(added: Int, skipped: Int) -> String {
    if added == 0 {
      return String(localized: "All of those words are already in your dictionary.")
    }
    let wordCount =
      added == 1
      ? String(localized: "Added 1 word")
      : String(localized: "Added \(added) words")
    if skipped > 0 {
      return String(localized: "\(wordCount) (\(skipped) already saved).")
    }
    return String(localized: "\(wordCount).")
  }
}

private struct DictionaryExportDocument: FileDocument {
  static let readableContentTypes: [UTType] = [.json, .plainText]

  var data: Data
  var contentType: UTType

  init(data: Data, contentType: UTType) {
    self.data = data
    self.contentType = contentType
  }

  init(configuration: ReadConfiguration) throws {
    self.data = configuration.file.regularFileContents ?? Data()
    self.contentType = configuration.contentType
  }

  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}

private struct PasteWordsSheet: View {
  let words: OwnWordList
  let onImported: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var text = ""
  @State private var previewResult:
    Result<CustomWordsTransfer.ImportPreview, CustomWordsTransferError>?
  @State private var problem: String?
  @FocusState private var isEditing: Bool

  private var preview: CustomWordsTransfer.ImportPreview? {
    if case .success(let value) = previewResult { return value }
    return nil
  }

  private var parseErrorMessage: String? {
    if case .failure(let error) = previewResult { return error.errorDescription }
    return nil
  }

  private var canImport: Bool {
    guard let preview else { return false }
    return !preview.toAdd.isEmpty
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        Text("Paste words")
          .font(.headline(22, like: .title2))
          .accessibilityAddTraits(.isHeader)
          .padding(.horizontal, 6)
        Text("Paste a list of names or words, separated by lines or commas.")
          .font(.subheadline)
          .foregroundStyle(Color(Palette.secondaryText))
          .padding(.horizontal, 6)

        TextEditor(text: $text)
          .frame(minHeight: 160)
          .padding(12)
          .scrollContentBackground(.hidden)
          .background(Color(Palette.field), in: RoundedRectangle.card)
          .autocorrectionDisabled()
          .focused($isEditing)
          .accessibilityLabel("Words to paste")
          .accessibilityIdentifier("paste words editor")

        previewStatus
          .padding(.horizontal, 6)

        if let problem {
          Text(problem)
            .font(.subheadline)
            .foregroundStyle(Color(Palette.problem))
            .padding(.horizontal, 6)
        }

        ButtonPair {
          Button("Paste", systemImage: "doc.on.clipboard") {
            problem = nil
            if let pasted = UIPasteboard.general.string {
              text = pasted
            }
          }
          .buttonStyle(.second)
        } main: {
          Button("Import", action: performImport)
            .buttonStyle(.main)
            .disabled(!canImport)
        }
        .padding(.top, 4)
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
        Button("Done") { isEditing = false }
      }
    }
    .onChange(of: text) {
      problem = nil
      refreshPreview()
    }
    .onChange(of: words.records) {
      refreshPreview()
    }
  }

  private func refreshPreview() {
    guard !text.allSatisfy(\.isWhitespace) else {
      previewResult = nil
      return
    }
    do {
      previewResult = .success(
        try CustomWordsTransfer.parse(text: text, existing: words.records, hint: .wordList)
      )
    } catch let error as CustomWordsTransferError {
      previewResult = .failure(error)
    } catch {
      previewResult = .failure(.malformed)
    }
  }

  @ViewBuilder private var previewStatus: some View {
    if let parseErrorMessage {
      Text(parseErrorMessage)
        .font(.subheadline)
        .foregroundStyle(Color(Palette.problem))
    } else if let preview {
      if preview.toAdd.isEmpty && preview.duplicatesWithExisting > 0 {
        Text("All \(preview.duplicatesWithExisting) already in your dictionary.")
          .font(.subheadline)
          .foregroundStyle(Color(Palette.secondaryText))
      } else if preview.toAdd.isEmpty {
        Text("No words found to import.")
          .font(.subheadline)
          .foregroundStyle(Color(Palette.secondaryText))
      } else if preview.duplicatesWithExisting > 0 {
        Text("\(preview.toAdd.count) to add, \(preview.duplicatesWithExisting) already saved.")
          .font(.subheadline)
          .foregroundStyle(Color(Palette.secondaryText))
      } else {
        Text(preview.toAdd.count == 1 ? "1 word to add." : "\(preview.toAdd.count) words to add.")
          .font(.subheadline)
          .foregroundStyle(Color(Palette.secondaryText))
      }
    } else {
      Text("No words entered yet.")
        .font(.subheadline)
        .foregroundStyle(Color(Palette.secondaryText))
    }
  }

  private func performImport() {
    guard let preview, !preview.toAdd.isEmpty else { return }
    isEditing = false
    let outcome = words.importWords(preview.toAdd)
    if let errorMessage = outcome.problem {
      problem = errorMessage
      return
    }
    onImported(
      WordList.importSummary(
        added: outcome.result?.added ?? 0,
        skipped: (outcome.result?.skippedExisting ?? 0) + preview.duplicatesWithExisting
      )
    )
    dismiss()
  }
}

/// One word, and what EnviousWispr hears instead of it.
private struct WordView: View {
  let record: CustomWordRecord
  let words: OwnWordList
  private let otherDictionaryTerms: Set<String>

  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.scenePhase) private var scenePhase
  @State private var word: String
  @State private var heardAs: String
  @State private var initialAliases: [String]
  @State private var strictness: CustomWordMatchStrictness
  @State private var problem: String?
  @FocusState private var typing: Field?

  private enum Field { case word, heardAs }

  private static let matchOptions:
    [(title: LocalizedStringKey, strictness: CustomWordMatchStrictness)] = [
      ("Default", .standard),
      ("Loose", .loose),
      ("Strict", .strict),
    ]

  init(record: CustomWordRecord, words: OwnWordList) {
    self.record = record
    self.words = words
    let formatted = CustomWordsTransfer.formatAliasesForEditing(record.aliases)
    var excludedTerms: Set<String> = []
    for entry in words.records where entry.id != record.id {
      excludedTerms.insert(entry.word)
      excludedTerms.formUnion(entry.aliases)
    }
    self.otherDictionaryTerms = excludedTerms
    _word = State(initialValue: record.word)
    _heardAs = State(initialValue: formatted.text)
    _initialAliases = State(initialValue: record.aliases)
    _strictness = State(initialValue: record.strictness ?? .standard)
  }

  private var latestRecord: CustomWordRecord {
    words.records.first { $0.id == record.id } ?? record
  }

  private var initialFormattedAliases: (text: String, usesNewlineSeparation: Bool) {
    CustomWordsTransfer.formatAliasesForEditing(initialAliases)
  }

  var body: some View {
    ScrollViewReader { page in
      fields
        .onKeyboardGrowth {
          if let typing { withAnimation { page.scrollTo(typing, anchor: .bottom) } }
        }
    }
    .autocorrectionDisabled()
    .scrollContentBackground(.hidden)
    .background(Wall())
    .navigationTitle(Text(verbatim: latestRecord.word))
    .navigationBarTitleDisplayMode(.inline)
    .onChange(of: latestRecord) { _, updated in
      if heardAs.trimmingCharacters(in: .whitespacesAndNewlines) == initialFormattedAliases.text {
        heardAs = CustomWordsTransfer.formatAliasesForEditing(updated.aliases).text
        initialAliases = updated.aliases
      }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active {
        words.refresh()
      }
    }
    .toolbar {
      Button("Save") {
        let current = latestRecord
        let chosenStrictness: CustomWordMatchStrictness? =
          strictness == .standard ? nil : strictness
        let formattedInitial = initialFormattedAliases
        let trimmedHeardAs = heardAs.trimmingCharacters(in: .whitespacesAndNewlines)
        let preservedAliases: [String]? =
          trimmedHeardAs == formattedInitial.text ? current.aliases : nil
        problem = words.change(
          current,
          to: word,
          heardAs: heardAs,
          aliasesOverride: preservedAliases,
          usesNewlineAliases: formattedInitial.usesNewlineSeparation,
          strictness: chosenStrictness,
          baseAliases: initialAliases
        )
        if problem == nil { dismiss() }
      }
      .disabled(word.allSatisfy(\.isWhitespace))
    }
  }

  private var fields: some View {
    Form {
      Section {
        TextField("Name or word", text: $word)
          .focused($typing, equals: .word)
          .id(Field.word)
      } header: {
        Text("How it should be written").quiet()
      }
      .listRowBackground(Color(Palette.surface))
      Section {
        VStack(alignment: .leading, spacing: 0) {
          TextField("Envious whisper, envy us whisper", text: $heardAs, axis: .vertical)
            .accessibilityLabel("Heard as")
            .accessibilityIdentifier("heard as")
            .focused($typing, equals: .heardAs)
            .id(Field.heardAs)
          WordAliasSuggestionsRow(
            word: word,
            heardAs: $heardAs,
            usesNewlineAliases: initialFormattedAliases.usesNewlineSeparation,
            existingDictionaryTerms: otherDictionaryTerms
          )
        }
      } header: {
        Text("Heard as").quiet()
      } footer: {
        Text(
          initialFormattedAliases.usesNewlineSeparation
            ? "If EnviousWispr still writes it another way, add that here. Put each one on its own line."
            : "If EnviousWispr still writes it another way, add that here. Put a comma between two of them."
        )
        .quiet()
      }
      .listRowBackground(Color(Palette.surface))
      Section {
        if textSize.isAccessibilitySize {
          ForEach(Self.matchOptions, id: \.strictness) { option in
            Button {
              strictness = option.strictness
            } label: {
              HStack {
                Text(option.title)
                  .foregroundStyle(Color(Palette.text))
                Spacer()
                ChoiceMark(isChosen: strictness == option.strictness)
              }
              .frame(minHeight: 44)
              .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(strictness == option.strictness ? .isSelected : [])
          }
          .accessibilityElement(children: .contain)
          .accessibilityIdentifier("word strictness")
        } else {
          Picker("Match", selection: $strictness) {
            Text("Default").tag(CustomWordMatchStrictness.standard)
            Text("Loose").tag(CustomWordMatchStrictness.loose)
            Text("Strict").tag(CustomWordMatchStrictness.strict)
          }
          .pickerStyle(.segmented)
          .accessibilityIdentifier("word strictness")
        }
      } header: {
        Text("Match").quiet()
      } footer: {
        Text("Loose catches close mishearings. Strict avoids accidental matches.")
          .quiet()
      }
      .listRowBackground(Color(Palette.surface))
      if let problem {
        Text(problem).foregroundStyle(Color(Palette.problem))
          .listRowBackground(Color(Palette.surface))
      }
      Button("Delete", role: .destructive) {
        problem = words.remove([record.id])
        if problem == nil { dismiss() }
      }
      .foregroundStyle(Color(Palette.problem))
      .listRowBackground(Color(Palette.surface))
    }
  }
}

/// The words as they are saved now. Each change says what went wrong, for the page that made it.
@MainActor @Observable private final class OwnWordList {
  @ObservationIgnored private let store = CustomDictionaryStore(appGroup: appGroup)
  @ObservationIgnored private let backgroundTasks = Mutex<[Task<Void, Never>]>([])

  private(set) var records: [CustomWordRecord] = []
  private(set) var isUnreadable = false

  init() {
    #if targetEnvironment(simulator)
      seedSimulatorWordsIfNeeded()
    #endif
    refresh()
    let updates = Task { [weak self] in
      for await _ in Announcement.keyboardChanged.posts {
        self?.refresh()
      }
    }
    var tasks = [updates]
    #if targetEnvironment(simulator)
      let quickAddStream = AsyncStream<Void> { continuation in
        var token: Int32 = 0
        notify_register_dispatch("ew.simulator.quickAdd", &token, .main) { _ in
          continuation.yield()
        }
        let registered = token
        continuation.onTermination = { _ in notify_cancel(registered) }
        notify_post("ew.simulator.quickAdd.ready")
      }
      let simulatorTask = Task {
        var nextIndex = 0
        for await _ in quickAddStream {
          guard let raw = UserDefaults.standard.string(forKey: "simulatorQuickAddSpec"),
            !raw.isEmpty
          else { continue }
          let steps = raw.components(separatedBy: "|||")
          guard steps.indices.contains(nextIndex) else { continue }
          let spec = steps[nextIndex]
          nextIndex += 1
          let parts = spec.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
          let word = String(parts[0])
          let aliases: [String]? =
            parts.count > 1
            ? parts[1].split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            : nil
          let intent = AddCustomWordIntent()
          intent.word = word
          intent.heardAs = aliases
          _ = try? await intent.perform()
        }
      }
      tasks.append(simulatorTask)
    #endif
    backgroundTasks.withLock { $0 = tasks }
  }

  deinit {
    let tasks = backgroundTasks.withLock { list in
      defer { list.removeAll() }
      return list
    }
    for task in tasks {
      task.cancel()
    }
  }

  #if targetEnvironment(simulator)
    private func seedSimulatorWordsIfNeeded() {
      guard let raw = UserDefaults.standard.string(forKey: "simulatorCustomWords"),
        !raw.isEmpty,
        let store
      else { return }
      let entries: [CustomWordsTransferEntry] = raw.split(separator: ";").compactMap { chunk in
        let parts = chunk.split(separator: "=", maxSplits: 1)
        let word = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return nil }
        let aliases: [String] =
          parts.count > 1
          ? parts[1].split(separator: "|")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
          : []
        return CustomWordsTransferEntry(word: word, aliases: aliases)
      }
      guard !entries.isEmpty else { return }
      _ = try? store.importRecords(entries)
    }
  #endif

  func add(_ word: String) -> String? { save { _ = try $0.add(word: word) } }

  func change(
    _ record: CustomWordRecord,
    to word: String,
    heardAs: String,
    aliasesOverride: [String]? = nil,
    usesNewlineAliases: Bool = false,
    strictness: CustomWordMatchStrictness? = nil,
    baseAliases: [String]? = nil
  ) -> String? {
    let aliases =
      aliasesOverride
      ?? CustomWordsTransfer.parseEditedAliases(
        heardAs,
        usesNewlineSeparation: usesNewlineAliases
      )
    let current = records.first { $0.id == record.id } ?? record
    return save {
      _ = try $0.update(
        id: current.id,
        word: word,
        aliases: aliases,
        caseSensitive: current.caseSensitive,
        strictness: .some(strictness),
        preservingExternalAliasesSince: baseAliases
      )
    }
  }

  func importWords(_ entries: [CustomWordsTransferEntry]) -> (
    result: CustomWordsImportResult?, problem: String?
  ) {
    var result: CustomWordsImportResult?
    let problem = save { store in
      result = try store.importRecords(entries)
    }
    return (result, problem)
  }

  func remove(_ ids: [UUID]) -> String? {
    save { store in _ = try store.removeMany(ids: Set(ids)) }
  }

  func startOver() -> String? { save { try $0.quarantineCorruptedFile() } }

  private func save(_ change: (CustomDictionaryStore) throws -> Void) -> String? {
    var problem: String?
    do {
      guard let store else { throw CustomDictionaryError.busy }
      try change(store)
    } catch CustomDictionaryError.duplicateWord(let word) {
      problem = String(localized: "\(word) is already in your dictionary.")
    } catch {
      problem = String(localized: "That could not be saved. Try again.")
    }
    // Here, because the same problem twice does not change the page.
    if let problem { UIAccessibility.announce(problem) }
    refresh()
    return problem
  }

  func refresh() {
    do {
      let latest = try store?.readRecords() ?? []
      if latest != records {
        records = latest
      }
      if isUnreadable {
        isUnreadable = false
      }
    } catch {
      isUnreadable = true
    }
  }
}

#Preview { NavigationStack { DictionaryView() } }
