import EnviousWisprCore
import SwiftUI

/// The person's saved snippets, edited inside the Dictionary tab alongside custom words.
struct SnippetsList: View {
  @State private var store = OwnSnippetList()
  @State private var isAdding = false
  @State private var problem: String?
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    list
      .onChange(of: store.snippets) { problem = nil }
      .onAppear { store.reload(seedIfMissing: true) }
      .toolbar {
        if !store.isBlocked {
          ToolbarItem(placement: .topBarTrailing) {
            Button("Add snippet", systemImage: "plus") { isAdding = true }
          }
        }
      }
      .sheet(isPresented: $isAdding) {
        ClosableSheet {
          SnippetEditView(store: store, snippet: nil)
        }
      }
  }

  private var list: some View {
    List {
      about
      switch store.readIssue {
      case .corrupted:
        corruptedRecovery
      case .newerVersion(let version):
        newerVersionNotice(version)
      case nil:
        keywordRow
        if let problem {
          Text(problem).foregroundStyle(Color(Palette.problem)).bareListRow()
        }
        if store.snippets.isEmpty {
          emptyState
        } else {
          ForEach(store.snippets) { snippet in
            NavigationLink {
              SnippetEditView(store: store, snippet: snippet)
            } label: {
              SnippetRowContent(snippet: snippet)
            }
            .cardListRow()
          }
          .onDelete { offsets in
            problem = store.remove(offsets.map { store.snippets[$0].id })
          }
        }
      }
    }
    .listStyle(.plain)
    .environment(\.defaultMinListRowHeight, 1)
  }

  private var about: some View {
    Text("Say a few words and longer saved text is typed.")
      .foregroundStyle(Color(Palette.secondaryText))
      .bareListRow()
  }

  private var keywordRow: some View {
    Group {
      NavigationLink {
        SnippetKeywordView(store: store)
      } label: {
        let layout =
          textSize.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
          : AnyLayout(HStackLayout())
        layout {
          Text("Keyword").font(.headline)
          if !textSize.isAccessibilitySize { Spacer() }
          Text(verbatim: store.keyword)
            .foregroundStyle(Color(Palette.secondaryText))
        }
      }
      .cardListRow()
      Text("For example, say \"\(store.keyword) my email\" and the saved text is pasted.")
        .font(.footnote)
        .foregroundStyle(Color(Palette.secondaryText))
        .bareListRow()
    }
  }

  private var emptyState: some View {
    VStack(spacing: 10) {
      if !textSize.isAccessibilitySize {
        Image(systemName: "text.quote")
          .font(.system(size: 28, weight: .semibold))
          .foregroundStyle(Color(Palette.accent))
          .frame(width: 68, height: 68)
          .background(Color(Palette.tint), in: .circle)
          .accessibilityHidden(true)
          .padding(.bottom, 4)
      }
      Text("No snippets yet")
        .font(.headline(22, like: .title2))
        .accessibilityAddTraits(.isHeader)
      Text("Save an email address, link, or reply you type often.")
        .foregroundStyle(Color(Palette.secondaryText))
      Button("Add snippet") { isAdding = true }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(Color(Palette.button))
        .fontWeight(.semibold)
        .frame(minHeight: 44)
        .padding(.top, 4)
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity)
    .padding(.vertical, 12)
    .cardListRow()
  }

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
}

private struct SnippetRowContent: View {
  let snippet: Snippet
  @Environment(\.dynamicTypeSize) private var textSize

  private var isExample: Bool { SnippetStarters.isUneditedExample(snippet) }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      let header =
        textSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
      header {
        Text(verbatim: snippet.trigger).font(.headline)
        if isExample { Chip(text: "Example") }
      }
      Text(verbatim: snippet.expansion)
        .font(.subheadline)
        .foregroundStyle(Color(Palette.secondaryText))
        .lineLimit(2)
    }
  }
}

private struct SnippetEditView: View {
  let store: OwnSnippetList
  let snippet: Snippet?

  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var textSize
  @State private var trigger: String
  @State private var expansion: String
  @State private var problem: String?
  @FocusState private var typing: Field?

  private enum Field { case trigger, expansion }

  init(store: OwnSnippetList, snippet: Snippet?) {
    self.store = store
    self.snippet = snippet
    _trigger = State(initialValue: snippet?.trigger ?? "")
    _expansion = State(initialValue: snippet?.expansion ?? "")
  }

  private var canSave: Bool {
    !trigger.allSatisfy(\.isWhitespace) && !expansion.allSatisfy(\.isWhitespace)
  }

  private var triggerPreview: String {
    let trimmed = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? "my email" : trimmed
  }

  var body: some View {
    ScrollViewReader { page in
      fields
        .onKeyboardGrowth {
          if let typing { withAnimation { page.scrollTo(typing, anchor: .bottom) } }
        }
        .onChange(of: trigger) { problem = nil }
        .onChange(of: expansion) { problem = nil }
        .onChange(of: problem) {
          if problem != nil { withAnimation { page.scrollTo("problem", anchor: .center) } }
        }
    }
    .autocorrectionDisabled()
    .scrollDismissesKeyboard(.interactively)
    .scrollContentBackground(.hidden)
    .background(Wall())
    .navigationTitle(snippet.map { Text(verbatim: $0.trigger) } ?? Text("New snippet"))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save") {
          typing = nil
          if let snippet {
            problem = store.update(snippet, trigger: trigger, expansion: expansion)
          } else {
            problem = store.add(trigger: trigger, expansion: expansion)
          }
          if problem == nil { dismiss() }
        }
        .disabled(!canSave)
      }
      ToolbarItemGroup(placement: .keyboard) {
        Spacer()
        Button("Done") { typing = nil }
      }
    }
  }

  private var fields: some View {
    Form {
      Section {
        TextField(
          "my email", text: $trigger,
          prompt: Text("my email").foregroundStyle(Color(Palette.secondaryText))
        )
        .accessibilityLabel("Speak")
        .accessibilityIdentifier("snippet trigger")
        .focused($typing, equals: .trigger)
        .id(Field.trigger)
        .frame(minHeight: 44)
      } header: {
        Text("Speak").quiet()
      } footer: {
        if let problem {
          Text(problem)
            .foregroundStyle(Color(Palette.problem))
            .id("problem")
        } else {
          Text("Say \"\(store.keyword) \(triggerPreview)\" to paste this snippet.").quiet()
        }
      }
      .listRowBackground(Color(Palette.surface))

      Section {
        TextEditor(text: $expansion)
          .frame(minHeight: 140)
          .scrollContentBackground(.hidden)
          .accessibilityLabel("Paste")
          .accessibilityIdentifier("snippet expansion")
          .focused($typing, equals: .expansion)
          .id(Field.expansion)

        let buttons =
          textSize.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
          : AnyLayout(HStackLayout(spacing: 10))
        buttons {
          Button("Today's date") { appendFillIn(SnippetPlaceholder.date.token) }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(Color(Palette.accent))
            .frame(minHeight: 44)
          Button("Time now") { appendFillIn(SnippetPlaceholder.time.token) }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(Color(Palette.accent))
            .frame(minHeight: 44)
        }
      } header: {
        Text("Paste").quiet()
      } footer: {
        Text(
          "Today's date and time fill in when you dictate. Everything else is pasted as written, and AI polish never rewrites it."
        )
        .quiet()
      }
      .listRowBackground(Color(Palette.surface))

      if let snippet {
        Button("Delete", role: .destructive) {
          problem = store.remove([snippet.id])
          if problem == nil { dismiss() }
        }
        .foregroundStyle(Color(Palette.problem))
        .listRowBackground(Color(Palette.surface))
      }
    }
  }

  private func appendFillIn(_ token: String) {
    if !expansion.isEmpty, let last = expansion.last, !last.isWhitespace {
      expansion.append(" ")
    }
    expansion.append(token)
  }
}

private struct SnippetKeywordView: View {
  let store: OwnSnippetList

  @Environment(\.dismiss) private var dismiss
  @State private var keyword: String
  @State private var problem: String?

  init(store: OwnSnippetList) {
    self.store = store
    _keyword = State(initialValue: store.keyword)
  }

  var body: some View {
    Form {
      Section {
        TextField(
          SnippetVocabulary.defaultKeyword, text: $keyword,
          prompt: Text(verbatim: SnippetVocabulary.defaultKeyword)
            .foregroundStyle(Color(Palette.secondaryText))
        )
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .accessibilityLabel("Keyword")
        .accessibilityIdentifier("snippet keyword")
        .frame(minHeight: 44)
      } header: {
        Text("Spoken before every snippet").quiet()
      } footer: {
        Text(
          "Say this single word right before the words for a snippet. Leave blank to reset to \(SnippetVocabulary.defaultKeyword)."
        )
        .quiet()
      }
      .listRowBackground(Color(Palette.surface))

      if let problem {
        Text(problem)
          .foregroundStyle(Color(Palette.problem))
          .listRowBackground(Color(Palette.surface))
      }
    }
    .scrollContentBackground(.hidden)
    .background(Wall())
    .navigationTitle("Keyword")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save") {
          problem = store.setKeyword(keyword)
          if problem == nil { dismiss() }
        }
      }
    }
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
    } catch {
      problem = String(localized: "That could not be saved. Try again.")
    }
    if let problem { UIAccessibility.announce(problem) }
    reload(seedIfMissing: false)
    return problem
  }
}

#Preview {
  NavigationStack {
    SnippetsList()
      .background(Wall())
      .navigationTitle("Dictionary")
  }
}
