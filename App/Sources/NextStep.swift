import EnviousWisprCore
import EnviousWisprDictation
import EnviousWisprModels
import SwiftUI

/// The one thing still to be done, on the first page: the language before the keyboard, EG-1 after
/// both, or an incomplete AI polish reminder when no other setup card is showing. Nothing once all
/// is done.
struct NextStep: View {
  let isKeyboardReady: Bool
  var refreshToken = 0
  let openPolish: () -> Void

  @AppStorage(FirstRun.key) private var firstRun = FirstRun.finished
  @AppStorage(EG1SetupCard.dismissedKey) private var isDismissed = false
  /// Nil until the Keychain has answered. Whoever saved a key chose for themselves.
  @State private var hasNoKey: Bool?
  @State private var polishStatus: PolishSetup.SetupStatus?
  @State private var dismissedEpisode: String?
  private let languages = LanguageList.app
  private let choice = OnDevicePolish.choice
  private let download = ModelDownload.eg1

  private var isShowingEG1Card: Bool {
    ModelOffer.isOn && !isDismissed
      && (choice.choice != nil
        || (hasNoKey == true && PolishSettings(appGroup: appGroup)?.provider == nil))
  }

  private var activeBannerStatus: PolishSetup.SetupStatus? {
    guard !isShowingEG1Card, let polishStatus,
      let episodeKey = polishStatus.episodeKey,
      episodeKey != dismissedEpisode
    else { return nil }
    if polishStatus.unreadable != nil { return polishStatus }
    guard hasNoKey != nil else { return nil }
    return polishStatus
  }

  var body: some View {
    Group {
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
      } else if isShowingEG1Card {
        EG1SetupCard(isDismissed: isDismissed, hasNoKey: hasNoKey, openPolish: openPolish)
      } else if let status = activeBannerStatus {
        PolishSetupBanner(status: status, openPolish: openPolish) {
          let episodeKey = status.episodeKey
          PolishSetup.dismissEpisode(episodeKey, in: UserDefaults(suiteName: appGroup))
          dismissedEpisode = episodeKey
        }
      } else {
        // A row of no height while the Keychain answers or when nothing is pending, so `.task`
        // still runs inside the List.
        Color.clear.frame(height: 0)
          .listRowInsets(EdgeInsets())
          .listRowSeparator(.hidden)
          .listRowBackground(Color.clear)
          .accessibilityHidden(true)
      }
    }
    .task(id: refreshToken) { await refreshChecks() }
    .task {
      let changes = NotificationCenter.default.notifications(
        named: PolishSetup.didChangeNotification)
      for await _ in changes { await refreshChecks() }
    }
  }

  private func refreshChecks() async {
    let suite = UserDefaults(suiteName: appGroup)
    dismissedEpisode = PolishSetup.dismissedEpisode(in: suite)
    let keys = PolishKeys(appGroup: appGroup)
    let noKey = await PolishSetup.cloudKeyAbsence(keys: keys)
    let status = await PolishSetup.currentStatus(
      settings: PolishSettings(appGroup: appGroup),
      keys: keys,
      defaults: suite)
    hasNoKey = noKey
    polishStatus = status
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
