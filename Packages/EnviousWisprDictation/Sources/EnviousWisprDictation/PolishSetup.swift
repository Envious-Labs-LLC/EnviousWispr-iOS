import EnviousWisprCore
import Foundation
import Observation

/// The person's own keys, as the AI polish page keeps them.
public protocol PolishKeyKeeping: Sendable {
  func presence(for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?) async
    -> KeyPresence
  func readKey(for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?) async
    -> KeyReadResult
  func isSaved(for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?) async -> Bool
  func save(_ key: String, for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?)
    async throws
  func remove(for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?) async throws
}

extension PolishKeyKeeping {
  public func presence(for provider: CloudPolishProvider) async -> KeyPresence {
    await presence(for: provider, selfHosted: nil)
  }

  public func readKey(for provider: CloudPolishProvider) async -> KeyReadResult {
    await readKey(for: provider, selfHosted: nil)
  }

  public func isSaved(for provider: CloudPolishProvider) async -> Bool {
    await presence(for: provider, selfHosted: nil) == .present
  }

  public func isSaved(
    for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?
  ) async -> Bool {
    await presence(for: provider, selfHosted: selfHosted) == .present
  }

  public func save(_ key: String, for provider: CloudPolishProvider) async throws {
    try await save(key, for: provider, selfHosted: nil)
  }

  public func remove(for provider: CloudPolishProvider) async throws {
    try await remove(for: provider, selfHosted: nil)
  }
}

extension PolishKeys: PolishKeyKeeping {}

/// What is saved now. Nothing here is a draft except the key being typed.
@MainActor @Observable public final class PolishSetup {
  public enum IncompleteReason: Equatable, Sendable {
    case missingKey(CloudPolishProvider)
    case missingEndpoint(CloudPolishProvider)
    case missingModel(CloudPolishProvider)
    case missingConsent(CloudPolishProvider)

    public var provider: CloudPolishProvider {
      switch self {
      case .missingKey(let provider),
        .missingEndpoint(let provider),
        .missingModel(let provider),
        .missingConsent(let provider):
        provider
      }
    }

    public var episodeKey: String {
      switch self {
      case .missingKey(let provider): "missingKey:\(provider.rawValue)"
      case .missingEndpoint(let provider): "missingEndpoint:\(provider.rawValue)"
      case .missingModel(let provider): "missingModel:\(provider.rawValue)"
      case .missingConsent(let provider): "missingConsent:\(provider.rawValue)"
      }
    }
  }

  public enum KeychainDiagnostic: Equatable, Sendable {
    case unreadable(CloudPolishProvider, KeychainError)

    public var provider: CloudPolishProvider {
      switch self {
      case .unreadable(let provider, _): provider
      }
    }

    public var episodeKey: String {
      switch self {
      case .unreadable(let provider, _): "unreadable:\(provider.rawValue)"
      }
    }
  }

  public struct SetupStatus: Equatable, Sendable {
    public let incomplete: IncompleteReason?
    public let unreadable: KeychainDiagnostic?

    public init(incomplete: IncompleteReason?, unreadable: KeychainDiagnostic?) {
      self.incomplete = incomplete
      self.unreadable = unreadable
    }

    public var episodeKey: String? {
      incomplete?.episodeKey ?? unreadable?.episodeKey
    }
  }

  public enum DiscoveryState: Equatable, Sendable {
    case idle
    case checking
    case ready(count: Int)
    case rejected
    case accessDenied
    case unreachable(String)
  }

  public typealias ModelDiscoverer =
    @Sendable (CloudPolishProvider, String?, SelfHostedConfig?) async -> DiscoveryResult

  public static let didChangeNotification = Notification.Name("PolishSetupDidChange")
  private static let lastEditedProviderKey = "polish.lastEditedProvider"
  private static let dismissedEpisodeKey = "polish.dismissedEpisode"

  @ObservationIgnored private let settings: PolishSettings?
  @ObservationIgnored private let keys: any PolishKeyKeeping
  @ObservationIgnored private let defaults: UserDefaults?
  @ObservationIgnored private let discoverModels: ModelDiscoverer
  /// Saves the company, or Off. It is the only thing here that leaves EG-1.
  @ObservationIgnored private let takeUp: @MainActor (CloudPolishProvider?) -> Void
  @ObservationIgnored private let couldNot: (save: String, remove: String)
  /// Says aloud what the page has just put up.
  @ObservationIgnored private let announce: @MainActor (String) -> Void
  private var inMemoryLastEditedProvider: CloudPolishProvider?
  private var inMemoryDismissedEpisode: String?
  private var lastEditedKeyPresence: KeyPresence?
  private var persistedDiscoveredModels: [CloudPolishProvider: [CloudPolishModel]] = [:]
  private var verifiedDraftKey:
    (provider: CloudPolishProvider, key: String, models: [CloudPolishModel])?
  private var verifiedDraftSelfHosted:
    (config: SelfHostedConfig, key: String?, models: [CloudPolishModel])?
  private var discoveryEpoch: UInt64 = 0
  private var discoveryTask: Task<Void, Never>?
  private var savedSelfHostedKeyEpoch: UInt64 = 0
  private var activeSelfHostedKeyEpoch: UInt64 = 0
  @ObservationIgnored private var isNormalizingSelfHostedInput = false

  /// The company saved: the one that polishes, or is remembered. Saved by `take`, never by reading
  /// it: opening the page changes nothing.
  public private(set) var saved: CloudPolishProvider?
  /// A company whose row was tapped and that is not saved, as it cannot polish yet.
  public private(set) var tapped: CloudPolishProvider?
  /// The company that the key and the model here are about.
  public var provider: CloudPolishProvider? { tapped ?? saved }
  public var model: CloudPolishModel? {
    didSet {
      guard let provider, model != oldValue else { return }
      settings?.choose(model, for: provider)
      answer = nil
    }
  }
  /// The model waiting for a yes, while the question is on screen.
  public private(set) var asking: CloudPolishModel?
  public var isAsking: Bool {
    get { asking != nil }
    set { if !newValue { asking = nil } }
  }
  public private(set) var isAllowed = false
  public var selfHostedEndpointInput = "" {
    didSet {
      guard !isNormalizingSelfHostedInput,
        provider == .selfHosted,
        selfHostedEndpointInput.trimmingCharacters(in: .whitespacesAndNewlines)
          != oldValue.trimmingCharacters(in: .whitespacesAndNewlines)
      else { return }
      selfHostedEndpointError = nil
      cancelDiscovery()
      let previousConfig = resolvedSelfHostedConfig(
        forEndpointInput: oldValue, apiStyle: selfHostedAPIStyle)
      let currentConfig = activeSelfHostedConfig
      if !SelfHostedEndpointValidator.hasSameDestination(previousConfig, currentConfig) {
        typedKey = ""
        keyProblem = nil
        refreshActiveSelfHostedKeyPresence()
      }
    }
  }
  public private(set) var selfHostedAPIStyle: SelfHostedAPIStyle = .openAICompatible
  public private(set) var savedSelfHostedConfig: SelfHostedConfig?
  public private(set) var selfHostedEndpointError: SelfHostedEndpointValidationError?
  public var hasValidSelfHostedEndpoint: Bool { savedSelfHostedConfig != nil }
  public var hasUnsavedSelfHostedEndpoint: Bool {
    let trimmed = selfHostedEndpointInput.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    guard let saved = savedSelfHostedConfig else { return true }
    if case .success(let normalized) = SelfHostedEndpointValidator.validate(trimmed) {
      return !SelfHostedEndpointValidator.hasSameDestination(
        SelfHostedConfig(endpointURL: normalized, apiStyle: selfHostedAPIStyle), saved)
    }
    return true
  }
  public var activeSelfHostedConfig: SelfHostedConfig? {
    resolvedSelfHostedConfig(
      forEndpointInput: selfHostedEndpointInput, apiStyle: selfHostedAPIStyle)
  }

  private func resolvedSelfHostedConfig(
    forEndpointInput input: String, apiStyle: SelfHostedAPIStyle
  ) -> SelfHostedConfig? {
    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return savedSelfHostedConfig }
    guard case .success(let normalized) = SelfHostedEndpointValidator.validate(trimmed) else {
      return nil
    }
    return SelfHostedConfig(endpointURL: normalized, apiStyle: apiStyle)
  }
  public var selfHostedConsentHost: String? {
    savedSelfHostedConfig.map {
      SelfHostedEndpointValidator.displayDestination(for: $0.endpointURL)
    }
  }
  public var selfHostedConsentURL: URL? { savedSelfHostedConfig?.endpointURL }
  public var typedKey = "" {
    didSet {
      let effectivePresence =
        provider == .selfHosted ? activeSelfHostedKeyPresence : keyPresence
      guard effectivePresence == .absent,
        typedKey.trimmingCharacters(in: .whitespacesAndNewlines)
          != oldValue.trimmingCharacters(in: .whitespacesAndNewlines)
      else { return }
      cancelDiscovery()
    }
  }
  public private(set) var discoveryState: DiscoveryState = .idle
  /// Three-valued Keychain presence for the current saved provider; nil until the Keychain answers.
  public private(set) var keyPresence: KeyPresence?
  /// Three-valued Keychain presence for `activeSelfHostedConfig` (including unsaved drafts).
  public private(set) var activeSelfHostedKeyPresence: KeyPresence?
  /// Nil until the Keychain has answered or while the Keychain item is unreadable.
  public var hasKey: Bool? {
    switch keyPresence {
    case .present: true
    case .absent: false
    case .unreadable, nil: nil
    }
  }
  public var keychainError: KeychainError? {
    if case .unreadable(let error) = keyPresence { return error }
    return nil
  }
  public var hasUnsavedTypedKey: Bool {
    !typedKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
  public private(set) var isChangingKey = false
  public private(set) var keyProblem: String? {
    didSet { if let keyProblem { announce(keyProblem) } }
  }
  public private(set) var isTrying = false
  /// What came back from the trial, or why nothing did.
  public private(set) var answer: String? {
    didSet { if let answer { announce(answer) } }
  }

  /// The words are the app's: `couldNotSave` and `couldNotRemove` are shown under the key.
  public init(
    settings: PolishSettings?, keys: any PolishKeyKeeping,
    defaults: UserDefaults? = nil,
    couldNotSave: String, couldNotRemove: String,
    discoverModels: @escaping ModelDiscoverer = { provider, apiKey, selfHosted in
      await CloudModelDiscovery().discover(
        provider: provider, apiKey: apiKey, selfHosted: selfHosted)
    },
    takeUp: @escaping @MainActor (CloudPolishProvider?) -> Void,
    announce: @escaping @MainActor (String) -> Void = { _ in }
  ) {
    self.settings = settings
    self.keys = keys
    self.defaults = defaults
    self.discoverModels = discoverModels
    couldNot = (couldNotSave, couldNotRemove)
    self.takeUp = takeUp
    self.announce = announce
    saved = settings?.provider
    loadSelfHostedSettings()
    loadPersistedDiscoveredModels()
    refresh()
  }

  public var isOn: Bool {
    guard let provider else { return false }
    if provider.requiresAPIKey {
      return keyPresence == .present && model != nil && isAllowed
    }
    guard let keyPresence else { return false }
    if case .unreadable = keyPresence { return false }
    return savedSelfHostedConfig != nil && model != nil && isAllowed
  }

  public var incompleteReason: IncompleteReason? {
    guard settings?.onDevice == nil else { return nil }
    if let provider {
      guard settings?.chosenModel == nil || settings?.provider == provider else { return nil }
      guard let keyPresence else { return nil }
      return Self.evaluate(
        provider: provider, presence: keyPresence, hasSavedProvider: settings?.provider == provider,
        hasEndpoint: savedSelfHostedConfig != nil,
        model: model, isAllowed: isAllowed
      ).incomplete
    }
    guard settings?.chosenModel == nil else { return nil }
    if let candidate = storedLastEditedProvider, let presence = lastEditedKeyPresence {
      let candidateSelfHosted = candidate == .selfHosted ? settings?.selfHostedConfig : nil
      return Self.evaluate(
        provider: candidate, presence: presence, hasSavedProvider: false,
        hasEndpoint: settings?.selfHostedConfig != nil,
        model: settings?.model(for: candidate),
        isAllowed: settings?.isAllowed(candidate, selfHosted: candidateSelfHosted) == true
      ).incomplete
    }
    return nil
  }

  public static func lastEditedProvider(in defaults: UserDefaults?) -> CloudPolishProvider? {
    defaults?.string(forKey: lastEditedProviderKey).flatMap(CloudPolishProvider.init)
  }

  public static func setLastEditedProvider(
    _ provider: CloudPolishProvider?, in defaults: UserDefaults?
  ) {
    defaults?.set(provider?.rawValue, forKey: lastEditedProviderKey)
  }

  public static func dismissedEpisode(in defaults: UserDefaults?) -> String? {
    defaults?.string(forKey: dismissedEpisodeKey)
  }

  public static func dismissEpisode(_ episodeKey: String?, in defaults: UserDefaults?) {
    defaults?.set(episodeKey, forKey: dismissedEpisodeKey)
  }

  public static func currentStatus(
    settings: PolishSettings?, keys: any PolishKeyKeeping, defaults: UserDefaults? = nil
  ) async -> SetupStatus {
    guard let settings, settings.onDevice == nil else {
      return SetupStatus(incomplete: nil, unreadable: nil)
    }
    if let active = settings.provider {
      let activeSelfHosted = active == .selfHosted ? settings.selfHostedConfig : nil
      let presence = await keys.presence(for: active, selfHosted: activeSelfHosted)
      return evaluate(
        provider: active, presence: presence, hasSavedProvider: true,
        hasEndpoint: activeSelfHosted != nil,
        model: settings.model(for: active),
        isAllowed: settings.isAllowed(active, selfHosted: activeSelfHosted))
    }
    guard settings.chosenModel == nil, let candidate = lastEditedProvider(in: defaults) else {
      return SetupStatus(incomplete: nil, unreadable: nil)
    }
    let candidateSelfHosted = candidate == .selfHosted ? settings.selfHostedConfig : nil
    let presence = await keys.presence(for: candidate, selfHosted: candidateSelfHosted)
    return evaluate(
      provider: candidate, presence: presence, hasSavedProvider: false,
      hasEndpoint: settings.selfHostedConfig != nil,
      model: settings.model(for: candidate),
      isAllowed: settings.isAllowed(candidate, selfHosted: candidateSelfHosted))
  }

  /// Three-valued Keychain absence check across all cloud providers: `nil` if any item is
  /// unreadable, `false` if any key is present, `true` only when every provider is absent.
  public static func cloudKeyAbsence(keys: any PolishKeyKeeping) async -> Bool? {
    var hasUnreadable = false
    for company in CloudPolishProvider.allCases {
      switch await keys.presence(for: company) {
      case .present: return false
      case .unreadable: hasUnreadable = true
      case .absent: break
      }
    }
    return hasUnreadable ? nil : true
  }

  private static func evaluate(
    provider: CloudPolishProvider,
    presence: KeyPresence,
    hasSavedProvider: Bool,
    hasEndpoint: Bool,
    model: CloudPolishModel?,
    isAllowed: Bool
  ) -> SetupStatus {
    switch presence {
    case .unreadable(let error):
      return SetupStatus(incomplete: nil, unreadable: .unreadable(provider, error))
    case .absent:
      if provider.requiresAPIKey {
        return SetupStatus(
          incomplete: hasSavedProvider ? .missingKey(provider) : nil,
          unreadable: nil)
      }
      guard hasSavedProvider || hasEndpoint else {
        return SetupStatus(incomplete: nil, unreadable: nil)
      }
      if !hasEndpoint {
        return SetupStatus(incomplete: .missingEndpoint(provider), unreadable: nil)
      }
      if model == nil {
        return SetupStatus(incomplete: .missingModel(provider), unreadable: nil)
      }
      if !isAllowed {
        return SetupStatus(incomplete: .missingConsent(provider), unreadable: nil)
      }
      return SetupStatus(incomplete: nil, unreadable: nil)
    case .present:
      if !provider.requiresAPIKey && !hasEndpoint {
        return SetupStatus(incomplete: .missingEndpoint(provider), unreadable: nil)
      }
      if model == nil {
        return SetupStatus(incomplete: .missingModel(provider), unreadable: nil)
      }
      if !isAllowed {
        return SetupStatus(incomplete: .missingConsent(provider), unreadable: nil)
      }
      return SetupStatus(incomplete: nil, unreadable: nil)
    }
  }

  private var storedLastEditedProvider: CloudPolishProvider? {
    get {
      defaults != nil
        ? Self.lastEditedProvider(in: defaults)
        : inMemoryLastEditedProvider
    }
    set {
      if let defaults { Self.setLastEditedProvider(newValue, in: defaults) }
      inMemoryLastEditedProvider = newValue
    }
  }

  private var storedDismissedEpisode: String? {
    get {
      defaults != nil
        ? Self.dismissedEpisode(in: defaults)
        : inMemoryDismissedEpisode
    }
    set {
      if let defaults { Self.dismissEpisode(newValue, in: defaults) }
      inMemoryDismissedEpisode = newValue
    }
  }

  /// A company, or Off. Off is saved at once. A company is saved only when it can polish, with a
  /// key, a model and a yes to what it is sent: until then what was chosen goes on, and refusing,
  /// or leaving halfway, changes nothing.
  public func pick(_ company: CloudPolishProvider?) {
    guard let company else { return take(nil) }
    // A company not open yet is taken up when the Keychain answers about its key.
    open(company)
    takeIfAble()
  }

  /// EG-1 was tapped, so no company's row stays open for it.
  public func close() {
    cancelDiscovery()
    open(nil)
  }

  public func discardDraft() {
    cancelDiscovery()
    typedKey = ""
  }

  /// Removing EG-1 while it was on leaves AI polish off.
  public func reload() {
    let before = provider
    let previousSaved = savedSelfHostedConfig
    let previousActive = activeSelfHostedConfig
    saved = settings?.provider
    loadSelfHostedSettings()
    loadPersistedDiscoveredModels()
    if settings?.onDevice != nil {
      storedLastEditedProvider = nil
      lastEditedKeyPresence = nil
    }
    if provider != before {
      refresh()
    } else if let provider {
      let targetSelfHosted = provider == .selfHosted ? savedSelfHostedConfig : nil
      isAllowed = settings?.isAllowed(provider, selfHosted: targetSelfHosted) == true
      model = settings?.model(for: provider)
      if provider == .selfHosted {
        let activeChanged = !SelfHostedEndpointValidator.hasSameDestination(
          previousActive, activeSelfHostedConfig)
        let savedChanged = !SelfHostedEndpointValidator.hasSameDestination(
          previousSaved, savedSelfHostedConfig)
        if activeChanged || savedChanged {
          cancelDiscovery()
        }
        if activeChanged {
          typedKey = ""
          keyProblem = nil
        }
        if savedChanged {
          refreshSelfHostedKeyPresence()
          if !SelfHostedEndpointValidator.hasSameDestination(
            savedSelfHostedConfig, activeSelfHostedConfig)
          {
            refreshActiveSelfHostedKeyPresence()
          }
        } else if activeChanged {
          activeSelfHostedKeyEpoch &+= 1
          activeSelfHostedKeyPresence = savedSelfHostedConfig == nil ? nil : keyPresence
        }
      }
    }
  }

  public func clearIncompleteProvider() {
    storedLastEditedProvider = nil
    lastEditedKeyPresence = nil
    storedDismissedEpisode = nil
    notifyDidChange()
  }

  public func resumeIncompleteIfNeeded() {
    guard saved == nil, tapped == nil, settings?.onDevice == nil,
      let candidate = storedLastEditedProvider
    else { return }
    open(candidate)
  }

  public func retryKeyRead() { refresh(reloadSelfHostedSettings: false) }

  @discardableResult
  public func saveSelfHostedEndpoint() -> Bool {
    switch SelfHostedEndpointValidator.validate(selfHostedEndpointInput) {
    case .failure(let error):
      selfHostedEndpointError = error
      return false
    case .success(let normalized):
      selfHostedEndpointError = nil
      let previousConfig = savedSelfHostedConfig
      let newConfig = SelfHostedConfig(endpointURL: normalized, apiStyle: selfHostedAPIStyle)
      let matchingDraft: (config: SelfHostedConfig, key: String?, models: [CloudPolishModel])? =
        if let draft = verifiedDraftSelfHosted,
          SelfHostedEndpointValidator.hasSameDestination(draft.config, newConfig)
        {
          draft
        } else {
          nil
        }

      settings?.selfHostedAPIStyle = selfHostedAPIStyle
      settings?.selfHostedEndpoint = normalized
      savedSelfHostedConfig = settings?.selfHostedConfig ?? newConfig

      isNormalizingSelfHostedInput = true
      selfHostedEndpointInput = normalized.absoluteString
      isNormalizingSelfHostedInput = false

      if let matchingDraft {
        settings?.saveDiscoveredModels(matchingDraft.models, for: .selfHosted)
        persistedDiscoveredModels[.selfHosted] = matchingDraft.models
        verifiedDraftSelfHosted = nil
        discoveryState = .ready(count: matchingDraft.models.count)
      } else if !SelfHostedEndpointValidator.hasSameDestination(previousConfig, newConfig) {
        cancelDiscovery()
        settings?.saveDiscoveredModels([], for: .selfHosted)
        persistedDiscoveredModels[.selfHosted] = []
      }

      isAllowed = settings?.isAllowed(.selfHosted, selfHosted: savedSelfHostedConfig) == true
      storedDismissedEpisode = nil
      if !SelfHostedEndpointValidator.hasSameDestination(previousConfig, newConfig) {
        refreshSelfHostedKeyPresence()
      }
      if !isOn, settings?.onDevice == nil {
        storedLastEditedProvider = .selfHosted
        if let keyPresence {
          lastEditedKeyPresence = keyPresence
        }
      }
      takeIfAble()
      notifyDidChange()
      return true
    }
  }

  public func selectSelfHostedAPIStyle(_ style: SelfHostedAPIStyle) {
    guard style != selfHostedAPIStyle else { return }
    let previousActive = activeSelfHostedConfig
    selfHostedAPIStyle = style
    cancelDiscovery()
    if settings?.selfHostedEndpoint != nil {
      settings?.selfHostedAPIStyle = style
      savedSelfHostedConfig = settings?.selfHostedConfig
      isAllowed = settings?.isAllowed(.selfHosted, selfHosted: savedSelfHostedConfig) == true
      settings?.saveDiscoveredModels([], for: .selfHosted)
      persistedDiscoveredModels[.selfHosted] = []
      answer = nil
      let currentActive = activeSelfHostedConfig
      if !SelfHostedEndpointValidator.hasSameDestination(previousActive, currentActive) {
        typedKey = ""
        keyProblem = nil
      }
      refreshSelfHostedKeyPresence()
      if !SelfHostedEndpointValidator.hasSameDestination(
        savedSelfHostedConfig, currentActive)
      {
        refreshActiveSelfHostedKeyPresence()
      }
      notifyDidChange()
    } else {
      let currentActive = activeSelfHostedConfig
      if !SelfHostedEndpointValidator.hasSameDestination(previousActive, currentActive) {
        typedKey = ""
        keyProblem = nil
      }
      refreshActiveSelfHostedKeyPresence()
    }
  }

  /// Before the first words can go to a company, the person is asked.
  public func choose(_ picked: CloudPolishModel) {
    if picked.provider == .selfHosted,
      savedSelfHostedConfig == nil || hasUnsavedSelfHostedEndpoint
    {
      guard saveSelfHostedEndpoint() else { return }
    }
    guard isAllowed else {
      asking = picked
      return
    }
    model = picked
    storedDismissedEpisode = nil
    takeIfAble()
    notifyDidChange()
  }

  public func allowSending(with picked: CloudPolishModel) {
    if picked.provider == .selfHosted {
      if savedSelfHostedConfig == nil || hasUnsavedSelfHostedEndpoint {
        guard saveSelfHostedEndpoint() else { return }
      }
      settings?.selfHostedAPIStyle = selfHostedAPIStyle
    }
    let selfHostedTarget = picked.provider == .selfHosted ? savedSelfHostedConfig : nil
    settings?.allow(true, for: picked.provider, selfHosted: selfHostedTarget)
    isAllowed = settings?.isAllowed(picked.provider, selfHosted: selfHostedTarget) ?? true
    model = picked
    storedDismissedEpisode = nil
    takeIfAble()
    notifyDidChange()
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

  /// Saves the choice. It leaves EG-1.
  private func take(_ company: CloudPolishProvider?) {
    let before = provider
    takeUp(company)
    saved = company
    tapped = nil
    storedLastEditedProvider = nil
    lastEditedKeyPresence = nil
    storedDismissedEpisode = nil
    if provider != before { refresh() }
    notifyDidChange()
  }

  public func availableModels(for provider: CloudPolishProvider) -> [CloudPolishModel] {
    let draftModels: [CloudPolishModel]? =
      if provider == .selfHosted, let draft = verifiedDraftSelfHosted {
        draft.models
      } else if verifiedDraftKey?.provider == provider {
        verifiedDraftKey?.models
      } else {
        nil
      }
    let discovered =
      draftModels
      ?? persistedDiscoveredModels[provider]
      ?? settings?.discoveredModels(for: provider)
      ?? []
    let savedModel = provider == self.provider ? model : settings?.model(for: provider)
    return CloudModelDiscovery.merge(
      discovered: discovered,
      for: provider,
      savedModel: savedModel
    )
  }

  /// A model chosen in an older version stays on offer.
  public var models: [CloudPolishModel] {
    provider.map(availableModels(for:)) ?? []
  }

  public func checkKeyAndDiscoverModels() async {
    guard let targetProvider = provider else { return }
    let trimmedDraft = typedKey.trimmingCharacters(in: .whitespacesAndNewlines)
    let effectivePresence =
      targetProvider == .selfHosted ? activeSelfHostedKeyPresence : keyPresence
    let isDraftKey = !trimmedDraft.isEmpty && effectivePresence != .present

    let resolvedSelfHosted: SelfHostedConfig?
    let isDraftEndpoint: Bool
    if targetProvider == .selfHosted {
      if let resolved = activeSelfHostedConfig {
        selfHostedEndpointError = nil
        resolvedSelfHosted = resolved
        isDraftEndpoint =
          savedSelfHostedConfig == nil
          || !SelfHostedEndpointValidator.hasSameDestination(resolved, savedSelfHostedConfig)
      } else {
        let trimmedEndpoint =
          selfHostedEndpointInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedEndpoint.isEmpty {
          selfHostedEndpointError = .empty
        } else if case .failure(let error) = SelfHostedEndpointValidator.validate(trimmedEndpoint) {
          selfHostedEndpointError = error
        } else {
          selfHostedEndpointError = .invalidURL
        }
        return
      }
      if case .unreadable = activeSelfHostedKeyPresence, !isDraftKey {
        return
      }
    } else {
      if targetProvider.requiresAPIKey, !isDraftKey, keyPresence != .present {
        return
      }
      if case .unreadable = keyPresence, !isDraftKey {
        return
      }
      resolvedSelfHosted = nil
      isDraftEndpoint = false
    }

    cancelDiscovery(resetState: false)
    let epoch = discoveryEpoch
    discoveryState = .checking

    let task = Task { @MainActor [weak self] in
      guard let self else { return }
      defer {
        if self.discoveryEpoch == epoch {
          self.discoveryTask = nil
        }
      }

      let apiKey: String?
      if isDraftKey {
        apiKey = trimmedDraft
      } else if targetProvider == .selfHosted {
        let readResult = await self.keys.readKey(
          for: targetProvider, selfHosted: resolvedSelfHosted)
        guard !Task.isCancelled, self.discoveryEpoch == epoch, self.provider == targetProvider
        else { return }
        switch readResult {
        case .found(let key):
          apiKey = key
          self.syncSelfHostedKeyPresence(.present, for: resolvedSelfHosted)
        case .absent:
          self.syncSelfHostedKeyPresence(.absent, for: resolvedSelfHosted)
          apiKey = nil
        case .unreadable(let error):
          self.syncSelfHostedKeyPresence(.unreadable(error), for: resolvedSelfHosted)
          self.discoveryState = .idle
          return
        }
      } else if keyPresence == .present {
        let readResult = await self.keys.readKey(
          for: targetProvider, selfHosted: nil)
        guard !Task.isCancelled, self.discoveryEpoch == epoch, self.provider == targetProvider
        else { return }
        switch readResult {
        case .found(let key):
          apiKey = key
        case .absent:
          self.keyPresence = .absent
          if targetProvider.requiresAPIKey {
            self.discoveryState = .idle
            return
          }
          apiKey = nil
        case .unreadable(let error):
          self.keyPresence = .unreadable(error)
          self.discoveryState = .idle
          return
        }
      } else {
        apiKey = nil
      }

      let result = await self.discoverModels(targetProvider, apiKey, resolvedSelfHosted)
      guard !Task.isCancelled, self.discoveryEpoch == epoch, self.provider == targetProvider
      else { return }

      switch result.verdict {
      case .valid:
        if targetProvider == .selfHosted, let resolvedSelfHosted, isDraftEndpoint || isDraftKey {
          self.verifiedDraftSelfHosted = (resolvedSelfHosted, apiKey, result.models)
        } else if isDraftKey {
          self.verifiedDraftKey = (targetProvider, apiKey ?? "", result.models)
        } else {
          self.settings?.saveDiscoveredModels(result.models, for: targetProvider)
          self.persistedDiscoveredModels[targetProvider] = result.models
        }
        self.discoveryState = .ready(count: result.models.count)
      case .rejected:
        self.discoveryState = .rejected
      case .accessDenied:
        self.discoveryState = .accessDenied
      case .unreachable(let message):
        self.discoveryState = .unreachable(message)
      }
    }
    discoveryTask = task
    await task.value
  }

  public func saveKey() async {
    guard let provider, hasUnsavedTypedKey else { return }
    let targetSelfHosted: SelfHostedConfig?
    if provider == .selfHosted {
      guard let resolved = activeSelfHostedConfig else {
        if case .failure(let error) = SelfHostedEndpointValidator.validate(selfHostedEndpointInput)
        {
          selfHostedEndpointError = error
        } else {
          selfHostedEndpointError = .empty
        }
        return
      }
      selfHostedEndpointError = nil
      targetSelfHosted = resolved
    } else {
      targetSelfHosted = nil
    }

    let key = typedKey
    let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
    let verifiedModels: [CloudPolishModel]? =
      if provider == .selfHosted,
        let draft = verifiedDraftSelfHosted,
        draft.key == trimmedKey,
        SelfHostedEndpointValidator.hasSameDestination(draft.config, targetSelfHosted)
      {
        draft.models
      } else if verifiedDraftKey?.provider == provider && verifiedDraftKey?.key == trimmedKey {
        verifiedDraftKey?.models
      } else {
        nil
      }
    let updatesSavedSelfHosted =
      provider != .selfHosted
      || SelfHostedEndpointValidator.hasSameDestination(targetSelfHosted, savedSelfHostedConfig)
    cancelDiscovery()
    let didChange = await changeKey(
      of: provider, to: .present,
      selfHostedTarget: targetSelfHosted,
      reloadSelfHostedSettings: false,
      orSay: couldNot.save
    ) {
      try await keys.save(key, for: provider, selfHosted: targetSelfHosted)
    }
    guard didChange else { return }
    if let verifiedModels {
      if provider == .selfHosted,
        let targetSelfHosted,
        !SelfHostedEndpointValidator.hasSameDestination(targetSelfHosted, savedSelfHostedConfig)
      {
        verifiedDraftSelfHosted = (targetSelfHosted, trimmedKey, verifiedModels)
      } else {
        settings?.saveDiscoveredModels(verifiedModels, for: provider)
        persistedDiscoveredModels[provider] = verifiedModels
      }
      if self.provider == provider {
        discoveryState = .ready(count: verifiedModels.count)
      }
    }
    if updatesSavedSelfHosted {
      storedDismissedEpisode = nil
      if !isOn, settings?.onDevice == nil {
        storedLastEditedProvider = provider
        lastEditedKeyPresence = .present
      }
      takeIfAble()
    }
    notifyDidChange()
  }

  /// Polish without a key would only fail for key-required providers, so their model goes as well.
  public func removeKey() async {
    guard let provider else { return }
    let targetSelfHosted: SelfHostedConfig?
    if provider == .selfHosted {
      guard let resolved = activeSelfHostedConfig else { return }
      targetSelfHosted = resolved
    } else {
      targetSelfHosted = nil
    }
    let updatesSavedSelfHosted =
      provider != .selfHosted
      || SelfHostedEndpointValidator.hasSameDestination(targetSelfHosted, savedSelfHostedConfig)
    cancelDiscovery()
    let didChange = await changeKey(
      of: provider, to: .absent,
      selfHostedTarget: targetSelfHosted,
      reloadSelfHostedSettings: false,
      orSay: couldNot.remove
    ) {
      try await keys.remove(for: provider, selfHosted: targetSelfHosted)
      if provider.requiresAPIKey {
        settings?.choose(nil, for: provider)
        settings?.saveDiscoveredModels([], for: provider)
      }
    }
    guard didChange else { return }
    if provider.requiresAPIKey {
      persistedDiscoveredModels[provider] = []
    }
    if verifiedDraftKey?.provider == provider { verifiedDraftKey = nil }
    if provider == .selfHosted { verifiedDraftSelfHosted = nil }
    if updatesSavedSelfHosted {
      storedDismissedEpisode = nil
      if settings?.provider == nil, storedLastEditedProvider == provider {
        if provider.requiresAPIKey || savedSelfHostedConfig == nil {
          storedLastEditedProvider = nil
          lastEditedKeyPresence = nil
        } else {
          lastEditedKeyPresence = .absent
        }
      }
    }
    notifyDidChange()
  }

  /// Another company may be chosen before the Keychain answers. The answer is not about that one.
  private func changeKey(
    of changed: CloudPolishProvider,
    to newPresence: KeyPresence,
    selfHostedTarget: SelfHostedConfig? = nil,
    reloadSelfHostedSettings: Bool = true,
    orSay problem: String,
    _ change: () async throws -> Void
  ) async -> Bool {
    guard !isChangingKey else { return false }
    isChangingKey = true
    defer { isChangingKey = false }
    do {
      try await change()
      if changed == provider {
        if changed == .selfHosted {
          let updatesSaved = SelfHostedEndpointValidator.hasSameDestination(
            savedSelfHostedConfig, selfHostedTarget)
          let savedPresenceToShow = updatesSaved ? newPresence : keyPresence
          show(
            keyPresence: savedPresenceToShow,
            reloadSelfHostedSettings: reloadSelfHostedSettings)
          if updatesSaved {
            savedSelfHostedKeyEpoch &+= 1
          }
          if SelfHostedEndpointValidator.hasSameDestination(
            activeSelfHostedConfig, selfHostedTarget)
          {
            activeSelfHostedKeyEpoch &+= 1
            activeSelfHostedKeyPresence = newPresence
          } else {
            refreshActiveSelfHostedKeyPresence()
          }
        } else {
          show(keyPresence: newPresence, reloadSelfHostedSettings: reloadSelfHostedSettings)
        }
      }
      return true
    } catch {
      if changed == provider { keyProblem = problem }
      return false
    }
  }

  /// `trial` polishes a sample with the model, and says what came back or why nothing did.
  public func tryIt(_ trial: (CloudPolishModel) async -> String?) async {
    guard let model else { return }
    isTrying = true
    answer = nil
    let result = await trial(model)
    isTrying = false
    guard model == self.model else { return }
    answer = result
  }

  private func refresh(reloadSelfHostedSettings: Bool = true) {
    show(keyPresence: nil, reloadSelfHostedSettings: reloadSelfHostedSettings)
    guard let provider else {
      if let candidate = storedLastEditedProvider, settings?.onDevice == nil,
        settings?.chosenModel == nil
      {
        let candidateSelfHosted = candidate == .selfHosted ? settings?.selfHostedConfig : nil
        Task {
          let presence = await keys.presence(for: candidate, selfHosted: candidateSelfHosted)
          if self.provider == nil, self.storedLastEditedProvider == candidate {
            self.lastEditedKeyPresence = presence
          }
        }
      }
      return
    }
    if provider == .selfHosted {
      refreshSelfHostedKeyPresence()
      if !SelfHostedEndpointValidator.hasSameDestination(
        savedSelfHostedConfig, activeSelfHostedConfig)
      {
        refreshActiveSelfHostedKeyPresence()
      }
      return
    }
    Task {
      let presence = await keys.presence(for: provider, selfHosted: nil)
      if provider == self.provider, keyPresence == nil {
        keyPresence = presence
        let shouldTrackIncomplete =
          presence == .present && !isOn && settings?.onDevice == nil
        if shouldTrackIncomplete {
          storedLastEditedProvider = provider
          lastEditedKeyPresence = presence
        }
        takeIfAble()
      }
    }
  }

  private func refreshSelfHostedKeyPresence() {
    guard provider == .selfHosted else { return }
    savedSelfHostedKeyEpoch &+= 1
    let epoch = savedSelfHostedKeyEpoch
    keyPresence = nil
    let expectedConfig = savedSelfHostedConfig
    let mirrorsActive = SelfHostedEndpointValidator.hasSameDestination(
      expectedConfig, activeSelfHostedConfig)
    let activeEpoch: UInt64?
    if mirrorsActive {
      activeSelfHostedKeyEpoch &+= 1
      activeEpoch = activeSelfHostedKeyEpoch
      activeSelfHostedKeyPresence = nil
    } else {
      activeEpoch = nil
    }
    Task {
      let presence = await keys.presence(for: .selfHosted, selfHosted: expectedConfig)
      guard self.provider == .selfHosted,
        self.savedSelfHostedKeyEpoch == epoch,
        SelfHostedEndpointValidator.hasSameDestination(
          self.savedSelfHostedConfig, expectedConfig)
      else { return }
      self.keyPresence = presence
      if let activeEpoch,
        self.activeSelfHostedKeyEpoch == activeEpoch,
        SelfHostedEndpointValidator.hasSameDestination(
          self.activeSelfHostedConfig, expectedConfig)
      {
        self.activeSelfHostedKeyPresence = expectedConfig == nil ? nil : presence
      }
      if self.savedSelfHostedConfig != nil, !self.isOn, self.settings?.onDevice == nil {
        self.storedLastEditedProvider = .selfHosted
        self.lastEditedKeyPresence = presence
      }
      self.takeIfAble()
    }
  }

  private func refreshActiveSelfHostedKeyPresence() {
    activeSelfHostedKeyEpoch &+= 1
    let epoch = activeSelfHostedKeyEpoch
    guard provider == .selfHosted, let expectedConfig = activeSelfHostedConfig else {
      activeSelfHostedKeyPresence = nil
      return
    }
    activeSelfHostedKeyPresence = nil
    Task {
      let presence = await keys.presence(for: .selfHosted, selfHosted: expectedConfig)
      guard self.provider == .selfHosted,
        self.activeSelfHostedKeyEpoch == epoch,
        SelfHostedEndpointValidator.hasSameDestination(
          self.activeSelfHostedConfig, expectedConfig)
      else { return }
      self.activeSelfHostedKeyPresence = presence
    }
  }

  private func syncSelfHostedKeyPresence(
    _ presence: KeyPresence, for config: SelfHostedConfig?
  ) {
    if SelfHostedEndpointValidator.hasSameDestination(activeSelfHostedConfig, config) {
      activeSelfHostedKeyEpoch &+= 1
      activeSelfHostedKeyPresence = config == nil ? nil : presence
    }
    if SelfHostedEndpointValidator.hasSameDestination(savedSelfHostedConfig, config) {
      savedSelfHostedKeyEpoch &+= 1
      keyPresence = presence
    }
  }

  private func cancelDiscovery(resetState: Bool = true) {
    discoveryEpoch &+= 1
    discoveryTask?.cancel()
    discoveryTask = nil
    verifiedDraftKey = nil
    verifiedDraftSelfHosted = nil
    if resetState {
      discoveryState = .idle
    }
  }

  private func loadSelfHostedSettings() {
    savedSelfHostedConfig = settings?.selfHostedConfig
    selfHostedAPIStyle = settings?.selfHostedAPIStyle ?? .openAICompatible
    isNormalizingSelfHostedInput = true
    selfHostedEndpointInput = settings?.selfHostedEndpoint?.absoluteString ?? ""
    isNormalizingSelfHostedInput = false
    selfHostedEndpointError = nil
  }

  private func loadPersistedDiscoveredModels() {
    guard let settings else { return }
    for company in CloudPolishProvider.allCases {
      persistedDiscoveredModels[company] = settings.discoveredModels(for: company)
    }
  }

  private func show(keyPresence: KeyPresence?, reloadSelfHostedSettings: Bool = true) {
    cancelDiscovery()
    if reloadSelfHostedSettings {
      loadSelfHostedSettings()
      activeSelfHostedKeyEpoch &+= 1
      activeSelfHostedKeyPresence = nil
    }
    if provider != .selfHosted {
      activeSelfHostedKeyEpoch &+= 1
      activeSelfHostedKeyPresence = nil
    }
    loadPersistedDiscoveredModels()
    typedKey = ""
    keyProblem = nil
    answer = nil
    asking = nil
    self.keyPresence = keyPresence
    isAllowed =
      provider.map {
        let targetSelfHosted = $0 == .selfHosted ? savedSelfHostedConfig : nil
        return settings?.isAllowed($0, selfHosted: targetSelfHosted) == true
      } ?? false
    model = provider.flatMap { settings?.model(for: $0) }
  }

  private func notifyDidChange() {
    NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
  }
}
