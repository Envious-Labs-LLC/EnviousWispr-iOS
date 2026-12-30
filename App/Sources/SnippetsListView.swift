import EnviousWisprCore
import SwiftUI

/// The person's snippets, each drawn as what they say and what they get.
struct SnippetsList: View {
  @State private var store = OwnSnippetList()
  /// The words a new snippet begins with, while its page is open.
  @State private var adding: NewSnippet?
  @State private var isChangingKeyword = false
  @State private var problem: String?
  @Environment(\.dynamicTypeSize) private var textSize

  private struct NewSnippet: Identifiable {
    let trigger: String
    var id: String { trigger }
  }

  var body: some View {
    list
      .onChange(of: store.snippets) { problem = nil }
      .onAppear { store.reload(seedIfMissing: true) }
      .toolbar {
        if !store.isBlocked {
          ToolbarItem(placement: .topBarTrailing) {
            Button("Add snippet", systemImage: "plus") { adding = NewSnippet(trigger: "") }
          }
        }
      }
      .sheet(item: $adding) { new in
        ClosableSheet { SnippetEditView(store: store, snippet: nil, trigger: new.trigger) }
      }
      .sheet(isPresented: $isChangingKeyword) {
        ClosableSheet { SnippetKeywordView(store: store) }
          .presentationDetents([.medium, .large])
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
        if let problem {
          Text(problem).foregroundStyle(Color(Palette.problem)).bareListRow()
        }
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
    _expansion = State(initialValue: FillIn.shown(snippet?.expansion ?? ""))
  }

  private var written: String { FillIn.written(expansion) }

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
          Button("Delete", role: .destructive, action: delete)
            .buttonStyle(.second)
            .foregroundStyle(Color(Palette.problem))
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
      let whole = FillIn.withoutBroken(now)
      if whole != now { expansion = whole }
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
    HStack(spacing: 10) {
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
      HStack(spacing: 8) {
        fillIn("Date", .date)
        fillIn("Time", .time)
      }
    }
    .padding(16)
    .background(Color(Palette.field), in: RoundedRectangle.card)
  }

  private func fillIn(_ title: LocalizedStringKey, _ placeholder: SnippetPlaceholder) -> some View {
    Button(title, systemImage: placeholder == .date ? "calendar" : "clock") {
      expansion.replaceSelection(&selection, with: FillIn.token(placeholder))
    }
    .font(.subheadline.weight(.semibold))
    .foregroundStyle(Color(Palette.accent))
    .padding(.horizontal, 14)
    .frame(minHeight: 44)
    .background(Color(Palette.tint), in: .capsule)
    .buttonStyle(.plain)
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

/// The date and the time in a snippet, shown as they are now and kept as what fills them in.
private enum FillIn {
  /// Which one a stretch of the text stands for. What is typed after it is plain text again.
  struct Key: CodableAttributedStringKey {
    typealias Value = String
    static let name = "enviouswispr.fillIn"
    static let inheritedByAddedText = false
  }

  static func token(_ placeholder: SnippetPlaceholder) -> AttributedString {
    var token = AttributedString(shape(placeholder))
    token[Key.self] = placeholder.rawValue
    token.foregroundColor = Color(Palette.accent)
    token.backgroundColor = Color(Palette.tint)
    return token + AttributedString(" ")
  }

  private static func shape(_ placeholder: SnippetPlaceholder) -> String {
    SnippetPlaceholder.resolve(placeholder.token, using: .current())
  }

  static func shown(_ text: String) -> AttributedString {
    var shown = AttributedString()
    var rest = Substring(text)
    while true {
      let next = SnippetPlaceholder.allCases
        .compactMap { kind in rest.range(of: kind.token).map { (kind, $0) } }
        .min { $0.1.lowerBound < $1.1.lowerBound }
      guard let (kind, range) = next else { break }
      shown += AttributedString(rest[..<range.lowerBound])
      var one = AttributedString(shape(kind))
      one[Key.self] = kind.rawValue
      one.foregroundColor = Color(Palette.accent)
      one.backgroundColor = Color(Palette.tint)
      shown += one
      rest = rest[range.upperBound...]
    }
    return shown + AttributedString(rest)
  }

  static func written(_ text: AttributedString) -> String {
    text.runs[Key.self].reduce(into: "") { written, run in
      if let kind = run.0.flatMap(SnippetPlaceholder.init) {
        written += kind.token
      } else {
        written += String(text[run.1].characters)
      }
    }
  }

  /// One tap on delete takes a date away whole: what is left of it would no longer fill in.
  static func withoutBroken(_ text: AttributedString) -> AttributedString {
    var whole = text
    for (kind, range) in text.runs[Key.self].reversed() {
      guard let kind = kind.flatMap(SnippetPlaceholder.init) else { continue }
      if String(text[range].characters) != shape(kind) { whole.removeSubrange(range) }
    }
    return whole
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
