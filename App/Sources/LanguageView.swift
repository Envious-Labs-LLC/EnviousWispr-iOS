import EnviousWisprDictation
import SwiftUI

extension LanguageList {
  /// One for the app, so a download goes on and keeps its state when its page is left.
  static let app = LanguageList(choice: DictationSetup.choice, source: DictationSetup.languages)
}

/// Shown on the first screen only while the language in use is not ready.
struct LanguageStep: View {
  private let languages = LanguageList.app

  var body: some View {
    Card {
      Text("Speech language").font(.headline).accessibilityAddTraits(.isHeader)
      let name = languages.current.nameInApp
      switch languages.need {
      case .nothing:
        EmptyView()
      case .unsupported:
        Text("Speech to text is not available for \(name) yet. Choose the language you speak.")
        NavigationLink("Choose a language") { LanguageView() }
          .buttonStyle(.second)
      case .download:
        Text("Apple's speech files for \(name) need to download once. Best on Wi-Fi.")
        button("Download")
      case .downloading(let progress):
        ProgressView(value: progress) { Text("Downloading from Apple") }
      case .failed(let problem):
        Text(problem.explanation).foregroundStyle(Color(Palette.problem))
        button("Try again")
      }
    }
  }

  private func button(_ title: LocalizedStringKey) -> some View {
    Button(title) { Task { await languages.download(languages.current) } }
      .buttonStyle(.second)
  }
}

/// The languages the person speaks, and which one dictation listens in.
struct LanguageView: View {
  private let languages = LanguageList.app
  @State private var isAdding = false
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    Form {
      Section {
        ForEach(languages.yours, id: \.bcp47) { locale in
          row(locale)
        }
        .onDelete { rows in
          let gone = rows.map { languages.yours[$0] }
          Task { for locale in gone { await languages.remove(locale) } }
        }
        .deleteDisabled(!languages.canRemove)
        // Beside the others, or large text puts it far below the note.
        if languages.hasRoom {
          let add = Button("Add a language", systemImage: "plus") { isAdding = true }
          // In the largest text the plus steps back, or the second line starts under it.
          if textSize.isAccessibilitySize { add.labelStyle(.titleOnly) } else { add }
        }
      } header: {
        Text("You speak").quiet()
      } footer: {
        Text(
          "Tap a language to dictate in it. Up to 3. Swipe to remove one. Apple's speech files download once for each language, best on Wi-Fi. Typing and autocorrect stay in English."
        )
        .quiet()
      }
      .listRowBackground(Color(Palette.surface))
    }
    .scrollContentBackground(.hidden)
    .background(Wall())
    .navigationTitle("Speech language")
    .navigationBarTitleDisplayMode(.inline)
    .navigationDestination(isPresented: $isAdding) { AddLanguageView() }
    .task { await languages.refresh() }
  }

  private func row(_ locale: Locale) -> some View {
    let isCurrent = locale.bcp47 == languages.current.bcp47
    return Button {
      Task { await languages.use(locale) }
    } label: {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 4) {
          Text(verbatim: locale.nameInApp).foregroundStyle(Color(Palette.text))
          if languages.hasRead { state(of: locale) }
        }
        Spacer(minLength: 0)
        ChoiceMark(isChosen: isCurrent)
      }
    }
    .accessibilityAddTraits(isCurrent ? .isSelected : [])
  }

  @ViewBuilder private func state(of locale: Locale) -> some View {
    switch languages.need(of: locale) {
    case .nothing, .unsupported:
      EmptyView()
    case .download:
      Text("Download").font(.footnote).foregroundStyle(Color(Palette.accent))
    case .downloading(let progress):
      ProgressView(value: progress)
      Text("Downloading from Apple").font(.footnote)
        .foregroundStyle(Color(Palette.secondaryText))
    case .failed(let problem):
      Text(problem.explanation).font(.footnote).foregroundStyle(Color(Palette.problem))
      Text("Try again").font(.footnote).foregroundStyle(Color(Palette.accent))
    }
  }
}

/// Every other language Apple can write on this iPhone.
private struct AddLanguageView: View {
  private let languages = LanguageList.app
  @Environment(\.dismiss) private var dismiss
  @State private var search = ""
  @State private var isShown = false

  var body: some View {
    List {
      Section {
        ForEach(found, id: \.bcp47) { locale in
          Button {
            add(locale)
          } label: {
            row(locale)
          }
        }
        .listRowBackground(Color(Palette.surface))
      } header: {
        // A tap on a language here downloads it at once. Gone while searching: at large text
        // it pushes the first result under the keyboard.
        if search.isEmpty { Text("Downloads are best on Wi-Fi.").quiet() }
      }
    }
    .overlay {
      if languages.hasRead, !search.isEmpty, found.isEmpty {
        ContentUnavailableView.search(text: search)
      }
    }
    .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
    .autocorrectionDisabled()
    .scrollContentBackground(.hidden)
    .background(Wall())
    .navigationTitle("Add a language")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear { isShown = true }
    .onDisappear { isShown = false }
  }

  private var found: [Locale] {
    let yours = Set(languages.yours.map(\.bcp47))
    return languages.supported
      .filter { locale in
        !yours.contains(locale.bcp47)
          && (search.isEmpty || locale.nameInApp.localizedStandardContains(search)
            || locale.ownName.localizedStandardContains(search))
      }
      .sorted { $0.nameInApp.localizedStandardCompare($1.nameInApp) == .orderedAscending }
  }

  private func row(_ locale: Locale) -> some View {
    let need = languages.need(of: locale)
    return VStack(alignment: .leading, spacing: 4) {
      // Side by side, large text has no room.
      ViewThatFits(in: .horizontal) {
        HStack {
          name(locale)
          Spacer()
          remark(need)
        }
        VStack(alignment: .leading) {
          name(locale)
          remark(need)
        }
      }
      if case .failed(let problem) = need {
        Text(problem.explanation).font(.footnote).foregroundStyle(Color(Palette.problem))
      }
      if case .downloading(let progress) = need {
        ProgressView(value: progress)
      }
    }
  }

  private func name(_ locale: Locale) -> some View {
    Text(verbatim: locale.nameInApp).foregroundStyle(Color(Palette.text))
  }

  private func remark(_ need: LanguageList.Need) -> some View {
    switch need {
    case .nothing:
      Text("Downloaded").foregroundStyle(Color(Palette.secondaryText))
    case .download, .unsupported:
      Text("Download").foregroundStyle(Color(Palette.accent))
    case .downloading:
      Text("Downloading").foregroundStyle(Color(Palette.secondaryText))
    case .failed:
      Text("Try again").foregroundStyle(Color(Palette.accent))
    }
  }

  /// It downloads when it has to, also when the person leaves this page meanwhile.
  private func add(_ locale: Locale) {
    Task {
      // With three languages there is nothing more to do here.
      if await languages.use(locale) || !languages.hasRoom {
        if isShown { dismiss() }
      } else if let problem = languages.problems[locale.bcp47] {
        UIAccessibility.announce(problem.explanation)
      }
    }
  }
}

extension DownloadProblem {
  var explanation: String {
    switch self {
    case .offline: String(localized: "No internet connection. Connect and try again.")
    case .noSpace:
      String(localized: "Not enough free space on this iPhone. Make room and try again.")
    case .stalled:
      String(
        localized: "The download is not moving. Check your internet connection and try again.")
    case .other: String(localized: "The download did not finish. Try again later.")
    }
  }
}

#Preview { NavigationStack { LanguageView() } }
