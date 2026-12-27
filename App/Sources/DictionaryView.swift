import EnviousWisprCore
import SwiftUI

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
private struct WordList: View {
  @State private var words = OwnWordList()
  @State private var newWord = ""
  @State private var problem: String?
  @FocusState private var isAdding: Bool
  @Environment(\.dynamicTypeSize) private var textSize

  private var isBlank: Bool { newWord.allSatisfy(\.isWhitespace) }

  var body: some View {
    ScrollViewReader { page in
      list
        .onKeyboardGrowth {
          // In the largest text the row is stacked, and its field is at the top of it.
          let anchor: UnitPoint = textSize.isAccessibilitySize ? .top : .bottom
          if isAdding { withAnimation { page.scrollTo("new word", anchor: anchor) } }
        }
    }
    // It may have been about a word that was changed or deleted on its page.
    .onChange(of: words.records) { problem = nil }
    // Or iOS brings the keyboard back up when the person returns from a word.
    .onDisappear { isAdding = false }
  }

  private var list: some View {
    List {
      about
      if words.isUnreadable {
        startOver
      } else {
        addRow
        if words.records.isEmpty { example }
        ForEach(words.records) { record in
          NavigationLink {
            WordView(record: record, words: words)
          } label: {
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
          .cardListRow()
        }
        .onDelete { rows in problem = words.remove(rows.map { words.records[$0].id }) }
      }
    }
    .listStyle(.plain)
    .environment(\.defaultMinListRowHeight, 1)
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
    problem = words.add(newWord)
    if problem == nil { newWord = "" }
    isAdding = true
  }
}

/// One word, and what EnviousWispr hears instead of it.
private struct WordView: View {
  let record: CustomWordRecord
  let words: OwnWordList

  @Environment(\.dismiss) private var dismiss
  @State private var word: String
  @State private var heardAs: String
  @State private var problem: String?
  @FocusState private var typing: Field?

  private enum Field { case word, heardAs }

  init(record: CustomWordRecord, words: OwnWordList) {
    self.record = record
    self.words = words
    _word = State(initialValue: record.word)
    _heardAs = State(initialValue: record.aliases.joined(separator: ", "))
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
    .navigationTitle(Text(verbatim: record.word))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      Button("Save") {
        problem = words.change(record, to: word, heardAs: heardAs)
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
        TextField("Envious whisper, envy us whisper", text: $heardAs, axis: .vertical)
          .accessibilityLabel("Heard as")
          .accessibilityIdentifier("heard as")
          .focused($typing, equals: .heardAs)
          .id(Field.heardAs)
      } header: {
        Text("Heard as").quiet()
      } footer: {
        Text(
          "If EnviousWispr still writes it another way, add that here. Put a comma between two of them."
        )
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

  private(set) var records: [CustomWordRecord] = []
  private(set) var isUnreadable = false

  init() { refresh() }

  func add(_ word: String) -> String? { save { _ = try $0.add(word: word) } }

  func change(_ record: CustomWordRecord, to word: String, heardAs: String) -> String? {
    save {
      _ = try $0.update(
        id: record.id, word: word,
        aliases: heardAs.split(whereSeparator: { ",\n".contains($0) }).map(String.init),
        caseSensitive: record.caseSensitive)
    }
  }

  func remove(_ ids: [UUID]) -> String? {
    save { store in for id in ids { try store.remove(id: id) } }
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

  private func refresh() {
    do {
      records = try store?.readRecords() ?? []
      isUnreadable = false
    } catch {
      isUnreadable = true
    }
  }
}

#Preview { NavigationStack { DictionaryView() } }
