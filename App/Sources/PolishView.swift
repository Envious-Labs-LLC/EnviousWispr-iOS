import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

/// Turns AI polish on: a company, the person's own key, and a model. Each choice is saved as it
/// is made, and the keyboard uses it from the next dictation.
struct PolishView: View {
  @State private var setup = PolishSetup()

  var body: some View {
    Form {
      Text(
        "Turns what you said into clean writing before it is typed, using your own account with one of these companies."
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
        Text(status).accessibilityIdentifier("polish status")
      }
      if let provider = setup.provider {
        key(for: provider)
        if setup.hasKey { model(of: provider) }
        if setup.isOn { trial }
      }
    }
    .scrollContentBackground(.hidden)
    .background(Color(Palette.background))
    .navigationTitle("AI polish")
    .navigationBarTitleDisplayMode(.inline)
  }

  private var status: LocalizedStringKey {
    guard let provider = setup.provider else {
      return "AI polish is off. Your words are tidied on this iPhone only."
    }
    if setup.isOn {
      return
        "AI polish is on. The text of each dictation goes straight to \(provider.name), with your dictionary to help with spelling. Your audio never does. Nothing goes to Envious Labs."
    }
    return setup.hasKey
      ? "Choose a model to turn on AI polish. Dictation works without it."
      : "Add your \(provider.name) key to go on. Dictation works without it."
  }

  private func key(for provider: CloudPolishProvider) -> some View {
    Section("Your \(provider.name) key") {
      if setup.hasKey {
        Label("Saved in this iPhone's Keychain", systemImage: "lock.fill")
        Button("Remove key", role: .destructive) { setup.removeKey() }
      } else {
        SecureField("Paste your \(provider.name) API key", text: $setup.typedKey)
          .textContentType(.password)
          .autocorrectionDisabled()
          .textInputAutocapitalization(.never)
          .onSubmit(setup.saveKey)
        Button("Save key", action: setup.saveKey)
          .disabled(setup.typedKey.allSatisfy(\.isWhitespace))
        Link("Get a key from \(provider.name)", destination: provider.keyPage)
      }
      if let problem = setup.keyProblem { Text(problem).foregroundStyle(.red) }
    }
    .listRowBackground(Color(Palette.surface))
  }

  private func model(of provider: CloudPolishProvider) -> some View {
    Section("Choose a model") {
      ForEach(setup.models) { model in
        Button {
          setup.model = model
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
    }
    .listRowBackground(Color(Palette.surface))
  }

  private var trial: some View {
    Section("Try it") {
      Text(verbatim: PolishSetup.sample).foregroundStyle(Color(Palette.secondaryText))
      Button("Polish this") { Task { await setup.tryIt() } }.disabled(setup.isTrying)
      if setup.isTrying { ProgressView("Polishing") }
      if let answer = setup.answer { Text(verbatim: answer) }
    }
    .listRowBackground(Color(Palette.surface))
  }
}

extension CloudPolishProvider {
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
  @ObservationIgnored private let keys = KeychainAPIKeyStore(accessGroup: appGroup)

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
  var typedKey = ""
  private(set) var hasKey = false
  private(set) var keyProblem: LocalizedStringKey?
  private(set) var isTrying = false
  /// What came back from the trial, or why nothing did.
  private(set) var answer: String?

  init() {
    provider = settings?.provider
    refresh()
  }

  var isOn: Bool { hasKey && model != nil }

  /// A model chosen in an older version stays on offer.
  var models: [CloudPolishModel] {
    guard let provider else { return [] }
    let choices = CloudPolishModel.choices(for: provider)
    guard let model, !choices.contains(where: { $0.id == model.id }) else { return choices }
    return choices + [model]
  }

  func saveKey() {
    guard let provider, !typedKey.allSatisfy(\.isWhitespace) else { return }
    do {
      try keys.saveKey(typedKey, for: provider)
      refresh()
    } catch {
      keyProblem = "Your key could not be saved. Try again."
    }
  }

  /// Polish without a key would only fail, so its model goes as well.
  func removeKey() {
    guard let provider else { return }
    do {
      try keys.deleteKey(for: provider)
      model = nil
      refresh()
    } catch {
      keyProblem = "Your key could not be removed. Try again."
    }
  }

  func tryIt() async {
    guard let model else { return }
    isTrying = true
    answer = nil
    let result = await AIPolish(appGroup: appGroup).polish(
      Self.sample, with: model, locale: Locale(identifier: "en_US"))
    isTrying = false
    guard model == self.model else { return }
    answer =
      result.didPolish
      ? result.text
      : PolishProblem(provider: model.provider, result: result)?.explanation
        ?? String(localized: "The answer changed what you said, so it was not used. Try again.")
  }

  private func refresh() {
    typedKey = ""
    keyProblem = nil
    answer = nil
    hasKey = provider.map { keys.keyPresence(for: $0) == .present } ?? false
    model = provider.flatMap { settings?.model(for: $0) }
  }
}

#Preview { NavigationStack { PolishView() } }
