import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

/// How spoken words are written: the cleanup switch, and AI polish with a company, the person's own
/// key, and a model. Each choice is saved as it is made, and the keyboard uses it from the next
/// dictation.
struct PolishView: View {
  @State private var setup = PolishSetup()

  /// What AI polish sends, said the same way on the question, under the choice and in Help. A
  /// matched entry also takes the spellings saved under "Heard as", whether they were said or not.
  static func whatGoes(to receiver: String) -> String {
    String(
      localized:
        "the text of each dictation goes to \(receiver), with the matching dictionary entries and the spellings saved under “Heard as”. Your audio is never sent anywhere."
    )
  }

  var body: some View {
    Form {
      CleanupSection()
      if ModelOffer.isOn { ModelSection() }
      Text(
        "AI polish turns what you said into clean writing before it is typed, using your own account with one of these companies. It rewrites your words even when cleanup is off."
      )
      .foregroundStyle(Color(Palette.secondaryText))
      .listRowBackground(Color.clear)
      Section {
        Picker("AI polish", selection: $setup.provider) {
          Text("Off").tag(CloudPolishProvider?.none)
          ForEach(CloudPolishProvider.allCases, id: \.self) { provider in
            Text(verbatim: provider.name).tag(Optional(provider))
          }
        }
        .pickerStyle(.inline)
        .labelsHidden()
      } footer: {
        Text(status).quiet().accessibilityIdentifier("polish status")
      }
      .listRowBackground(Color(Palette.surface))
      if let provider = setup.provider, let hasKey = setup.hasKey {
        key(for: provider, isSaved: hasKey)
        if hasKey { model(of: provider) }
        if setup.isOn { trial }
      }
    }
    .scrollContentBackground(.hidden)
    .background(Color(Palette.background))
    .navigationTitle("Cleanup and AI polish")
    .navigationBarTitleDisplayMode(.inline)
    .announcing(setup.provider != nil && setup.hasKey == nil ? nil : status)
    .alert(
      "Send your words to \(setup.provider?.name ?? "")?", isPresented: $setup.isAsking,
      presenting: setup.asking
    ) { model in
      Button("Turn on") { setup.allowSending(with: model) }
      Button("Cancel", role: .cancel) {}
    } message: { model in
      Text("If you turn this on, \(Self.whatGoes(to: model.provider.recipient))")
    }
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
    return hasKey
      ? String(
        localized:
          "Choose a model to turn on AI polish. Then \(Self.whatGoes(to: provider.name)) Dictation works without AI polish."
      )
      : String(
        localized:
          "Add your \(provider.name) key to go on. Once AI polish is on, \(Self.whatGoes(to: provider.name)) Dictation works without AI polish."
      )
  }

  private func key(for provider: CloudPolishProvider, isSaved: Bool) -> some View {
    Section {
      if isSaved {
        Label("Saved in this iPhone's Keychain", systemImage: "lock.fill")
        Button("Remove key", role: .destructive) { Task { await setup.removeKey() } }
          .foregroundStyle(Color(Palette.problem))
          .disabled(setup.isChangingKey)
      } else {
        SecureField("Paste your \(provider.name) API key", text: $setup.typedKey)
          .textContentType(.password)
          .autocorrectionDisabled()
          .textInputAutocapitalization(.never)
          .onSubmit { Task { await setup.saveKey() } }
        Button("Save key") { Task { await setup.saveKey() } }
          .disabled(setup.isChangingKey || setup.typedKey.allSatisfy(\.isWhitespace))
        Link("Get a key from \(provider.name)", destination: provider.keyPage)
      }
      if let problem = setup.keyProblem {
        Text(problem).foregroundStyle(Color(Palette.problem))
      }
    } header: {
      Text("Your \(provider.name) key").quiet()
    }
    .listRowBackground(Color(Palette.surface))
  }

  private func model(of provider: CloudPolishProvider) -> some View {
    Section {
      ForEach(setup.models) { model in
        Button {
          setup.choose(model)
        } label: {
          HStack {
            Text(verbatim: model.displayName).foregroundStyle(Color(Palette.text))
            Spacer()
            if model.isRecommended {
              Text("Recommended").font(.footnote).foregroundStyle(Color(Palette.secondaryText))
            }
            if model.id == setup.model?.id {
              Image(systemName: "checkmark").foregroundStyle(Color(Palette.accent))
                .accessibilityHidden(true)
            }
          }
        }
        .accessibilityAddTraits(model.id == setup.model?.id ? .isSelected : [])
      }
    } header: {
      Text("Choose a model").quiet()
    }
    .listRowBackground(Color(Palette.surface))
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

  var provider: CloudPolishProvider? {
    didSet {
      guard provider != oldValue else { return }
      settings?.provider = provider
      refresh()
    }
  }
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
    provider = settings?.provider
    refresh()
  }

  var isOn: Bool { hasKey == true && model != nil && isAllowed }

  /// Before the first words can go to a company, the person is asked.
  func choose(_ picked: CloudPolishModel) {
    if isAllowed { model = picked } else { asking = picked }
  }

  func allowSending(with picked: CloudPolishModel) {
    settings?.allow(true, for: picked.provider)
    isAllowed = true
    model = picked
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
      if provider == self.provider, hasKey == nil { hasKey = isSaved }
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
