import EnviousWisprCore
import Foundation
import Synchronization
import Testing

@testable import EnviousWisprDictation

private final class FakeKeys: PolishKeyKeeping {
  private struct KeySlot: Hashable {
    let provider: CloudPolishProvider
    let destinationKey: String?
  }

  private struct State {
    var presence: [KeySlot: KeyPresence] = [:]
    var storedKeys: [KeySlot: String] = [:]
    var refuses = false
  }
  private struct Refused: Error {}
  private let state = Mutex(State())

  private func slot(for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?) -> KeySlot {
    if provider == .selfHosted {
      return KeySlot(
        provider: .selfHosted,
        destinationKey: selfHosted.flatMap { SelfHostedEndpointValidator.destinationKey(for: $0) }
          ?? "__unbound__")
    }
    return KeySlot(provider: provider, destinationKey: nil)
  }

  init(saved: CloudPolishProvider? = nil) {
    if let saved {
      let s = KeySlot(provider: saved, destinationKey: nil)
      state.withLock {
        $0.presence[s] = .present
        $0.storedKeys[s] = "saved-\(saved.rawValue)-key"
      }
    }
  }

  /// The Keychain saves and removes nothing from now on.
  func refuse() { state.withLock { $0.refuses = true } }

  func setPresence(
    _ presence: KeyPresence, for provider: CloudPolishProvider, selfHosted: SelfHostedConfig? = nil
  ) {
    let s = slot(for: provider, selfHosted: selfHosted)
    state.withLock {
      $0.presence[s] = presence
      if presence == .present, $0.storedKeys[s] == nil {
        $0.storedKeys[s] = "saved-\(provider.rawValue)-key"
      } else if presence != .present {
        $0.storedKeys[s] = nil
      }
    }
  }

  func presence(
    for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?
  ) async -> KeyPresence {
    if provider == .selfHosted, selfHosted == nil { return .absent }
    let s = slot(for: provider, selfHosted: selfHosted)
    return state.withLock { $0.presence[s] ?? .absent }
  }

  func readKey(
    for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?
  ) async -> KeyReadResult {
    if provider == .selfHosted, selfHosted == nil { return .absent }
    let s = slot(for: provider, selfHosted: selfHosted)
    return state.withLock { state in
      let current = state.presence[s] ?? .absent
      switch current {
      case .present:
        return .found(state.storedKeys[s] ?? "saved-\(provider.rawValue)-key")
      case .absent:
        return .absent
      case .unreadable(let error):
        return .unreadable(error)
      }
    }
  }

  func save(
    _ key: String, for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?
  ) async throws {
    if provider == .selfHosted,
      selfHosted.flatMap({ SelfHostedEndpointValidator.destinationKey(for: $0) }) == nil
    {
      throw KeychainError.invalidConfiguration
    }
    let s = slot(for: provider, selfHosted: selfHosted)
    try state.withLock {
      guard !$0.refuses else { throw Refused() }
      $0.presence[s] = .present
      $0.storedKeys[s] = key
    }
  }

  func remove(for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?) async throws {
    if provider == .selfHosted, selfHosted == nil { return }
    let s = slot(for: provider, selfHosted: selfHosted)
    try state.withLock {
      guard !$0.refuses else { throw Refused() }
      $0.presence[s] = .absent
      $0.storedKeys[s] = nil
    }
  }
}

/// The AI polish page's rules: what is saved, and when. `taken` is what the page told EG-1.
@MainActor private final class Page {
  let name = "polish-setup-\(UUID().uuidString)"
  let defaults: UserDefaults
  let settings: PolishSettings
  let keys: FakeKeys
  private(set) var taken: [CloudPolishProvider?] = []
  private(set) var said: [String] = []
  let model: CloudPolishModel

  init(keys: FakeKeys = FakeKeys()) throws {
    let defaults = try #require(UserDefaults(suiteName: name))
    self.defaults = defaults
    settings = PolishSettings(defaults: defaults)
    self.keys = keys
    model = try #require(CloudPolishModel.choices(for: .claude).first)
  }

  isolated deinit { UserDefaults.standard.removePersistentDomain(forName: name) }

  func setup(
    discoverModels: @escaping PolishSetup.ModelDiscoverer = { _, _, _ in
      DiscoveryResult(verdict: .valid, models: [])
    }
  ) -> PolishSetup {
    PolishSetup(
      settings: settings, keys: keys, defaults: defaults,
      couldNotSave: "not saved", couldNotRemove: "not removed",
      discoverModels: discoverModels,
      takeUp: { [unowned self] company in
        taken.append(company)
        settings.provider = company
      },
      announce: { [unowned self] in said.append($0) })
  }

  /// Claude saved, with its key, model and yes, as a person who uses it has it.
  static func usingClaude() throws -> Page {
    let page = try Page(keys: FakeKeys(saved: .claude))
    page.settings.choose(page.model, for: .claude)
    page.settings.allow(true, for: .claude)
    page.settings.provider = .claude
    return page
  }
}

@MainActor struct PolishSetupTests {
  @Test func aCompanyIsTakenUpOnlyWithAKeyAModelAndAYes() async throws {
    let page = try Page()
    let setup = page.setup()
    setup.pick(.claude)
    #expect(await eventually { setup.hasKey == false })
    #expect(page.taken.isEmpty)
    setup.typedKey = "a key"
    await setup.saveKey()
    #expect(setup.hasKey == true)
    #expect(page.taken.isEmpty, "there is no model yet")
    setup.choose(page.model)
    #expect(setup.isAsking)
    #expect(page.settings.model(for: .claude) == nil)
    #expect(page.taken.isEmpty, "nothing has been agreed to")
    setup.allowSending(with: page.model)
    #expect(page.taken == [.claude])
    #expect(setup.saved == .claude)
    #expect(setup.isOn)
    #expect(page.settings.chosenModel == page.model)
  }

  /// Saying no, or leaving with the question up, as when the app is closed: whatever polished
  /// before, EG-1 among it, goes on.
  @Test(arguments: [false, true])
  func refusingOrLeavingTheQuestionChangesNothing(isLeft: Bool) async throws {
    let page = try Page(keys: FakeKeys(saved: .claude))
    page.settings.save(provider: nil, onDevice: .on)
    let setup = page.setup()
    setup.pick(.claude)
    #expect(await eventually { setup.hasKey == true })
    setup.choose(page.model)
    #expect(setup.isAsking)
    if isLeft { setup.close() } else { setup.isAsking = false }
    #expect(page.taken.isEmpty)
    #expect(page.settings.onDevice == .on)
    #expect(page.settings.provider == nil)
    #expect(!page.settings.isAllowed(.claude))
    #expect(page.settings.model(for: .claude) == nil)
  }

  @Test func offIsSavedAtOnce() throws {
    let page = try Page.usingClaude()
    let setup = page.setup()
    setup.pick(nil)
    #expect(page.taken == [nil])
    #expect(setup.saved == nil)
    #expect(page.settings.chosenModel == nil)
  }

  @Test func openingThePageChangesNothing() async throws {
    let page = try Page.usingClaude()
    let setup = page.setup()
    #expect(await eventually { setup.hasKey == true })
    #expect(setup.isOn)
    #expect(page.taken.isEmpty)
  }

  @Test func removingTheKeyForgetsTheModel() async throws {
    let page = try Page.usingClaude()
    let setup = page.setup()
    #expect(await eventually { setup.hasKey == true })
    await setup.removeKey()
    #expect(setup.hasKey == false)
    #expect(setup.model == nil)
    #expect(!setup.isOn)
    #expect(page.settings.model(for: .claude) == nil)
    #expect(await page.keys.isSaved(for: .claude) == false)
  }

  @Test func aKeyTheKeychainRefusesIsSaidAndNothingIsTakenUp() async throws {
    let page = try Page()
    page.keys.refuse()
    let setup = page.setup()
    setup.pick(.claude)
    #expect(await eventually { setup.hasKey == false })
    setup.typedKey = "a key"
    await setup.saveKey()
    #expect(setup.keyProblem == "not saved")
    #expect(page.said == ["not saved"])
    #expect(setup.typedKey == "a key", "it need not be typed again")
    #expect(setup.hasKey == false)
    #expect(page.taken.isEmpty)
  }

  @Test func theTrialShowsWhatCameBackForTheModelChosen() async throws {
    let page = try Page.usingClaude()
    let setup = page.setup()
    await setup.tryIt { _ in "Tidied." }
    #expect(setup.answer == "Tidied.")
    #expect(!setup.isTrying)
  }

  @Test func unreadableKeychainDoesNotCollapseIntoMissingKey() async throws {
    let keys = FakeKeys()
    keys.setPresence(.unreadable(.interactionNotAllowed), for: .claude)
    let page = try Page(keys: keys)
    page.settings.provider = .claude
    let setup = page.setup()
    #expect(await eventually { setup.keyPresence == .unreadable(.interactionNotAllowed) })
    #expect(setup.hasKey == nil)
    #expect(setup.keychainError == .interactionNotAllowed)
    #expect(setup.incompleteReason == nil)

    let status = await PolishSetup.currentStatus(
      settings: page.settings, keys: keys, defaults: page.defaults)
    #expect(status.incomplete == nil)
    #expect(status.unreadable == .unreadable(.claude, .interactionNotAllowed))
  }

  @Test func activeProviderDetectsMissingKeyModelAndConsent() async throws {
    let page = try Page()
    page.settings.provider = .claude
    let setup = page.setup()
    #expect(await eventually { setup.keyPresence == .absent })
    #expect(setup.incompleteReason == .missingKey(.claude))

    setup.typedKey = "sk-test"
    await setup.saveKey()
    #expect(setup.incompleteReason == .missingModel(.claude))

    page.settings.choose(page.model, for: .claude)
    setup.reload()
    let reloaded = page.setup()
    #expect(await eventually { reloaded.keyPresence == .present })
    #expect(reloaded.incompleteReason == .missingConsent(.claude))

    page.settings.save(provider: .claude, onDevice: .on)
    let statusWithEG1 = await PolishSetup.currentStatus(
      settings: page.settings, keys: page.keys, defaults: page.defaults)
    #expect(statusWithEG1.incomplete == nil)
  }

  @Test func unsavedProviderWithSavedKeyTracksIncompleteStateUntilOffOrFinished() async throws {
    let page = try Page()
    let openAIModel = try #require(CloudPolishModel.choices(for: .openAI).first)
    let setup = page.setup()
    setup.pick(.openAI)
    #expect(await eventually { setup.keyPresence == .absent })
    #expect(setup.incompleteReason == nil)

    setup.typedKey = "sk-openai"
    await setup.saveKey()
    #expect(setup.incompleteReason == .missingModel(.openAI))

    setup.close()
    #expect(setup.incompleteReason == .missingModel(.openAI))
    let statusModel = await PolishSetup.currentStatus(
      settings: page.settings, keys: page.keys, defaults: page.defaults)
    #expect(statusModel.incomplete == .missingModel(.openAI))

    page.settings.choose(openAIModel, for: .openAI)
    let statusConsent = await PolishSetup.currentStatus(
      settings: page.settings, keys: page.keys, defaults: page.defaults)
    #expect(statusConsent.incomplete == .missingConsent(.openAI))

    let reopened = page.setup()
    #expect(await eventually { reopened.incompleteReason == .missingConsent(.openAI) })

    reopened.pick(nil)
    #expect(reopened.incompleteReason == nil)
    let statusOff = await PolishSetup.currentStatus(
      settings: page.settings, keys: page.keys, defaults: page.defaults)
    #expect(statusOff.incomplete == nil)
  }

  @Test func removingKeyFromActiveProviderLeavesMissingKeyIncompleteReason() async throws {
    let page = try Page.usingClaude()
    let setup = page.setup()
    #expect(await eventually { setup.hasKey == true })
    await setup.removeKey()
    #expect(page.settings.provider == .claude)
    #expect(setup.incompleteReason == .missingKey(.claude))
  }

  @Test func hasUnsavedTypedKeyIgnoresWhitespaceAndNewlines() throws {
    let page = try Page()
    let setup = page.setup()
    #expect(!setup.hasUnsavedTypedKey)
    setup.typedKey = "   \n\t  "
    #expect(!setup.hasUnsavedTypedKey)
    setup.typedKey = " sk-real-key "
    #expect(setup.hasUnsavedTypedKey)
  }

  @Test func episodeDismissalPersistsAndClearsOnSetupChange() async throws {
    let page = try Page()
    let setup = page.setup()
    setup.pick(.claude)
    #expect(await eventually { setup.keyPresence == .absent })
    setup.typedKey = "sk-test"
    await setup.saveKey()

    let episode = try #require(setup.incompleteReason?.episodeKey)
    PolishSetup.dismissEpisode(episode, in: page.defaults)
    #expect(PolishSetup.dismissedEpisode(in: page.defaults) == episode)

    await setup.removeKey()
    #expect(PolishSetup.dismissedEpisode(in: page.defaults) == nil)
  }

  @Test func restoredChosenModelWithMissingOrUnreadableKeyReportsRecovery() async throws {
    let absentPage = try Page.usingClaude()
    absentPage.keys.setPresence(.absent, for: .claude)
    #expect(absentPage.settings.chosenModel != nil)
    let absentSetup = absentPage.setup()
    #expect(await eventually { absentSetup.keyPresence == .absent })
    #expect(absentSetup.incompleteReason == .missingKey(.claude))
    let absentStatus = await PolishSetup.currentStatus(
      settings: absentPage.settings, keys: absentPage.keys, defaults: absentPage.defaults)
    #expect(absentStatus.incomplete == .missingKey(.claude))
    #expect(absentStatus.unreadable == nil)

    let unreadablePage = try Page.usingClaude()
    unreadablePage.keys.setPresence(.unreadable(.interactionNotAllowed), for: .claude)
    #expect(unreadablePage.settings.chosenModel != nil)
    let unreadableSetup = unreadablePage.setup()
    #expect(
      await eventually { unreadableSetup.keyPresence == .unreadable(.interactionNotAllowed) })
    #expect(unreadableSetup.incompleteReason == nil)
    #expect(unreadableSetup.keychainError == .interactionNotAllowed)
    let unreadableStatus = await PolishSetup.currentStatus(
      settings: unreadablePage.settings, keys: unreadablePage.keys,
      defaults: unreadablePage.defaults)
    #expect(unreadableStatus.incomplete == nil)
    #expect(unreadableStatus.unreadable == .unreadable(.claude, .interactionNotAllowed))
  }

  @Test func onDeviceWaitingSuppressesCloudIncompleteBannerAndLastEditedState() async throws {
    let page = try Page()
    let setup = page.setup()
    setup.pick(.openAI)
    #expect(await eventually { setup.keyPresence == .absent })
    setup.typedKey = "sk-openai"
    await setup.saveKey()
    #expect(setup.incompleteReason == .missingModel(.openAI))

    page.settings.save(provider: nil, onDevice: .waiting)
    setup.reload()
    #expect(setup.incompleteReason == nil)
    let status = await PolishSetup.currentStatus(
      settings: page.settings, keys: page.keys, defaults: page.defaults)
    #expect(status == PolishSetup.SetupStatus(incomplete: nil, unreadable: nil))

    // Even saving a key while EG-1 is downloading does not record a stale incomplete cloud state.
    setup.pick(.claude)
    #expect(await eventually { setup.keyPresence == .absent })
    setup.typedKey = "sk-claude"
    await setup.saveKey()
    #expect(PolishSetup.lastEditedProvider(in: page.defaults) == nil)
    #expect(setup.incompleteReason == nil)
  }

  @Test func unreadableWithNoSavedProviderPreservesThreeValuedAbsenceAndUnreadableBanner()
    async throws
  {
    let keys = FakeKeys()
    keys.setPresence(.unreadable(.interactionNotAllowed), for: .openAI)
    #expect(await PolishSetup.cloudKeyAbsence(keys: keys) == nil)

    keys.setPresence(.present, for: .claude)
    #expect(await PolishSetup.cloudKeyAbsence(keys: keys) == false)

    let allAbsent = FakeKeys()
    #expect(await PolishSetup.cloudKeyAbsence(keys: allAbsent) == true)

    let page = try Page(keys: keys)
    PolishSetup.setLastEditedProvider(.openAI, in: page.defaults)
    let status = await PolishSetup.currentStatus(
      settings: page.settings, keys: keys, defaults: page.defaults)
    #expect(status.incomplete == nil)
    #expect(status.unreadable == .unreadable(.openAI, .interactionNotAllowed))
  }

  @Test func failedKeychainChangeDoesNotMutateLastEditedOrDismissedState() async throws {
    let page = try Page()
    page.keys.refuse()
    PolishSetup.dismissEpisode("missingModel:claude", in: page.defaults)
    let setup = page.setup()
    setup.pick(.claude)
    #expect(await eventually { setup.keyPresence == .absent })
    setup.typedKey = "sk-fail"
    await setup.saveKey()
    #expect(setup.keyProblem == "not saved")
    #expect(PolishSetup.lastEditedProvider(in: page.defaults) == nil)
    #expect(PolishSetup.dismissedEpisode(in: page.defaults) == "missingModel:claude")
  }

  @Test func savedKeyDiscoveryPersistsModelsWithoutAutoConsentAndClearsOnRemove() async throws {
    let page = try Page()
    let discovered = [CloudPolishModel(provider: .openAI, id: "gpt-4o")]
    let setup = page.setup { _, _, _ in
      DiscoveryResult(verdict: .valid, models: discovered)
    }

    setup.pick(.openAI)
    #expect(await eventually { setup.hasKey == false })
    setup.typedKey = "sk-openai-live"
    await setup.saveKey()
    #expect(setup.hasKey == true)

    await setup.checkKeyAndDiscoverModels()
    #expect(setup.discoveryState == .ready(count: 1))
    #expect(setup.models.contains(where: { $0.id == "gpt-4o" }))
    #expect(page.settings.discoveredModels(for: .openAI) == discovered)
    #expect(!setup.isAllowed)
    #expect(page.taken.isEmpty)

    await setup.removeKey()
    #expect(setup.discoveryState == .idle)
    #expect(page.settings.discoveredModels(for: .openAI).isEmpty)
    #expect(!setup.models.contains(where: { $0.id == "gpt-4o" }))
  }

  @Test func unsavedDraftKeyDiscoveryStaysTransientUntilSavedAndClearsOnDiscard() async throws {
    let page = try Page()
    let discovered = [CloudPolishModel(provider: .openAI, id: "gpt-4o")]
    let setup = page.setup { _, _, _ in
      DiscoveryResult(verdict: .valid, models: discovered)
    }

    setup.pick(.openAI)
    #expect(await eventually { setup.hasKey == false })
    setup.typedKey = "  sk-draft-openai  "

    await setup.checkKeyAndDiscoverModels()
    #expect(setup.discoveryState == .ready(count: 1))
    #expect(setup.models.contains(where: { $0.id == "gpt-4o" }))
    #expect(page.settings.discoveredModels(for: .openAI).isEmpty)

    setup.discardDraft()
    #expect(setup.typedKey.isEmpty)
    #expect(setup.discoveryState == .idle)
    #expect(!setup.models.contains(where: { $0.id == "gpt-4o" }))

    // Re-verify draft key, then save: verified models persist into PolishSettings.
    setup.typedKey = "sk-draft-openai"
    await setup.checkKeyAndDiscoverModels()
    #expect(setup.discoveryState == .ready(count: 1))
    await setup.saveKey()
    #expect(page.settings.discoveredModels(for: .openAI) == discovered)
    #expect(setup.models.contains(where: { $0.id == "gpt-4o" }))
  }

  @Test func switchingProviderCancelsInFlightDiscoveryAndDropsStaleResult() async throws {
    let page = try Page(keys: FakeKeys(saved: .openAI))
    page.keys.setPresence(.present, for: .claude)

    let started = AsyncStream.makeStream(of: Void.self)
    let release = AsyncStream.makeStream(of: Void.self)

    let setup = page.setup { provider, _, _ in
      started.continuation.yield()
      for await _ in release.stream {}
      return DiscoveryResult(
        verdict: .valid,
        models: [CloudPolishModel(provider: provider, id: "gpt-4o")]
      )
    }

    setup.pick(.openAI)
    #expect(await eventually { setup.hasKey == true })

    let task = Task { await setup.checkKeyAndDiscoverModels() }
    var iterator = started.stream.makeAsyncIterator()
    _ = await iterator.next()
    #expect(setup.discoveryState == .checking)

    setup.pick(.claude)
    #expect(await eventually { setup.provider == .claude && setup.hasKey == true })
    release.continuation.finish()
    await task.value

    #expect(setup.provider == .claude)
    #expect(setup.discoveryState == .idle)
    #expect(page.settings.discoveredModels(for: .openAI).isEmpty)
  }

  @Test func unreadableKeychainSkipsDiscoveryWithoutNetworkCall() async throws {
    let keys = FakeKeys()
    keys.setPresence(.unreadable(.interactionNotAllowed), for: .claude)
    let page = try Page(keys: keys)
    page.settings.provider = .claude

    let called = Mutex(false)
    let setup = page.setup { _, _, _ in
      called.withLock { $0 = true }
      return DiscoveryResult(verdict: .valid, models: [])
    }
    #expect(await eventually { setup.keyPresence == .unreadable(.interactionNotAllowed) })

    await setup.checkKeyAndDiscoverModels()
    #expect(!called.withLock { $0 })
    #expect(setup.discoveryState == .idle)
  }

  @Test func editingDraftKeyClearsErrorVerdictAndFailedRecheckClearsVerifiedModels() async throws {
    let page = try Page()
    let verdict = Mutex<DiscoveryResult>(
      DiscoveryResult(verdict: .rejected, models: [])
    )
    let setup = page.setup { _, _, _ in
      verdict.withLock { $0 }
    }

    setup.pick(.openAI)
    #expect(await eventually { setup.hasKey == false })
    setup.typedKey = "sk-bad"
    await setup.checkKeyAndDiscoverModels()
    #expect(setup.discoveryState == .rejected)

    // Whitespace-only edit preserves the current discovery state.
    setup.typedKey = " sk-bad "
    #expect(setup.discoveryState == .rejected)

    // Editing the key text clears the stale error verdict.
    setup.typedKey = "sk-good"
    #expect(setup.discoveryState == .idle)

    // Verify valid draft key, then fail recheck: stale verified models must clear.
    verdict.withLock {
      $0 = DiscoveryResult(
        verdict: .valid,
        models: [CloudPolishModel(provider: .openAI, id: "gpt-4o")]
      )
    }
    await setup.checkKeyAndDiscoverModels()
    #expect(setup.discoveryState == .ready(count: 1))
    #expect(setup.models.contains(where: { $0.id == "gpt-4o" }))

    verdict.withLock { $0 = DiscoveryResult(verdict: .accessDenied, models: []) }
    await setup.checkKeyAndDiscoverModels()
    #expect(setup.discoveryState == .accessDenied)
    #expect(!setup.models.contains(where: { $0.id == "gpt-4o" }))
  }

  @Test func selfHostedWorksWithoutAPIKeyAndResetsConsentOnHostOrStyleChange() async throws {
    let page = try Page()
    let discovered = [
      CloudPolishModel(provider: .selfHosted, id: "qwen3:8b", supportsThinking: true)
    ]
    let receivedArgs = Mutex<[(CloudPolishProvider, String?, SelfHostedConfig?)]>([])
    let setup = page.setup { provider, apiKey, config in
      receivedArgs.withLock { $0.append((provider, apiKey, config)) }
      return DiscoveryResult(verdict: .valid, models: discovered)
    }

    setup.pick(.selfHosted)
    #expect(await eventually { setup.keyPresence == .absent })
    #expect(setup.hasKey == false)
    #expect(!setup.isOn)
    #expect(setup.incompleteReason == nil)

    // Invalid endpoint does not mutate settings.
    setup.selfHostedEndpointInput = "http://mac.tailnet.ts.net:11434"
    #expect(!setup.saveSelfHostedEndpoint())
    #expect(setup.selfHostedEndpointError == .httpNotAllowedForRemoteHost)
    #expect(page.settings.selfHostedEndpoint == nil)

    // Valid local endpoint + Ollama style persists before provider activation.
    setup.selectSelfHostedAPIStyle(.ollama)
    setup.selfHostedEndpointInput = "http://192.168.1.20:11434/"
    #expect(setup.saveSelfHostedEndpoint())
    #expect(await eventually { setup.keyPresence == .absent })
    #expect(page.settings.selfHostedEndpoint?.absoluteString == "http://192.168.1.20:11434")
    #expect(page.settings.selfHostedAPIStyle == .ollama)
    #expect(page.settings.provider == nil)
    #expect(setup.incompleteReason == .missingModel(.selfHosted))

    // Discovery succeeds without an API key.
    await setup.checkKeyAndDiscoverModels()
    #expect(setup.discoveryState == .ready(count: 1))
    let firstArg = try #require(receivedArgs.withLock { $0.first })
    #expect(firstArg.0 == .selfHosted)
    #expect(firstArg.1 == nil)
    #expect(firstArg.2?.apiStyle == .ollama)

    let model = try #require(setup.models.first { $0.id == "qwen3:8b" })
    setup.choose(model)
    #expect(setup.isAsking)
    #expect(page.taken.isEmpty)
    #expect(setup.incompleteReason == .missingModel(.selfHosted))

    setup.allowSending(with: model)
    #expect(page.taken == [.selfHosted])
    #expect(setup.isOn)
    #expect(setup.incompleteReason == nil)
    #expect(page.settings.chosenModel == model)

    // Changing host resets consent and clears chosenModel until re-consented.
    setup.selfHostedEndpointInput = "http://192.168.1.99:11434"
    #expect(setup.saveSelfHostedEndpoint())
    #expect(await eventually { setup.keyPresence == .absent })
    #expect(!setup.isAllowed)
    #expect(!setup.isOn)
    #expect(page.settings.chosenModel == nil)
    #expect(setup.incompleteReason == .missingConsent(.selfHosted))

    setup.allowSending(with: model)
    #expect(setup.isOn)
    #expect(page.settings.chosenModel == model)

    // Changing API style also resets consent.
    setup.selectSelfHostedAPIStyle(.openAICompatible)
    #expect(!setup.isAllowed)
    #expect(!setup.isOn)
    #expect(page.settings.chosenModel == nil)
  }

  @Test func selfHostedActiveProviderWithoutEndpointReportsMissingEndpointNotMissingKey()
    async throws
  {
    let page = try Page()
    page.settings.provider = .selfHosted
    let setup = page.setup()
    #expect(await eventually { setup.keyPresence == .absent })
    #expect(setup.incompleteReason == .missingEndpoint(.selfHosted))
    let status = await PolishSetup.currentStatus(
      settings: page.settings, keys: page.keys, defaults: page.defaults)
    #expect(status.incomplete == .missingEndpoint(.selfHosted))
    #expect(status.unreadable == nil)
  }

  @Test
  func selfHostedIsolatesKeysAndConsentAcrossBasePathsAndIgnoresLegacyConsent() async throws {
    let page = try Page()
    let setup = page.setup()

    setup.pick(.selfHosted)
    #expect(await eventually { setup.keyPresence == .absent })

    // Configure Server A (/team-a) with an API key, model, and consent.
    setup.selfHostedEndpointInput = "https://proxy.example.com/team-a"
    #expect(setup.saveSelfHostedEndpoint())
    setup.typedKey = "sk-team-a"
    await setup.saveKey()
    #expect(setup.keyPresence == .present)
    let serverA = try #require(setup.savedSelfHostedConfig)
    #expect(await page.keys.readKey(for: .selfHosted, selfHosted: serverA) == .found("sk-team-a"))

    let model = CloudPolishModel(provider: .selfHosted, id: "qwen2.5-7b")
    setup.choose(model)
    setup.allowSending(with: model)
    #expect(setup.isOn)
    #expect(page.settings.chosenModel == model)

    // Changing only the reverse-proxy base path (/team-a -> /team-b) isolates key and consent.
    setup.selfHostedEndpointInput = "https://proxy.example.com/team-b"
    #expect(setup.saveSelfHostedEndpoint())
    #expect(await eventually { setup.keyPresence == .absent })
    #expect(!setup.isAllowed)
    #expect(!setup.isOn)
    #expect(page.settings.chosenModel == nil)
    #expect(setup.incompleteReason == .missingConsent(.selfHosted))
    // Server A's key remains untouched under Server A, never exposed as Server B's key.
    #expect(await page.keys.readKey(for: .selfHosted, selfHosted: serverA) == .found("sk-team-a"))

    // Legacy unbound consent key ("polish.allowed.selfHosted") must never satisfy consent.
    page.defaults.set(true, forKey: "polish.allowed.selfHosted")
    #expect(!page.settings.isAllowed(.selfHosted))
    #expect(page.settings.chosenModel == nil)
  }

  @Test
  func selfHostedPreservesDiscoveredDraftOnNormalizationAndUnsavedDraftsAcrossKeySave()
    async throws
  {
    let page = try Page()
    let discovered = [
      CloudPolishModel(provider: .selfHosted, id: "qwen3:8b", supportsThinking: true)
    ]
    let setup = page.setup { _, _, _ in
      DiscoveryResult(verdict: .valid, models: discovered)
    }

    setup.pick(.selfHosted)
    #expect(await eventually { setup.keyPresence == .absent })

    // 1. Discover against trailing-slash URL, then normalize on save without losing models/state.
    setup.selectSelfHostedAPIStyle(.ollama)
    setup.selfHostedEndpointInput = "http://localhost:11434/"
    await setup.checkKeyAndDiscoverModels()
    #expect(setup.discoveryState == .ready(count: 1))
    #expect(setup.models.first?.supportsThinking == true)

    #expect(setup.saveSelfHostedEndpoint())
    #expect(setup.selfHostedEndpointInput == "http://localhost:11434")
    #expect(setup.discoveryState == .ready(count: 1))
    #expect(page.settings.discoveredModels(for: .selfHosted).first?.supportsThinking == true)

    // 2. Unsaved endpoint + style drafts survive saveKey() and removeKey().
    setup.selfHostedEndpointInput = "https://draft.example.com/custom"
    setup.selectSelfHostedAPIStyle(.openAICompatible)
    setup.typedKey = "sk-draft-secret"
    await setup.saveKey()
    #expect(setup.selfHostedEndpointInput == "https://draft.example.com/custom")
    #expect(setup.selfHostedAPIStyle == .openAICompatible)
    let draftConfig = try #require(setup.activeSelfHostedConfig)
    #expect(
      await page.keys.readKey(for: .selfHosted, selfHosted: draftConfig)
        == .found("sk-draft-secret"))

    setup.selfHostedEndpointInput = "http://192.168.1.77:11434"
    setup.selectSelfHostedAPIStyle(.ollama)
    await setup.removeKey()
    #expect(setup.selfHostedEndpointInput == "http://192.168.1.77:11434")
    #expect(setup.selfHostedAPIStyle == .ollama)
  }

  @Test
  func selfHostedDraftServerKeySaveRemoveAndDiscoveryUseActiveDestination() async throws {
    let page = try Page()
    let discovered = [CloudPolishModel(provider: .selfHosted, id: "qwen2.5-7b")]
    let discoveryCalls = Mutex<[(CloudPolishProvider, String?, SelfHostedConfig?)]>([])
    let setup = page.setup { provider, apiKey, config in
      discoveryCalls.withLock { $0.append((provider, apiKey, config)) }
      return DiscoveryResult(verdict: .valid, models: discovered)
    }

    setup.pick(.selfHosted)
    #expect(await eventually { setup.keyPresence == .absent })

    // 1. Save /team-a with no key, choose a model, and allow sending.
    setup.selfHostedEndpointInput = "https://proxy.example.com/team-a"
    #expect(setup.saveSelfHostedEndpoint())
    #expect(await eventually { setup.activeSelfHostedKeyPresence == .absent })
    let teamA = try #require(setup.savedSelfHostedConfig)
    let model = CloudPolishModel(provider: .selfHosted, id: "qwen2.5-7b")
    setup.choose(model)
    setup.allowSending(with: model)
    #expect(setup.isOn)
    #expect(setup.keyPresence == .absent)
    #expect(setup.activeSelfHostedKeyPresence == .absent)

    // 2. Edit address to draft /team-b without saving it; saved /team-a readiness stays on.
    setup.selfHostedEndpointInput = "https://proxy.example.com/team-b"
    #expect(setup.hasUnsavedSelfHostedEndpoint)
    #expect(setup.savedSelfHostedConfig == teamA)
    let draftTeamB = try #require(setup.activeSelfHostedConfig)
    #expect(draftTeamB.endpointURL.absoluteString == "https://proxy.example.com/team-b")
    #expect(setup.isOn)
    #expect(setup.incompleteReason == nil)
    #expect(await eventually { setup.activeSelfHostedKeyPresence == .absent })

    // 3. Save a key for draft /team-b: active row updates, saved /team-a stays intact.
    setup.typedKey = "sk-team-b"
    await setup.saveKey()
    #expect(setup.activeSelfHostedKeyPresence == .present)
    #expect(setup.keyPresence == .absent)
    #expect(setup.isOn)
    #expect(
      await page.keys.readKey(for: .selfHosted, selfHosted: draftTeamB) == .found("sk-team-b"))
    #expect(await page.keys.readKey(for: .selfHosted, selfHosted: teamA) == .absent)

    // 4. Fetch models on draft /team-b reads /team-b's saved key directly.
    await setup.checkKeyAndDiscoverModels()
    let authedCall = try #require(discoveryCalls.withLock { $0.last })
    #expect(authedCall.0 == .selfHosted)
    #expect(authedCall.1 == "sk-team-b")
    #expect(authedCall.2 == draftTeamB)

    // 5. Remove key targets draft /team-b (not /team-a), clears Keychain, and keeps /team-a on.
    await setup.removeKey()
    #expect(setup.activeSelfHostedKeyPresence == .absent)
    #expect(await page.keys.readKey(for: .selfHosted, selfHosted: draftTeamB) == .absent)
    #expect(setup.keyPresence == .absent)
    #expect(setup.isOn)
    #expect(setup.isAllowed)

    // 6. Subsequent Fetch models on draft /team-b sends no key.
    await setup.checkKeyAndDiscoverModels()
    let unauthedCall = try #require(discoveryCalls.withLock { $0.last })
    #expect(unauthedCall.0 == .selfHosted)
    #expect(unauthedCall.1 == nil)
    #expect(unauthedCall.2 == draftTeamB)

    // 7. When /team-a itself has a saved key, draft /team-b save/remove preserves /team-a's key
    //    and switching draft destinations/styles refreshes activeSelfHostedKeyPresence cleanly.
    setup.selfHostedEndpointInput = "https://proxy.example.com/team-a"
    #expect(await eventually { setup.activeSelfHostedKeyPresence == .absent })
    setup.typedKey = "sk-team-a"
    await setup.saveKey()
    #expect(setup.keyPresence == .present)
    #expect(setup.activeSelfHostedKeyPresence == .present)
    #expect(setup.isOn)

    setup.selfHostedEndpointInput = "https://proxy.example.com/team-b"
    #expect(await eventually { setup.activeSelfHostedKeyPresence == .absent })
    #expect(setup.keyPresence == .present)
    #expect(setup.isOn)

    setup.typedKey = "sk-team-b-second"
    await setup.saveKey()
    #expect(setup.activeSelfHostedKeyPresence == .present)
    await setup.removeKey()
    #expect(setup.activeSelfHostedKeyPresence == .absent)
    #expect(await page.keys.readKey(for: .selfHosted, selfHosted: draftTeamB) == .absent)
    #expect(await page.keys.readKey(for: .selfHosted, selfHosted: teamA) == .found("sk-team-a"))
    #expect(setup.keyPresence == .present)
    #expect(setup.isOn)

    // Switching back to /team-a refreshes activeSelfHostedKeyPresence to .present.
    setup.selfHostedEndpointInput = "https://proxy.example.com/team-a"
    #expect(await eventually { setup.activeSelfHostedKeyPresence == .present })

    // Switching API style on a draft refreshes activeSelfHostedKeyPresence to that style's key.
    setup.selfHostedEndpointInput = "https://proxy.example.com/team-b"
    #expect(await eventually { setup.activeSelfHostedKeyPresence == .absent })
    setup.selectSelfHostedAPIStyle(.ollama)
    let teamBOllama = try #require(setup.activeSelfHostedConfig)
    page.keys.setPresence(.present, for: .selfHosted, selfHosted: teamBOllama)
    setup.selectSelfHostedAPIStyle(.openAICompatible)
    #expect(await eventually { setup.activeSelfHostedKeyPresence == .absent })
    setup.selectSelfHostedAPIStyle(.ollama)
    #expect(await eventually { setup.activeSelfHostedKeyPresence == .present })
  }

  @Test
  func selfHostedDraftKeyClearedOnDestinationChangeAndNeverSentToOtherServer() async throws {
    let page = try Page()
    let discovered = [CloudPolishModel(provider: .selfHosted, id: "qwen2.5-7b")]
    let discoveryCalls = Mutex<[(CloudPolishProvider, String?, SelfHostedConfig?)]>([])
    let setup = page.setup { provider, apiKey, config in
      discoveryCalls.withLock { $0.append((provider, apiKey, config)) }
      return DiscoveryResult(verdict: .valid, models: discovered)
    }

    setup.pick(.selfHosted)
    #expect(await eventually { setup.keyPresence == .absent })

    // 1. Save Server A with its own key.
    setup.selfHostedEndpointInput = "https://a.example.com/team-a"
    #expect(setup.saveSelfHostedEndpoint())
    let serverA = try #require(setup.savedSelfHostedConfig)
    setup.typedKey = "sk-team-a"
    await setup.saveKey()
    #expect(setup.keyPresence == .present)
    #expect(setup.activeSelfHostedKeyPresence == .present)

    // 2. Edit address to draft Server B and paste B's key without saving.
    setup.selfHostedEndpointInput = "https://b.example.com/team-b"
    #expect(await eventually { setup.activeSelfHostedKeyPresence == .absent })
    setup.typedKey = "sk-team-b"
    #expect(setup.typedKey == "sk-team-b")

    // Formatting-only edit on the exact same destination preserves typedKey.
    setup.selfHostedEndpointInput = "https://b.example.com/team-b/"
    #expect(setup.typedKey == "sk-team-b")

    // 3. Edit address back to Server A: typedKey must clear and Fetch models must send A's key.
    setup.selfHostedEndpointInput = "https://a.example.com/team-a"
    #expect(setup.typedKey.isEmpty)
    #expect(await eventually { setup.activeSelfHostedKeyPresence == .present })

    await setup.checkKeyAndDiscoverModels()
    let call = try #require(discoveryCalls.withLock { $0.last })
    let calledConfig = try #require(call.2)
    let modelsURL = SelfHostedEndpointValidator.endpointURL(
      base: calledConfig.endpointURL, appendingPath: "/v1/models")
    #expect(call.0 == .selfHosted)
    #expect(call.1 == "sk-team-a")
    #expect(calledConfig == serverA)
    #expect(modelsURL?.absoluteString == "https://a.example.com/team-a/v1/models")

    // 4. API style change on a draft clears typedKey as well.
    setup.selfHostedEndpointInput = "https://b.example.com/team-b"
    #expect(await eventually { setup.activeSelfHostedKeyPresence == .absent })
    setup.typedKey = "sk-team-b"
    setup.selectSelfHostedAPIStyle(.ollama)
    #expect(setup.typedKey.isEmpty)

    // 5. Settings reload changing destination clears typedKey and reloads saved config.
    let serverC = SelfHostedConfig(
      endpointURL: try #require(URL(string: "https://c.example.com/team-c")),
      apiStyle: .openAICompatible)
    page.settings.selfHostedEndpoint = serverC.endpointURL
    page.settings.selfHostedAPIStyle = serverC.apiStyle
    setup.typedKey = "sk-team-b-ollama"
    setup.reload()
    #expect(setup.typedKey.isEmpty)
    #expect(setup.activeSelfHostedConfig == serverC)
  }
}

/// A yes to sending words goes with the key it was given for.
struct PolishKeysTests {
  private struct Keychain: APIKeyStoring {
    var presence: KeyPresence = .absent
    var storedKey: String? = nil
    var error: KeychainError? = nil
    var refuses = false
    struct Refused: Error {}
    func keyPresence(
      for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?
    ) -> KeyPresence {
      presence
    }
    func readKey(
      for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?
    ) throws -> String? {
      if let error { throw error }
      return storedKey
    }
    func saveKey(
      _ key: String, for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?
    ) throws {
      if refuses { throw Refused() }
    }
    func deleteKey(
      for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?
    ) throws {
      if refuses { throw Refused() }
    }
  }

  @Test func presencePreservesPresentAbsentAndUnreadableStates() async {
    let name = "polish-keys-presence-\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: name) }
    for expected: KeyPresence in [.present, .absent, .unreadable(.missingEntitlement)] {
      let keys = PolishKeys(appGroup: name, store: Keychain(presence: expected))
      #expect(await keys.presence(for: .claude) == expected)
      #expect(await keys.isSaved(for: .claude) == (expected == .present))
    }
  }

  @Test func readKeyPreservesFoundAbsentAndUnreadableStates() async {
    let name = "polish-keys-read-\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: name) }
    let found = PolishKeys(
      appGroup: name, store: Keychain(presence: .present, storedKey: "sk-secret"))
    #expect(await found.readKey(for: .claude) == .found("sk-secret"))

    let absent = PolishKeys(appGroup: name, store: Keychain(presence: .absent, storedKey: nil))
    #expect(await absent.readKey(for: .claude) == .absent)

    let unreadable = PolishKeys(
      appGroup: name,
      store: Keychain(presence: .unreadable(.interactionNotAllowed), error: .interactionNotAllowed))
    #expect(await unreadable.readKey(for: .claude) == .unreadable(.interactionNotAllowed))
  }

  @Test(arguments: [false, true])
  func aNewKeyOrARemovedOneAsksAgain(refuses: Bool) async throws {
    let name = "polish-keys-\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: name) }
    let settings = try #require(PolishSettings(appGroup: name))
    let keys = PolishKeys(appGroup: name, store: Keychain(refuses: refuses))
    settings.allow(true, for: .claude)
    settings.allow(true, for: .openAI)
    try? await keys.save("a key", for: .claude)
    #expect(!settings.isAllowed(.claude))
    #expect(settings.isAllowed(.openAI), "another company's yes stays")
    settings.allow(true, for: .claude)
    try? await keys.remove(for: .claude)
    #expect(!settings.isAllowed(.claude))
  }
}
