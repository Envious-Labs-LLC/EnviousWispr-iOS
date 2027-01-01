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
  func keyPresence(for provider: CloudPolishProvider) -> KeyPresence
  func readKey(for provider: CloudPolishProvider) throws -> String?
  func saveKey(_ key: String, for provider: CloudPolishProvider) throws
  func deleteKey(for provider: CloudPolishProvider) throws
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
    await inLine { store.keyPresence(for: provider) }
  }

  public func readKey(for provider: CloudPolishProvider) async -> KeyReadResult {
    await inLine {
      do {
        if let key = try store.readKey(for: provider) {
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
    await presence(for: provider) == .present
  }

  /// A yes to sending words goes with the key it was given for. A new key asks again, also after a
  /// backup brought the yes to another iPhone, where the key does not follow.
  public func save(_ key: String, for provider: CloudPolishProvider) async throws {
    forgetYes(for: provider)
    try await inLine { Result { try store.saveKey(key, for: provider) } }.get()
  }

  public func remove(for provider: CloudPolishProvider) async throws {
    forgetYes(for: provider)
    try await inLine { Result { try store.deleteKey(for: provider) } }.get()
  }

  private func forgetYes(for provider: CloudPolishProvider) {
    PolishSettings(appGroup: appGroup)?.allow(false, for: provider)
  }

  private func inLine<Answer: Sendable>(
    _ work: @escaping @Sendable () -> Answer
  ) async -> Answer {
    await withCheckedContinuation { answer in
      Self.line.async { answer.resume(returning: work()) }
    }
  }
}
