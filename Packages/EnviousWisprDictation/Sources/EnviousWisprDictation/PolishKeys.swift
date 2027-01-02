import Dispatch
import EnviousWisprCore
import Security

/// What reading a saved key from the Keychain returned, keeping unreadable errors distinct from
/// missing keys.
public enum KeyReadResult: Equatable, Sendable {
  case found(String)
  case absent
  case unreadable(KeychainError)
}

/// The Keychain, or what stands in for it in a test.
protocol APIKeyStoring: Sendable {
  func keyPresence(for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?) -> KeyPresence
  func readKey(for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?) throws -> String?
  func saveKey(_ key: String, for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?)
    throws
  func deleteKey(for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?) throws
}

extension KeychainAPIKeyStore: APIKeyStoring {}

/// The person's own keys, in the Keychain that the app and the keyboard share. iOS can take long
/// to answer, so the work waits in a line of its own and never holds up the screen.
public struct PolishKeys: Sendable {
  private static let line = DispatchQueue(
    label: "com.enviouswispr.ios.polish-keys", qos: .userInitiated)

  private let appGroup: String
  private let store: any APIKeyStoring

  public init(appGroup: String) {
    self.init(appGroup: appGroup, store: KeychainAPIKeyStore(accessGroup: appGroup))
  }

  init(appGroup: String, store: any APIKeyStoring) {
    self.appGroup = appGroup
    self.store = store
  }

  public func presence(for provider: CloudPolishProvider) async -> KeyPresence {
    await presence(for: provider, selfHosted: nil)
  }

  public func presence(
    for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?
  ) async -> KeyPresence {
    let target = resolvedSelfHosted(for: provider, explicit: selfHosted)
    return await inLine { store.keyPresence(for: provider, selfHosted: target) }
  }

  public func readKey(for provider: CloudPolishProvider) async -> KeyReadResult {
    await readKey(for: provider, selfHosted: nil)
  }

  public func readKey(
    for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?
  ) async -> KeyReadResult {
    let target = resolvedSelfHosted(for: provider, explicit: selfHosted)
    return await inLine {
      do {
        if let key = try store.readKey(for: provider, selfHosted: target) {
          return .found(key)
        }
        return .absent
      } catch let error as KeychainError {
        return .unreadable(error)
      } catch {
        return .unreadable(.operationFailed(errSecParam))
      }
    }
  }

  public func isSaved(for provider: CloudPolishProvider) async -> Bool {
    await isSaved(for: provider, selfHosted: nil)
  }

  public func isSaved(
    for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?
  ) async -> Bool {
    await presence(for: provider, selfHosted: selfHosted) == .present
  }

  /// A yes to sending words goes with the key it was given for. A new key asks again, also after a
  /// backup brought the yes to another iPhone, where the key does not follow.
  public func save(_ key: String, for provider: CloudPolishProvider) async throws {
    try await save(key, for: provider, selfHosted: nil)
  }

  public func save(
    _ key: String, for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?
  ) async throws {
    let target = resolvedSelfHosted(for: provider, explicit: selfHosted)
    forgetYes(for: provider, selfHosted: target)
    try await inLine {
      Result { try store.saveKey(key, for: provider, selfHosted: target) }
    }.get()
  }

  public func remove(for provider: CloudPolishProvider) async throws {
    try await remove(for: provider, selfHosted: nil)
  }

  public func remove(
    for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?
  ) async throws {
    let target = resolvedSelfHosted(for: provider, explicit: selfHosted)
    forgetYes(for: provider, selfHosted: target)
    try await inLine {
      Result { try store.deleteKey(for: provider, selfHosted: target) }
    }.get()
  }

  private func resolvedSelfHosted(
    for provider: CloudPolishProvider, explicit: SelfHostedConfig?
  ) -> SelfHostedConfig? {
    guard provider == .selfHosted else { return nil }
    return explicit ?? PolishSettings(appGroup: appGroup)?.selfHostedConfig
  }

  private func forgetYes(for provider: CloudPolishProvider, selfHosted: SelfHostedConfig?) {
    guard let settings = PolishSettings(appGroup: appGroup) else { return }
    if provider == .selfHosted {
      if let selfHosted,
        !SelfHostedEndpointValidator.hasSameDestination(settings.selfHostedConfig, selfHosted)
      {
        return
      }
      settings.allow(false, for: .selfHosted, selfHosted: selfHosted)
    } else {
      settings.allow(false, for: provider)
    }
  }

  private func inLine<Answer: Sendable>(
    _ work: @escaping @Sendable () -> Answer
  ) async -> Answer {
    await withCheckedContinuation { answer in
      Self.line.async { answer.resume(returning: work()) }
    }
  }
}
