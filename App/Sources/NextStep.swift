import EnviousWisprCore
import EnviousWisprDictation
import EnviousWisprModels
import SwiftUI

/// The one thing still to be done, on the first page: the language before the keyboard, and EG-1
/// after both. Nothing once all is done.
struct NextStep: View {
  let isKeyboardReady: Bool
  let openPolish: () -> Void

  @AppStorage(FirstRun.key) private var firstRun = FirstRun.finished
  @AppStorage(EG1SetupCard.dismissedKey) private var isDismissed = false
  /// Nil until the Keychain has answered. Whoever saved a key chose for themselves.
  @State private var hasNoKey: Bool?
  private let languages = LanguageList.app
  private let choice = OnDevicePolish.choice
  private let download = ModelDownload.eg1

  var body: some View {
    if languages.need != .nothing {
      language
    } else if !isKeyboardReady {
      StepRow(symbol: "keyboard", title: Text("Speak in your other apps")) {
        Button {
          firstRun = .pending
        } label: {
          Text("Turn on the keyboard").stepAction()
        }
        .buttonStyle(.borderless)
        .fontWeight(.semibold)
      }
      .cardListRow()
    } else {
      // A row of no height while the Keychain answers: an empty view would never ask it.
      if hasNoKey == nil {
        Color.clear.frame(height: 0)
          .listRowInsets(EdgeInsets())
          .listRowSeparator(.hidden)
          .listRowBackground(Color.clear)
          .task { hasNoKey = await EG1SetupCard.noKeyIsSaved() }
      }
      EG1SetupCard(isDismissed: isDismissed, hasNoKey: hasNoKey, openPolish: openPolish)
    }
  }

  private var language: some View {
    let name = languages.current.nameInApp
    return StepRow(symbol: "character.bubble", title: Text("Speech language: \(name)")) {
      switch languages.need {
      case .nothing:
        EmptyView()
      case .unsupported:
        Text("Speech to text is not available for \(name) yet. Choose the language you speak.")
          .stepNote()
        NavigationLink(value: HomePlace.languages) { Text("Choose a language").stepAction() }
          .buttonStyle(.borderless)
          .fontWeight(.semibold)
      case .download:
        Text("Apple's speech files for \(name) need to download once. Best on Wi-Fi.").stepNote()
        action("Download")
      case .downloading(let progress):
        ProgressView(value: progress) { Text("Downloading from Apple").stepNote() }
      case .failed(let problem):
        Text(problem.explanation).font(.subheadline).foregroundStyle(Color(Palette.problem))
        action("Try again")
      }
    }
    .cardListRow()
  }

  private func action(_ title: LocalizedStringKey) -> some View {
    Button {
      Task { await languages.download(languages.current) }
    } label: {
      Text(title).stepAction()
    }
    .buttonStyle(.borderless)
    .fontWeight(.semibold)
  }
}

/// A symbol, what there is to do, and the way to do it.
struct StepRow<Content: View>: View {
  @Environment(\.dynamicTypeSize) private var textSize
  let symbol: String
  let title: Text
  @ViewBuilder let content: Content

  var body: some View {
    HStack(alignment: .top, spacing: CardSymbol.gap) {
      if !textSize.isAccessibilitySize { CardSymbol(name: symbol) }
      VStack(alignment: .leading, spacing: 6) {
        title.font(.headline).accessibilityAddTraits(.isHeader)
        content
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

extension Text {
  /// The words of a step's button: the accent colour, so that they do not read as a second heading,
  /// wrapped lines that start where the heading does, and at least 44 points to tap around one line
  /// without taking more room in the card.
  fileprivate func stepAction() -> some View {
    foregroundStyle(Color(Palette.accent))
      .multilineTextAlignment(.leading)
      .padding(.vertical, 12).contentShape(.rect).padding(.vertical, -12)
  }
}

extension Text {
  fileprivate func stepNote() -> some View {
    font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
  }
}
