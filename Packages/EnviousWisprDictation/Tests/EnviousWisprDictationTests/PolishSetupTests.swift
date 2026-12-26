import EnviousWisprCore
import Foundation
import Synchronization
import Testing

@testable import EnviousWisprDictation

private final class FakeKeys: PolishKeyKeeping {
  private struct State {
    var saved: Set<CloudPolishProvider> = []
    var refuses = false
  }
  private struct Refused: Error {}
  private let state = Mutex(State())

  init(saved: CloudPolishProvider? = nil) {
    if let saved { state.withLock { _ = $0.saved.insert(saved) } }
  }

  /// The Keychain saves and removes nothing from now on.
  func refuse() { state.withLock { $0.refuses = true } }

  func isSaved(for provider: CloudPolishProvider) async -> Bool {
    state.withLock { $0.saved.contains(provider) }
  }

  func save(_ key: String, for provider: CloudPolishProvider) async throws {
    try state.withLock {
      guard !$0.refuses else { throw Refused() }
      $0.saved.insert(provider)
    }
  }

  func remove(for provider: CloudPolishProvider) async throws {
    try state.withLock {
      guard !$0.refuses else { throw Refused() }
      $0.saved.remove(provider)
    }
  }
}

/// The AI polish page's rules: what is saved, and when. `taken` is what the page told EG-1.
@MainActor private final class Page {
  let name = "polish-setup-\(UUID().uuidString)"
  let settings: PolishSettings
  let keys: FakeKeys
  private(set) var taken: [CloudPolishProvider?] = []
  private(set) var said: [String] = []
  let model: CloudPolishModel

  init(keys: FakeKeys = FakeKeys()) throws {
    let defaults = try #require(UserDefaults(suiteName: name))
    settings = PolishSettings(defaults: defaults)
    self.keys = keys
    model = try #require(CloudPolishModel.choices(for: .claude).first)
  }

  isolated deinit { UserDefaults.standard.removePersistentDomain(forName: name) }

  func setup() -> PolishSetup {
    PolishSetup(
      settings: settings, keys: keys, couldNotSave: "not saved", couldNotRemove: "not removed",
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
}

/// A yes to sending words goes with the key it was given for.
struct PolishKeysTests {
  private struct Keychain: APIKeyStoring {
    var refuses = false
    struct Refused: Error {}
    func keyPresence(for provider: CloudPolishProvider) -> KeyPresence { .absent }
    func saveKey(_ key: String, for provider: CloudPolishProvider) throws {
      if refuses { throw Refused() }
    }
    func deleteKey(for provider: CloudPolishProvider) throws {
      if refuses { throw Refused() }
    }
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
