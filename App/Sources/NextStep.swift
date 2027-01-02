import EnviousWisprCore
import EnviousWisprDictation
import EnviousWisprModels
import SwiftUI

/// The one thing still to be done, on the first page: the language before the keyboard, EG-1 after
/// both, an incomplete AI polish reminder when no other setup card is showing, or the one-time
/// GitHub star card once setup is done. Nothing once all is answered.
struct NextStep: View {
  let isKeyboardReady: Bool
  var refreshToken = 0
  let deliveredItems: [DictationHistoryItem]?
  let openPolish: () -> Void

  @AppStorage(FirstRun.key) private var firstRun = FirstRun.finished
  @AppStorage(EG1SetupCard.dismissedKey) private var isDismissed = false
  /// Nil until the Keychain has answered. Whoever saved a key chose for themselves.
  @State private var hasNoKey: Bool?
  @State private var polishStatus: PolishSetup.SetupStatus?
  @State private var dismissedEpisode: String?
  @State private var starCardWords: Int?
  private let languages = LanguageList.app
  private let choice = OnDevicePolish.choice
  private let download = ModelDownload.eg1

  init(
    isKeyboardReady: Bool,
    refreshToken: Int = 0,
    deliveredItems: [DictationHistoryItem]?,
    openPolish: @escaping () -> Void
  ) {
    #if targetEnvironment(simulator)
      _ = Self.simulatorStarCardReset
    #endif
    self.isKeyboardReady = isKeyboardReady
    self.refreshToken = refreshToken
    self.deliveredItems = deliveredItems
    self.openPolish = openPolish
  }

  private struct SyncTrigger: Equatable {
    let refreshToken: Int
    let deliveredIDs: [UUID]?
    let isKeyboardReady: Bool
    let isDismissed: Bool
    let isLanguageReady: Bool
  }

  private var syncTrigger: SyncTrigger {
    SyncTrigger(
      refreshToken: refreshToken,
      deliveredIDs: deliveredItems?.map(\.id),
      isKeyboardReady: isKeyboardReady,
      isDismissed: isDismissed,
      isLanguageReady: languages.need == .nothing)
  }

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

  private var isSetupComplete: Bool {
    languages.need == .nothing && isKeyboardReady && !isShowingEG1Card
      && activeBannerStatus == nil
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
      } else if hasNoKey != nil, polishStatus != nil, deliveredItems != nil,
        let starCardWords, isSetupComplete
      {
        StarPartyCardView(words: starCardWords, onOutcome: dismissStarCard)
          .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
          .listRowSeparator(.hidden)
          .listRowBackground(Color.clear)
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
    .task(id: syncTrigger) { await refreshChecks() }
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
    guard !Task.isCancelled else { return }
    hasNoKey = noKey
    polishStatus = status
    updateStarCard()
  }

  private func dismissStarCard(_ outcome: StarPartyLedger.Outcome) {
    let ledger = StarPartyLedger()
    guard !ledger.hasShown else {
      starCardWords = nil
      return
    }
    ledger.record(outcome)
    starCardWords = nil
  }

  private func updateStarCard() {
    guard hasNoKey != nil, polishStatus != nil, let deliveredItems else {
      starCardWords = nil
      return
    }
    let ledger = StarPartyLedger()
    guard !ledger.hasShown else {
      starCardWords = nil
      return
    }

    let setupComplete = isSetupComplete
    #if targetEnvironment(simulator)
      if setupComplete, UserDefaults.standard.bool(forKey: "simulatorStarCard"),
        (ledger.progress?.dictations ?? 0) < StarPartyLedger.dictationsNeeded
      {
        seedSimulatorStarCard(in: ledger)
      }
    #endif

    let synced = deliveredItems.map {
      (
        id: $0.id,
        startedAt: $0.record.createdAt,
        completedAt: $0.record.completedAt,
        wordCount: StarPartyLedger.wordCount(in: $0.displayText)
      )
    }
    let isEligible = ledger.sync(delivered: synced, isSetupComplete: setupComplete)
    let currentWords = synced.reduce(0) { $0 + $1.wordCount }
    starCardWords =
      isEligible ? ledger.displayWords(currentDeliveredWordCount: currentWords) : nil
  }

  #if targetEnvironment(simulator)
    private static let simulatorStarCardReset: Void = {
      guard UserDefaults.standard.bool(forKey: "simulatorStarCardReset") else { return }
      UserDefaults.standard.removeObject(forKey: StarPartyLedger.outcomeKey)
      UserDefaults.standard.removeObject(forKey: StarPartyLedger.progressKey)
    }()

    private func seedSimulatorStarCard(in ledger: StarPartyLedger) {
      let base = Date(timeIntervalSinceNow: -4 * 86_400)
      let day: TimeInterval = 86_400
      let items: [(id: UUID, startedAt: Date, completedAt: Date?, wordCount: Int)] =
        (0..<StarPartyLedger.dictationsNeeded).map { index in
          let dayOffset = Double(min(index, 3)) * day
          let startedAt = base.addingTimeInterval(dayOffset + Double(index) * 600)
          return (
            id: UUID(),
            startedAt: startedAt,
            completedAt: startedAt + 3,
            wordCount: 124
          )
        }
      ledger.sync(delivered: items, isSetupComplete: true)
    }
  #endif

  private var language: some View {
    let name = languages.current.nameInApp
    return StepRow(symbol: "character.bubble", title: Text("Speech language: \(name)")) {
      switch languages.need {
      case .nothing:
        EmptyView()
      case .unsupported:
        Text("Speech to text is not available for \(name) yet.")
          .stepNote()
        NavigationLink(value: HomePlace.languages) { Text("Choose a language").stepAction() }
          .buttonStyle(.borderless)
          .fontWeight(.semibold)
      case .download:
        Text("Needs a one-time speech download from Apple. Best on Wi-Fi.").stepNote()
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
      .frame(minWidth: 44, maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 12).contentShape(.rect).padding(.vertical, -12)
  }
}

extension Text {
  fileprivate func stepNote() -> some View {
    font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
  }
}
