import EnviousWisprCore
import EnviousWisprDictation
import EnviousWisprModels
import SwiftUI

/// How spoken words are written: AI polish by EG-1 on this iPhone or by a company with the
/// person's own key, one of them or none, and the cleanup switch. Each choice is saved as it is
/// made, and the keyboard uses it from the next dictation.
struct PolishView: View {
  @State private var setup = PolishSetup()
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
        if ModelOffer.isOn { license }
      }
      .contentMargins(.top, 10, for: .scrollContent)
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
      .navigationTitle("Cleanup and AI polish")
      .navigationBarTitleDisplayMode(.inline)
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
      // Removing EG-1 can change what is saved.
      .onChange(of: eg1.choice) { setup.reload() }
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
  }

  /// One list, so that exactly one choice is on.
  private var choices: some View {
    Section {
      if ModelOffer.isOn {
        EG1Block(
          company: setup.saved, keyInUse: EG1Words.keyInUse, isPicked: isEG1Picked, pick: pickEG1)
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
        row(Text(verbatim: provider.name), isChosen: picked == provider) { setup.pick(provider) }
          .listRowSeparator(opened == provider ? .hidden : .automatic, edges: .bottom)
        if opened == provider { details(of: provider) }
      }
      row(Text("Off"), isChosen: isOffPicked) { setup.pick(nil) }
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

  private func pickEG1() {
    EG1SetupCard.dismiss()
    setup.close()
    Task { await eg1.choose() }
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
    guard let hasKey = setup.hasKey else {
      return String(localized: "Looking for your \(provider.name) key.")
    }
    let goes = Self.whatGoes(to: provider.name)
    // What was chosen, EG-1 on included, stays until the company can polish.
    return hasKey
      ? String(
        localized:
          "Choose a model to use \(provider.name). Nothing changes until you turn it on. Then \(goes)"
      )
      : String(
        localized:
          "Add your \(provider.name) key to go on. Nothing changes until you turn it on. Then \(goes)"
      )
  }

  /// The key and the model of the company chosen, under its name.
  @ViewBuilder private func details(of provider: CloudPolishProvider) -> some View {
    Group {
      if let hasKey = setup.hasKey {
        if hasKey {
          note
          model(of: provider)
          savedKey
        } else {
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
            .disabled(setup.isChangingKey || setup.typedKey.allSatisfy(\.isWhitespace))
            .id(Self.saveKeyRow)
          Link(destination: provider.keyPage) {
            Text("Get a key from \(provider.name)")
              .frame(maxWidth: .infinity, minHeight: 44)
              .contentShape(.rect)
          }
          .font(.subheadline.weight(.semibold))
          note
        }
        if let problem = setup.keyProblem {
          Text(problem).foregroundStyle(Color(Palette.problem))
        }
      } else {
        note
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
      HStack {
        Text("Model").foregroundStyle(Color(Palette.text))
        Spacer()
        (setup.model.map { Text(verbatim: $0.displayName) } ?? Text("Choose"))
          .foregroundStyle(Color(Palette.secondaryText))
        Image(systemName: "chevron.up.chevron.down")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(Color(Palette.secondaryText))
          .accessibilityHidden(true)
      }
      .frame(minHeight: 44)
      .contentShape(.rect)
    }
    .accessibilityIdentifier("polish model")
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
      Text("Remove key").frame(minHeight: 44).contentShape(.rect)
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
  private let choice = OnDevicePolish.choice
  private let download = ModelDownload.eg1

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      header
      content
    }
    .padding(.vertical, 6)
    // The line under EG-1 goes right across.
    .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    // Again once it is on: getting ready adds to what it takes up on the iPhone.
    .task(id: choice.choice) { await download.open() }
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
    if isPicked, choice.couldNotStart {
      ModelProblem(words: EG1Words.couldNotStart)
      Button("Try again") { Task { await choice.tryAgain() } }.buttonStyle(.second)
      ModelRemoveButton(title: "Remove EG-1")
    } else {
      switch download.state {
      case .notDownloaded:
        if isPicked { gone } else { offer }
      case .ready(let bytes):
        if !isPicked {
          introduction
          replacement
          size(bytes)
        } else if choice.choice == .on {
          Text(EG1Words.isOn).fontWeight(.semibold)
          quiet(EG1Words.whereItPolishes)
          EG1Example()
          size(bytes)
        } else {
          EG1Preparing()
          if let keyInUse { quiet(EG1Words.keeps(keyInUse)) }
          ModelRemoveButton(title: "Remove EG-1")
        }
      default:
        if isPicked {
          ModelRows(
            whileComing: keyInUse.map { Text(EG1Words.keeps($0)) }
              ?? Text(
                "It turns on when it is ready. Until then your words are tidied, not polished."),
            whileStopped: Text(EG1Words.untilReady))
        } else {
          introduction
          ModelRows(whileComing: Text("You can use other apps while it downloads."))
        }
      }
    }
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
      footnote(cost)
    } else {
      replacement
      Button("Download", action: pick).buttonStyle(.second)
      // With a key in use, the words above already say what the keyboard's microphone does.
      footnote(keyInUse == nil ? cost : sizes)
    }
  }

  /// Chosen, but not on this iPhone: after an update with a new model, or on a restored iPhone.
  @ViewBuilder private var gone: some View {
    Text(EG1Words.notHere)
    Button("Download", action: pick).buttonStyle(.second)
    footnote(cost)
  }

  private var introduction: some View {
    Text("Turns loose speech into clean writing. Free, on your iPhone, no key or account.")
  }

  /// What changes for someone whose own key polishes now.
  @ViewBuilder private var replacement: some View {
    if let keyInUse {
      quiet(
        UIDevice.hasActionButton
          ? String(
            localized:
              "It polishes what you dictate in the app, or with the Action button, Control Center or Shortcuts. With EG-1, the keyboard's microphone stops using your \(keyInUse) key."
          )
          : String(
            localized:
              "It polishes what you dictate in the app, or with Control Center or Shortcuts. With EG-1, the keyboard's microphone stops using your \(keyInUse) key."
          ))
    }
  }

  /// The two numbers that stand by every Download button.
  private var sizes: String {
    let downloaded = ModelDownload.size(download.model.downloadBytes)
    let installed = ModelDownload.size(download.model.installedBytes)
    return String(
      localized: "\(downloaded) download, on Wi-Fi. Takes about \(installed) on this iPhone.")
  }

  private var cost: String {
    let works =
      UIDevice.hasActionButton
      ? String(
        localized:
          "Works in the app, the Action button, Control Center and Shortcuts; the keyboard's own microphone types tidied text."
      )
      : String(
        localized:
          "Works in the app, Control Center and Shortcuts; the keyboard's own microphone types tidied text."
      )
    return "\(sizes) \(works)"
  }

  private func size(_ bytes: Int64) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack {
        quiet(String(localized: "Uses \(ModelDownload.size(bytes))."))
        Spacer()
        ModelRemoveButton(title: "Remove EG-1")
      }
      .lineLimit(1)
      VStack(alignment: .leading, spacing: 0) {
        quiet(String(localized: "Uses \(ModelDownload.size(bytes))."))
        ModelRemoveButton(title: "Remove EG-1")
      }
    }
  }

  private func quiet(_ words: String) -> some View {
    Text(words).font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
  }

  private func footnote(_ words: String) -> some View {
    Text(words).font(.footnote).foregroundStyle(Color(Palette.secondaryText))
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

/// What is saved now. Nothing here is a draft except the key being typed.
@MainActor @Observable final class PolishSetup {
  static let sample = String(
    localized: "so i think we should we should meet on tuesday no wait wednesday at noon")

  @ObservationIgnored private let settings = PolishSettings(appGroup: appGroup)
  @ObservationIgnored private let keys = PolishKeys(appGroup: appGroup)

  /// The company saved: the one that polishes, or is remembered. Saved by `take`, never by reading
  /// it: opening the page changes nothing.
  private(set) var saved: CloudPolishProvider?
  /// A company whose row was tapped and that is not saved, as it cannot polish yet.
  private(set) var tapped: CloudPolishProvider?
  /// The company that the key and the model here are about.
  var provider: CloudPolishProvider? { tapped ?? saved }
  var model: CloudPolishModel? {
    didSet {
      guard let provider, model != oldValue else { return }
      settings?.choose(model, for: provider)
      answer = nil
    }
  }
  /// The model waiting for a yes, while the question is on screen.
  private(set) var asking: CloudPolishModel?
  var isAsking: Bool {
    get { asking != nil }
    set { if !newValue { asking = nil } }
  }
  private var isAllowed = false
  var typedKey = ""
  /// Nil until the Keychain has answered.
  private(set) var hasKey: Bool?
  private(set) var isChangingKey = false
  private(set) var keyProblem: String? {
    didSet { if let keyProblem { UIAccessibility.announce(keyProblem) } }
  }
  private(set) var isTrying = false
  /// What came back from the trial, or why nothing did.
  private(set) var answer: String? {
    didSet { if let answer { UIAccessibility.announce(answer) } }
  }

  init() {
    saved = settings?.provider
    refresh()
  }

  var isOn: Bool { hasKey == true && model != nil && isAllowed }

  /// A company, or Off. Off is saved at once. A company is saved only when it can polish, with a
  /// key, a model and a yes to what it is sent: until then what was chosen goes on, and refusing,
  /// or leaving halfway, changes nothing.
  func pick(_ company: CloudPolishProvider?) {
    guard let company else { return take(nil) }
    // A company not open yet is taken up when the Keychain answers about its key.
    open(company)
    takeIfAble()
  }

  /// EG-1 was tapped, so no company's row stays open for it.
  func close() { open(nil) }

  /// Removing EG-1 while it was on leaves AI polish off.
  func reload() {
    let before = provider
    saved = settings?.provider
    if provider != before { refresh() }
  }

  /// Before the first words can go to a company, the person is asked.
  func choose(_ picked: CloudPolishModel) {
    guard isAllowed else {
      asking = picked
      return
    }
    model = picked
    takeIfAble()
  }

  func allowSending(with picked: CloudPolishModel) {
    settings?.allow(true, for: picked.provider)
    isAllowed = true
    model = picked
    takeIfAble()
  }

  private func open(_ company: CloudPolishProvider?) {
    let before = provider
    tapped = company
    if provider != before { refresh() }
  }

  /// Takes up the company tapped, if it can polish. At once, as the page then says it is on, and
  /// the app may be closed the next moment.
  private func takeIfAble() {
    guard let company = tapped, isOn else { return }
    take(company)
  }

  /// Saves the choice. It leaves EG-1, and the first page stops offering it.
  private func take(_ company: CloudPolishProvider?) {
    let before = provider
    EG1SetupCard.dismiss()
    OnDevicePolish.choice.choose(company)
    saved = company
    tapped = nil
    if provider != before { refresh() }
  }

  /// A model chosen in an older version stays on offer.
  var models: [CloudPolishModel] {
    guard let provider else { return [] }
    let choices = CloudPolishModel.choices(for: provider)
    guard let model, !choices.contains(where: { $0.id == model.id }) else { return choices }
    return choices + [model]
  }

  func saveKey() async {
    guard let provider, !typedKey.allSatisfy(\.isWhitespace) else { return }
    let key = typedKey
    await changeKey(
      of: provider, to: true, orSay: String(localized: "Your key could not be saved. Try again.")
    ) {
      try await keys.save(key, for: provider)
    }
  }

  /// Polish without a key would only fail, so its model goes as well.
  func removeKey() async {
    guard let provider else { return }
    await changeKey(
      of: provider, to: false, orSay: String(localized: "Your key could not be removed. Try again.")
    ) {
      try await keys.remove(for: provider)
      settings?.choose(nil, for: provider)
    }
  }

  /// Another company may be chosen before the Keychain answers. The answer is not about that one.
  private func changeKey(
    of changed: CloudPolishProvider, to isSaved: Bool, orSay problem: String,
    _ change: () async throws -> Void
  ) async {
    guard !isChangingKey else { return }
    isChangingKey = true
    defer { isChangingKey = false }
    do {
      try await change()
      if changed == provider { show(hasKey: isSaved) }
    } catch {
      if changed == provider { keyProblem = problem }
    }
  }

  func tryIt() async {
    guard let model else { return }
    isTrying = true
    answer = nil
    let result = await AIPolish(appGroup: appGroup).polish(
      Self.sample, with: model, locale: Locale(identifier: "en_US")
    ) { try await Task.sleep(for: DictationSession.Limits().polish) }
    isTrying = false
    guard model == self.model else { return }
    answer =
      result.didPolish
      ? result.text
      : result.fallbackReason.map {
        PolishProblem(provider: model.provider, reason: $0).explanation
      }
  }

  private func refresh() {
    show(hasKey: nil)
    guard let provider else { return }
    Task {
      let isSaved = await keys.isSaved(for: provider)
      if provider == self.provider, hasKey == nil {
        hasKey = isSaved
        takeIfAble()
      }
    }
  }

  private func show(hasKey: Bool?) {
    typedKey = ""
    keyProblem = nil
    answer = nil
    asking = nil
    self.hasKey = hasKey
    isAllowed = provider.map { settings?.isAllowed($0) == true } ?? false
    model = provider.flatMap { settings?.model(for: $0) }
  }
}

#Preview { NavigationStack { PolishView() } }
