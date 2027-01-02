import EnviousWisprCore
import EnviousWisprDictation
import EnviousWisprModels
import SwiftUI

private enum PendingProviderAction {
  case provider(CloudPolishProvider)
  case off
  case eg1
}

/// How spoken words are written: AI polish by EG-1 on this iPhone or by a company with the
/// person's own key, one of them or none, and the cleanup switch. Each choice is saved as it is
/// made, and the keyboard uses it from the next dictation.
struct PolishView: View {
  @State private var setup = PolishSetup.ofTheApp()
  @State private var pendingAction: PendingProviderAction?
  @Environment(\.accessibilityReduceMotion) private var reducesMotion
  @FocusState private var isTypingKey: Bool
  private static let saveKeyRow = "save key"
  private let eg1 = OnDevicePolish.choice

  /// What AI polish sends, said the same way on the question, under the choice and in Help. A
  /// matched entry also takes the spellings saved under “Heard as”, whether they were said or not.
  static func whatGoes(to receiver: String) -> String {
    String(
      localized:
        "the text of each dictation goes to \(receiver), with the matching dictionary entries and the spellings saved under “Heard as”. Your audio is never sent anywhere."
    )
  }

  /// Chosen, also while it is still on its way: the company saved beside it is not shown as chosen.
  private var isEG1Picked: Bool { ModelOffer.isOn && eg1.choice != nil }
  /// The company marked as chosen, and the one whose row is open: the same, unless a company was
  /// tapped that cannot polish yet.
  private var picked: CloudPolishProvider? { isEG1Picked ? nil : setup.saved }
  private var opened: CloudPolishProvider? { setup.tapped ?? picked }
  private var isOffPicked: Bool { !isEG1Picked && setup.saved == nil }

  var body: some View {
    ScrollViewReader { list in
      Form {
        choices
        if picked != nil, setup.tapped == nil, setup.isOn { trial }
        CleanupSection()
        if ModelOffer.isOn {
          CellularDataSection()
          license
        }
      }
      .contentMargins(.top, 10, for: .scrollContent)
      .contentMargins(.bottom, 16, for: .scrollContent)
      .listSectionSpacing(14)
      // The keyboard would cover half of "Save key" on the smallest iPhone.
      .onKeyboardGrowth {
        if isTypingKey {
          withAnimation(reducesMotion ? nil : .default) {
            list.scrollTo(Self.saveKeyRow, anchor: .bottom)
          }
        }
      }
      .scrollContentBackground(.hidden)
      .background(Wall())
      .navigationTitle("AI polish")
      .toolbarTitleDisplayMode(.inlineLarge)
      .announcing(
        (isEG1Picked && setup.tapped == nil) || (setup.provider != nil && setup.hasKey == nil)
          ? nil : status
      )
      .announcing(isEG1Picked && eg1.choice == .on ? EG1Words.isOn : nil)
      .alert(
        "Send your words to \(setup.provider?.name ?? "")?", isPresented: $setup.isAsking,
        presenting: setup.asking
      ) { model in
        Button("Turn on") { setup.allowSending(with: model) }
        Button("Cancel", role: .cancel) {}
      } message: { model in
        Text("If you turn this on, \(Self.whatGoes(to: model.provider.recipient))")
      }
      .closesForDictation($setup.isAsking)
      // Removing EG-1 can change what is saved.
      .onChange(of: eg1.choice) { setup.reload() }
      .onAppear { setup.resumeIncompleteIfNeeded() }
      // A tap whose answer from the Keychain has not come goes with the page, so that it never
      // undoes a choice made later.
      .onDisappear { setup.close() }
      // A company's key field and words open under its name, which can be at the foot of the screen,
      // and its mark does not move yet: bring them up, or the tap seems to have done nothing.
      .onChange(of: setup.tapped) { _, company in
        if let company {
          withAnimation(reducesMotion ? nil : .default) { list.scrollTo(company, anchor: .top) }
        }
      }
    }
    .alert(
      "Save API key?",
      isPresented: Binding(
        get: { pendingAction != nil },
        set: { if !$0 { pendingAction = nil } }
      ),
      presenting: pendingAction
    ) { action in
      Button("Save key") {
        Task {
          await setup.saveKey()
          if setup.keyProblem == nil { perform(action) }
          pendingAction = nil
        }
      }
      Button("Discard", role: .destructive) {
        setup.discardDraft()
        perform(action)
        pendingAction = nil
      }
      Button("Keep editing", role: .cancel) {
        pendingAction = nil
      }
    } message: { _ in
      if let provider = setup.provider {
        Text("Your \(provider.name) key is not saved yet.")
      }
    }
    .closesForDictation(
      Binding(
        get: { pendingAction != nil },
        set: { if !$0 { pendingAction = nil } }
      )
    )
  }

  /// One list, so that exactly one choice is on.
  @ViewBuilder private var choices: some View {
    if ModelOffer.isOn {
      Section {
        EG1Block(
          company: setup.saved, keyInUse: EG1Words.keyInUse, isPicked: isEG1Picked, pick: pickEG1)
      }
      .listRowBackground(Color(Palette.surface))
    }
    Section {
      if ModelOffer.isOn {
        VStack(alignment: .leading, spacing: 2) {
          Text("With your own key").font(.subheadline.weight(.semibold))
          Text("Your text goes to the company you choose.").font(.footnote)
        }
        .foregroundStyle(Color(Palette.secondaryText))
        .accessibilityElement(children: .combine)
        .listRowSeparator(.hidden, edges: .bottom)
      } else {
        Text(
          "AI polish turns what you said into clean writing before it is typed, using your own account with one of these companies. It rewrites your words even when cleanup is off."
        )
        .font(.subheadline)
        .foregroundStyle(Color(Palette.secondaryText))
      }
      ForEach(CloudPolishProvider.allCases, id: \.self) { provider in
        row(Text(verbatim: provider.name), isChosen: picked == provider) {
          requestProvider(provider)
        }
        .listRowSeparator(opened == provider ? .hidden : .automatic, edges: .bottom)
        if opened == provider { details(of: provider) }
      }
      row(Text("Off"), isChosen: isOffPicked) { requestOff() }
        .listRowSeparator(
          isOffPicked && setup.tapped == nil ? .hidden : .automatic, edges: .bottom)
      if isOffPicked, setup.tapped == nil { note }
    }
    .listRowBackground(Color(Palette.surface))
  }

  /// Last on the page, and small.
  private var license: some View {
    Section {
    } footer: {
      NavigationLink {
        AcknowledgementsView()
      } label: {
        Text("EG-1 license").font(.footnote).frame(minHeight: 44).contentShape(.rect)
      }
    }
  }

  private func row(_ name: Text, isChosen: Bool, pick: @escaping () -> Void) -> some View {
    Button(action: pick) {
      HStack {
        name.foregroundStyle(Color(Palette.text))
        Spacer()
        ChoiceMark(isChosen: isChosen)
      }
      .contentShape(.rect)
    }
    .accessibilityAddTraits(isChosen ? .isSelected : [])
  }

  private func requestProvider(_ provider: CloudPolishProvider) {
    guard provider != setup.provider, setup.hasUnsavedTypedKey else {
      setup.pick(provider)
      return
    }
    isTypingKey = false
    pendingAction = .provider(provider)
  }

  private func requestOff() {
    guard setup.hasUnsavedTypedKey else {
      setup.pick(nil)
      return
    }
    isTypingKey = false
    pendingAction = .off
  }

  private func pickEG1() {
    guard setup.hasUnsavedTypedKey else {
      performPickEG1()
      return
    }
    isTypingKey = false
    pendingAction = .eg1
  }

  private func perform(_ action: PendingProviderAction) {
    switch action {
    case .provider(let provider): setup.pick(provider)
    case .off: setup.pick(nil)
    case .eg1: performPickEG1()
    }
  }

  private func performPickEG1() {
    EG1SetupCard.dismiss()
    setup.clearIncompleteProvider()
    setup.close()
    Task {
      await eg1.choose()
      NotificationCenter.default.post(name: PolishSetup.didChangeNotification, object: nil)
    }
  }

  /// What AI polish does now, under the choice it is about.
  private var note: some View {
    Text(status)
      .font(.footnote)
      .foregroundStyle(Color(Palette.secondaryText))
      .accessibilityIdentifier("polish status")
      .listRowSeparator(.hidden, edges: .top)
  }

  private var status: String {
    guard let provider = setup.provider else {
      return String(localized: "AI polish is off. No AI company gets your words.")
    }
    if setup.isOn {
      return String(
        localized:
          "AI polish is on: \(Self.whatGoes(to: provider.name)) Nothing goes to Envious Labs."
      )
    }
    switch setup.keyPresence {
    case nil:
      return String(localized: "Looking for your \(provider.name) key.")
    case .unreadable:
      return String(
        localized:
          "Your \(provider.name) key could not be read from this iPhone's Keychain right now.")
    case .present:
      let goes = Self.whatGoes(to: provider.name)
      if let model = setup.model, !setup.isAllowed {
        return String(
          localized:
            "Turn on \(provider.name) to use \(model.displayName). Nothing changes until you turn it on. Then \(goes)"
        )
      }
      return String(
        localized:
          "Choose a model to use \(provider.name). Nothing changes until you turn it on. Then \(goes)"
      )
    case .absent:
      let goes = Self.whatGoes(to: provider.name)
      // What was chosen, EG-1 on included, stays until the company can polish.
      return String(
        localized:
          "Add your \(provider.name) key to go on. Nothing changes until you turn it on. Then \(goes)"
      )
    }
  }

  /// The key and the model of the company chosen, under its name.
  @ViewBuilder private func details(of provider: CloudPolishProvider) -> some View {
    Group {
      switch setup.keyPresence {
      case .present:
        note
        if !setup.isOn {
          if let chosenModel = setup.model, !setup.isAllowed {
            Text("Next: turn on \(provider.name) to polish your dictations.")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(Color(Palette.accent))
            Button("Turn on \(provider.name)") { setup.choose(chosenModel) }
              .buttonStyle(.main)
            model(of: provider)
          } else {
            Text("Next: choose a model to finish \(provider.name) setup.")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(Color(Palette.accent))
            model(of: provider)
          }
        } else {
          model(of: provider)
        }
        CloudModelDiscoveryView(provider: provider, setup: setup, isDraftKey: false)
        savedKey
      case .absent:
        let hint: LocalizedStringKey = "Paste your \(provider.name) API key"
        SecureField(
          hint, text: $setup.typedKey,
          prompt: Text(hint).foregroundStyle(Color(Palette.secondaryText))
        )
        .focused($isTypingKey)
        .textContentType(.password)
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onSubmit { Task { await setup.saveKey() } }
        .padding(12)
        .background(Color(Palette.field), in: .rect(cornerRadius: 14))
        Button("Save key") { Task { await setup.saveKey() } }
          .buttonStyle(.main)
          .disabled(setup.isChangingKey || !setup.hasUnsavedTypedKey)
          .id(Self.saveKeyRow)
        if setup.hasUnsavedTypedKey {
          CloudModelDiscoveryView(provider: provider, setup: setup, isDraftKey: true)
        }
        Link(destination: provider.keyPage) {
          Text("Get a key from \(provider.name)")
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .font(.subheadline.weight(.semibold))
        note
        if let problem = setup.keyProblem {
          Text(problem).foregroundStyle(Color(Palette.problem))
        }
      case .unreadable:
        note
        Button("Try again") { setup.retryKeyRead() }
          .buttonStyle(.second)
      case nil:
        note
      }
      if setup.keyPresence == .present, let problem = setup.keyProblem {
        Text(problem).foregroundStyle(Color(Palette.problem))
      }
    }
    // Above each row only: the line under the last one parts it from the next choice.
    .listRowSeparator(.hidden, edges: .top)
  }

  private func model(of provider: CloudPolishProvider) -> some View {
    Menu {
      ForEach(setup.models) { model in
        Button {
          setup.choose(model)
        } label: {
          Text(verbatim: model.displayName)
          if model.isRecommended { Text("Recommended") }
          if model.id == setup.model?.id { Image(systemName: "checkmark") }
        }
      }
    } label: {
      ViewThatFits(in: .horizontal) {
        HStack {
          Text("Model").foregroundStyle(Color(Palette.text))
          Spacer()
          modelValue
        }
        .lineLimit(1)
        VStack(alignment: .leading, spacing: 4) {
          Text("Model").foregroundStyle(Color(Palette.text))
          modelValue
        }
      }
      .frame(minHeight: 44)
      .contentShape(.rect)
    }
    .accessibilityIdentifier("polish model")
  }

  private var modelValue: some View {
    HStack(spacing: 6) {
      (setup.model.map { Text(verbatim: $0.displayName) } ?? Text("Choose"))
        .foregroundStyle(Color(Palette.secondaryText))
      Image(systemName: "chevron.up.chevron.down")
        .font(.footnote.weight(.semibold))
        .foregroundStyle(Color(Palette.secondaryText))
        .accessibilityHidden(true)
    }
  }

  private var savedKey: some View {
    ViewThatFits(in: .horizontal) {
      HStack {
        keychain.fixedSize()
        Spacer()
        removeKey
      }
      .lineLimit(1)
      VStack(alignment: .leading, spacing: 0) {
        keychain
        removeKey
      }
    }
  }

  /// Not a `Label`: in a list it keeps a wide column for its sign, and the words are cut off.
  private var keychain: some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Image(systemName: "lock.fill").accessibilityHidden(true)
      Text("Saved in this iPhone's Keychain")
    }
    .font(.subheadline)
    .foregroundStyle(Color(Palette.secondaryText))
  }

  private var removeKey: some View {
    Button(role: .destructive) {
      Task { await setup.removeKey() }
    } label: {
      Text("Remove key").frame(minWidth: 44, minHeight: 44).contentShape(.rect)
    }
    .buttonStyle(.borderless)
    .font(.subheadline.weight(.semibold))
    .foregroundStyle(Color(Palette.problem))
    .disabled(setup.isChangingKey)
  }

  private var trial: some View {
    Section {
      Text(verbatim: PolishSetup.sample).foregroundStyle(Color(Palette.secondaryText))
      Button("Polish this") { Task { await setup.tryIt() } }.disabled(setup.isTrying)
      if setup.isTrying { ProgressView("Polishing") }
      if let answer = setup.answer { Text(verbatim: answer) }
    } header: {
      Text("Try it").quiet()
    }
    .listRowBackground(Color(Palette.surface))
  }
}

/// EG-1 at the top of the list: what it is, and whatever of it is on its way, on, or wrong.
private struct EG1Block: View {
  /// The company saved, if any.
  let company: CloudPolishProvider?
  /// The one that polishes now and would stop, or goes on until EG-1 is ready.
  let keyInUse: String?
  let isPicked: Bool
  let pick: () -> Void
  @Environment(\.dynamicTypeSize) private var textSize
  @State private var unloadPolicy =
    ModelUnloadPolicyStore(appGroup: appGroup)?.read().policy ?? .oneMinute
  @State private var unloadPolicyProblem: String?
  private let choice = OnDevicePolish.choice
  private let download = ModelDownload.eg1

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      header
      content
    }
    // In a list's row a line can be cut off with dots once what is above it has changed.
    .fixedSize(horizontal: false, vertical: true)
    .padding(.vertical, 6)
    .id("\(isPicked)-\(String(describing: choice.choice))-\(hasModel)")
    // Again once it is on: getting ready adds to what it takes up on the iPhone.
    .task(id: choice.choice) {
      unloadPolicy = ModelUnloadPolicyStore(appGroup: appGroup)?.read().policy ?? .oneMinute
      await OnDevicePolish.look()
    }
    .announcing(ModelRows.announcement)
  }

  private var header: some View {
    Button(action: pick) {
      HStack(spacing: 12) {
        // In the largest text the words need the whole width, so only the mark shares a line.
        if textSize.isAccessibilitySize {
          VStack(alignment: .leading, spacing: 4) {
            HStack {
              name
              Spacer(minLength: 0)
              ChoiceMark(isChosen: isPicked)
            }
            Chip(text: "Recommended")
            staying
          }
        } else {
          EG1Mark()
          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
              name
              Chip(text: "Recommended")
            }
            staying
          }
          Spacer(minLength: 0)
          ChoiceMark(isChosen: isPicked)
        }
      }
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("EG-1")
    .accessibilityAddTraits(isPicked ? .isSelected : [])
  }

  private var name: some View {
    Text("EG-1").font(.headline(22, like: .title2)).lineLimit(1)
      .foregroundStyle(Color(Palette.text))
  }

  private var staying: some View {
    HStack(alignment: .firstTextBaseline, spacing: 4) {
      Image(systemName: "lock.fill").accessibilityHidden(true)
      Text("Stays on this iPhone")
    }
    .font(.footnote)
    .foregroundStyle(Color(Palette.secondaryText))
  }

  @ViewBuilder private var content: some View {
    if !isPicked {
      if hasModel {
        // An earlier model that nobody uses is not updated: the new one comes with the choice.
        introduction
        size
      } else if download.state == .notDownloaded {
        offer
      } else {
        introduction
        ModelRows()
      }
    } else if choice.trouble != nil {
      if download.isUpdate {
        // The new one takes over from the one that does not start.
        Text("EG-1 needs this update.").fontWeight(.semibold)
        ModelUpdateRows()
      } else {
        ModelProblem(words: EG1Words.couldNotStart)
        Button("Try again") { Task { await choice.tryAgain() } }.buttonStyle(.second)
      }
      meanwhile
      ModelRemoveButton(title: "Remove EG-1")
    } else if choice.choice == .on, hasModel {
      ModelUpdateRows()
      unloadPolicyControl
      size.accessibilityIdentifier("EG-1 is on")
    } else if hasModel {
      EG1Preparing()
      meanwhile
      ModelRemoveButton(title: "Remove EG-1")
    } else if download.state == .notDownloaded {
      // On a restored iPhone.
      Button("Download", action: pick).buttonStyle(.main)
      sizes
      meanwhile
    } else {
      ModelRows()
      meanwhile
    }
  }

  /// One that can polish is here, this app's own or an earlier one.
  private var hasModel: Bool {
    if case .ready = download.state { true } else { download.isUpdate }
  }

  /// Not chosen and not here: what it is, one thing it did, and the way to get it.
  @ViewBuilder private var offer: some View {
    introduction
    if company == nil {
      EG1Example()
      Button(action: pick) {
        HStack(spacing: 8) {
          Image(systemName: "arrow.down").accessibilityHidden(true)
          Text("Download")
        }
      }
      .buttonStyle(.main)
    } else {
      Button("Download", action: pick).buttonStyle(.second)
    }
    sizes
  }

  private var introduction: some View {
    Text("Turns loose speech into clean writing, free.")
  }

  /// Under "Stays on this iPhone", for someone whose own key still gets the words.
  @ViewBuilder private var meanwhile: some View {
    if let keyInUse { quiet(EG1Words.keeps(keyInUse)) }
  }

  private var sizes: some View {
    Text(EG1Words.sizes(download.model)).font(.footnote)
      .foregroundStyle(Color(Palette.secondaryText))
  }

  private var size: some View {
    let used = String(localized: "Uses \(ModelDownload.size(download.bytesOnDisk))")
    return ViewThatFits(in: .horizontal) {
      HStack {
        quiet(used)
        Spacer()
        ModelRemoveButton(title: "Remove EG-1")
      }
      .lineLimit(1)
      VStack(alignment: .leading, spacing: 0) {
        quiet(used)
        ModelRemoveButton(title: "Remove EG-1")
      }
    }
  }

  private var unloadPolicyControl: some View {
    VStack(alignment: .leading, spacing: 4) {
      ViewThatFits(in: .horizontal) {
        HStack {
          unloadPolicyTitle
          Spacer()
          unloadPolicyPicker
        }
        .lineLimit(1)
        VStack(alignment: .leading, spacing: 2) {
          unloadPolicyTitle
          unloadPolicyPicker.padding(.leading, -12)
        }
      }
      Text("Keeps EG-1 ready between dictations in the app.")
        .font(.footnote)
        .foregroundStyle(Color(Palette.secondaryText))
        .fixedSize(horizontal: false, vertical: true)
      if let unloadPolicyProblem {
        Text(unloadPolicyProblem)
          .font(.footnote)
          .foregroundStyle(Color(Palette.problem))
      }
    }
  }

  private var unloadPolicyTitle: some View {
    Text("Keep model in memory").foregroundStyle(Color(Palette.text))
  }

  private var unloadPolicyPicker: some View {
    Picker(
      "Keep model in memory",
      selection: Binding(
        get: { unloadPolicy },
        set: { selectUnloadPolicy($0) }
      )
    ) {
      Text("Unload right away").tag(ModelUnloadPolicy.immediate)
      Text("1 minute").tag(ModelUnloadPolicy.oneMinute)
      Text("5 minutes").tag(ModelUnloadPolicy.fiveMinutes)
      Text("Keep loaded in app").tag(ModelUnloadPolicy.alwaysKeep)
    }
    .pickerStyle(.menu)
    .labelsHidden()
    // UIKit-backed menu pickers clip multi-line titles at extreme accessibility sizes.
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    .tint(Color(Palette.accent))
    .frame(minHeight: 44)
    .accessibilityIdentifier("Keep model in memory")
  }

  private func selectUnloadPolicy(_ next: ModelUnloadPolicy) {
    guard next != unloadPolicy else { return }
    do {
      guard let store = ModelUnloadPolicyStore(appGroup: appGroup) else {
        throw CocoaError(.fileNoSuchFile)
      }
      try store.write(ModelUnloadPolicySettings(policy: next))
      unloadPolicy = next
      unloadPolicyProblem = nil
      OnDevicePolish.refreshIdlePolicy()
    } catch {
      unloadPolicyProblem = String(localized: "Could not save. Try again.")
    }
  }

  private func quiet(_ words: String) -> some View {
    Text(words).font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
  }
}

extension CloudPolishProvider {
  /// Who receives the words, for the question that asks before any are sent.
  fileprivate var recipient: String {
    switch self {
    case .openAI: "OpenAI"
    case .gemini: "Google (Gemini)"
    case .claude: "Anthropic (Claude)"
    }
  }

  fileprivate var keyPage: URL {
    switch self {
    case .openAI: URL(string: "https://platform.openai.com/api-keys")!
    case .gemini: URL(string: "https://aistudio.google.com/apikey")!
    case .claude: URL(string: "https://platform.claude.com/settings/keys")!
    }
  }
}

extension PolishSetup {
  static let sample = String(
    localized: "so i think we should we should meet on tuesday no wait wednesday at noon")

  /// As the app's page has it.
  static func ofTheApp() -> PolishSetup {
    #if targetEnvironment(simulator)
      let discoverModels: PolishSetup.ModelDiscoverer = {
        guard let mode = UserDefaults.standard.string(forKey: "simulatorModelDiscovery"),
          !mode.isEmpty
        else {
          return { provider, apiKey in
            await CloudModelDiscovery().discover(provider: provider, apiKey: apiKey)
          }
        }
        let discovery = CloudModelDiscovery(
          transport: SimulatorModelDiscovery.transport(mode: mode))
        return { provider, apiKey in
          await discovery.discover(provider: provider, apiKey: apiKey)
        }
      }()
    #else
      let discoverModels: PolishSetup.ModelDiscoverer = { provider, apiKey in
        await CloudModelDiscovery().discover(provider: provider, apiKey: apiKey)
      }
    #endif

    return PolishSetup(
      settings: PolishSettings(appGroup: appGroup), keys: PolishKeys(appGroup: appGroup),
      defaults: UserDefaults(suiteName: appGroup),
      couldNotSave: String(localized: "Your key could not be saved. Try again."),
      couldNotRemove: String(localized: "Your key could not be removed. Try again."),
      discoverModels: discoverModels,
      takeUp: { company in
        // A choice made here: Home stops offering EG-1.
        EG1SetupCard.dismiss()
        OnDevicePolish.choice.choose(company)
      },
      announce: { UIAccessibility.announce($0) })
  }

  func tryIt() async {
    await tryIt { model in
      let result = await AIPolish(appGroup: appGroup).polish(
        Self.sample, with: model, locale: Locale(identifier: "en_US")
      ) { try await Task.sleep(for: DictationSession.Limits().polish) }
      return result.didPolish
        ? result.text
        : result.fallbackReason.map {
          PolishProblem(provider: model.provider, reason: $0).explanation
        }
    }
  }
}

#if targetEnvironment(simulator)
  private enum SimulatorModelDiscovery {
    static func transport(mode: String) -> CloudDiscoveryTransport {
      { request in
        guard let url = request.url else {
          throw URLError(.badURL)
        }
        let authHeader =
          request.value(forHTTPHeaderField: "Authorization")
          ?? request.value(forHTTPHeaderField: "x-api-key")
          ?? request.value(forHTTPHeaderField: "x-goog-api-key")
          ?? ""

        if mode.caseInsensitiveCompare("rejected") == .orderedSame
          || authHeader.contains("rejected")
        {
          let response = HTTPURLResponse(
            url: url, statusCode: 401, httpVersion: "HTTP/1.1", headerFields: nil)!
          return (Data(#"{"error":{"message":"Invalid API key"}}"#.utf8), response)
        }
        if mode.caseInsensitiveCompare("access-denied") == .orderedSame
          || authHeader.contains("denied")
        {
          let response = HTTPURLResponse(
            url: url, statusCode: 403, httpVersion: "HTTP/1.1", headerFields: nil)!
          return (Data(#"{"error":{"message":"Permission denied"}}"#.utf8), response)
        }
        if mode.caseInsensitiveCompare("unreachable") == .orderedSame
          || authHeader.contains("unreachable")
        {
          throw URLError(.notConnectedToInternet)
        }

        let payload: String
        let host = url.host ?? ""
        if host.contains("openai.com") {
          payload = """
            {
              "data": [
                {"id": "gpt-6-luna"},
                {"id": "gpt-4o"},
                {"id": "gpt-5-pro"},
                {"id": "gpt-4o-realtime-preview"}
              ]
            }
            """
        } else if host.contains("anthropic.com") {
          payload = """
            {
              "data": [
                {"id": "claude-haiku-5-5"},
                {"id": "claude-sonnet-4-6"}
              ],
              "has_more": false
            }
            """
        } else {
          payload = """
            {
              "models": [
                {
                  "name": "models/gemini-3.8-flash",
                  "supportedGenerationMethods": ["generateContent"]
                },
                {
                  "name": "models/gemini-2.5-flash",
                  "supportedGenerationMethods": ["generateContent"]
                }
              ]
            }
            """
        }
        let response = HTTPURLResponse(
          url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (Data(payload.utf8), response)
      }
    }
  }
#endif

#Preview { NavigationStack { PolishView() } }
