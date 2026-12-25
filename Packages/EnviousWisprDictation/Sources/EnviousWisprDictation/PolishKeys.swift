import Dispatch
import EnviousWisprCore

/// The person's own keys, in the Keychain that the app and the keyboard share. iOS can take long
/// to answer, so the work waits in a line of its own and never holds up the screen.
public struct PolishKeys: Sendable {
  private static let line = DispatchQueue(
    label: "com.enviouswispr.ios.polish-keys", qos: .userInitiated)

  private let store: KeychainAPIKeyStore

  public init(appGroup: String) { store = KeychainAPIKeyStore(accessGroup: appGroup) }

  public func isSaved(for provider: CloudPolishProvider) async -> Bool {
    await inLine { store.keyPresence(for: provider) == .present }
  }

  public func save(_ key: String, for provider: CloudPolishProvider) async throws {
    try await inLine { Result { try store.saveKey(key, for: provider) } }.get()
  }

  public func remove(for provider: CloudPolishProvider) async throws {
    try await inLine { Result { try store.deleteKey(for: provider) } }.get()
  }

  private func inLine<Answer: Sendable>(
    _ work: @escaping @Sendable () -> Answer
  ) async -> Answer {
    await withCheckedContinuation { answer in
      Self.line.async { answer.resume(returning: work()) }
    }
  }
}
