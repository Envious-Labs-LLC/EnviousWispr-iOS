import Foundation
import Security
import Testing

@testable import EnviousWisprCore

private final class MockKeychainBackend: KeychainItemBackend, @unchecked Sendable {
  private struct ItemKey: Hashable {
    let service: String
    let accessGroup: String
    let account: String
  }

  private let lock = NSLock()
  private var storage: [ItemKey: Data] = [:]
  private var _recordedQueries: [[String: Any]] = []
  private var updateResponses: [OSStatus] = []
  private var addResponses: [OSStatus] = []
  private var copyMatchingOverride: (status: OSStatus, result: AnyObject?)?
  private var deleteStatusOverride: OSStatus?

  var recordedQueries: [[String: Any]] {
    lock.withLock { _recordedQueries }
  }

  func enqueueUpdateStatuses(_ statuses: [OSStatus]) {
    lock.withLock { updateResponses.append(contentsOf: statuses) }
  }

  func enqueueAddStatuses(_ statuses: [OSStatus]) {
    lock.withLock { addResponses.append(contentsOf: statuses) }
  }

  func setCopyMatchingOverride(status: OSStatus, result: AnyObject? = nil) {
    lock.withLock { copyMatchingOverride = (status, result) }
  }

  func setDeleteStatusOverride(_ status: OSStatus?) {
    lock.withLock { deleteStatusOverride = status }
  }

  func copyMatching(_ query: [String: Any]) -> (status: OSStatus, result: AnyObject?) {
    lock.withLock {
      _recordedQueries.append(query)
      if let override = copyMatchingOverride {
        return override
      }
      guard let key = makeKey(from: query), let data = storage[key] else {
        return (errSecItemNotFound, nil)
      }
      return (errSecSuccess, data as NSData)
    }
  }

  func add(_ attributes: [String: Any]) -> OSStatus {
    lock.withLock {
      _recordedQueries.append(attributes)
      if !addResponses.isEmpty {
        let status = addResponses.removeFirst()
        if status == errSecSuccess,
          let key = makeKey(from: attributes),
          let data = attributes[kSecValueData as String] as? Data
        {
          storage[key] = data
        }
        return status
      }
      guard let key = makeKey(from: attributes),
        let data = attributes[kSecValueData as String] as? Data
      else {
        return errSecParam
      }
      if storage[key] != nil {
        return errSecDuplicateItem
      }
      storage[key] = data
      return errSecSuccess
    }
  }

  func update(_ query: [String: Any], attributesToUpdate: [String: Any]) -> OSStatus {
    lock.withLock {
      _recordedQueries.append(query)
      _recordedQueries.append(attributesToUpdate)
      if !updateResponses.isEmpty {
        let status = updateResponses.removeFirst()
        if status == errSecSuccess,
          let key = makeKey(from: query),
          let data = attributesToUpdate[kSecValueData as String] as? Data
        {
          storage[key] = data
        }
        return status
      }
      guard let key = makeKey(from: query), storage[key] != nil else {
        return errSecItemNotFound
      }
      guard let data = attributesToUpdate[kSecValueData as String] as? Data else {
        return errSecParam
      }
      storage[key] = data
      return errSecSuccess
    }
  }

  func delete(_ query: [String: Any]) -> OSStatus {
    lock.withLock {
      _recordedQueries.append(query)
      if let override = deleteStatusOverride {
        return override
      }
      guard let key = makeKey(from: query) else {
        return errSecParam
      }
      guard storage.removeValue(forKey: key) != nil else {
        return errSecItemNotFound
      }
      return errSecSuccess
    }
  }

  private func makeKey(from dict: [String: Any]) -> ItemKey? {
    guard let service = dict[kSecAttrService as String] as? String,
      let accessGroup = dict[kSecAttrAccessGroup as String] as? String,
      let account = dict[kSecAttrAccount as String] as? String
    else {
      return nil
    }
    return ItemKey(service: service, accessGroup: accessGroup, account: account)
  }
}

@Suite("KeychainAPIKeyStore")
struct KeychainAPIKeyStoreTests {
  private func makeStore(
    service: String = "com.enviouswispr.ios.api-keys.test",
    accessGroup: String = "TEAMID.com.enviouswispr.ios.shared",
    backend: MockKeychainBackend = MockKeychainBackend()
  ) -> (KeychainAPIKeyStore, MockKeychainBackend) {
    (
      KeychainAPIKeyStore(service: service, accessGroup: accessGroup, backend: backend),
      backend
    )
  }

  @Test(
    "Save, read, presence, update-in-place, and delete round-trip per provider",
    arguments: CloudPolishProvider.allCases
  )
  func roundTripPerProvider(provider: CloudPolishProvider) throws {
    let (store, backend) = makeStore()
    let selfHosted: SelfHostedConfig? =
      provider == .selfHosted
      ? SelfHostedConfig(endpointURL: URL(string: "http://localhost:11434")!, apiStyle: .ollama)
      : nil
    let expectedAccount =
      selfHosted.flatMap { SelfHostedEndpointValidator.keychainAccount(for: $0) }
      ?? provider.keychainAccount

    #expect(store.keyPresence(for: provider, selfHosted: selfHosted) == .absent)
    #expect(try store.readKey(for: provider, selfHosted: selfHosted) == nil)

    try store.saveKey("  sk-initial-123  \n", for: provider, selfHosted: selfHosted)
    #expect(try store.readKey(for: provider, selfHosted: selfHosted) == "sk-initial-123")
    #expect(store.keyPresence(for: provider, selfHosted: selfHosted) == .present)

    // Verify update-in-place succeeds without delete-then-add, and verify security attributes.
    try store.saveKey("sk-updated-456", for: provider, selfHosted: selfHosted)
    #expect(try store.readKey(for: provider, selfHosted: selfHosted) == "sk-updated-456")

    let queries = backend.recordedQueries
    let addQuery = try #require(
      queries.first {
        $0[kSecClass as String] != nil
          && $0[kSecValueData as String] as? Data == Data("sk-initial-123".utf8)
      }
    )
    #expect(addQuery[kSecAttrAccount as String] as? String == expectedAccount)
    #expect(
      addQuery[kSecAttrAccessGroup as String] as? String == "TEAMID.com.enviouswispr.ios.shared")
    #expect(
      addQuery[kSecAttrAccessible as String] as? String
        == (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    )
    #expect((addQuery[kSecAttrSynchronizable as String] as? Bool) == false)
    #if os(macOS)
      #expect((addQuery[kSecUseDataProtectionKeychain as String] as? Bool) == true)
    #endif

    try store.deleteKey(for: provider, selfHosted: selfHosted)
    #expect(try store.readKey(for: provider, selfHosted: selfHosted) == nil)
    #expect(store.keyPresence(for: provider, selfHosted: selfHosted) == .absent)

    // Deleting an already-absent item is idempotent.
    try store.deleteKey(for: provider, selfHosted: selfHosted)
  }

  @Test("Self-hosted keys are destination-bound and ignore legacy global items")
  func selfHostedDestinationBoundKeysAndLegacyIsolation() throws {
    let (store, backend) = makeStore()
    let serverA = SelfHostedConfig(
      endpointURL: URL(string: "https://proxy.example.com/team-a")!, apiStyle: .openAICompatible)
    let serverB = SelfHostedConfig(
      endpointURL: URL(string: "https://proxy.example.com/team-b")!, apiStyle: .openAICompatible)
    let serverAOllama = SelfHostedConfig(
      endpointURL: URL(string: "https://proxy.example.com/team-a")!, apiStyle: .ollama)

    // Unbound saves are rejected.
    #expect(throws: KeychainError.invalidConfiguration) {
      try store.saveKey("sk-global", for: .selfHosted, selfHosted: nil)
    }
    #expect(store.keyPresence(for: .selfHosted, selfHosted: nil) == .absent)
    #expect(try store.readKey(for: .selfHosted, selfHosted: nil) == nil)

    // Any legacy unbound item stored under "self-hosted-api-key" is treated as absent.
    _ = backend.add([
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "com.enviouswispr.ios.api-keys.test",
      kSecAttrAccessGroup as String: "TEAMID.com.enviouswispr.ios.shared",
      kSecAttrAccount as String: CloudPolishProvider.selfHosted.keychainAccount,
      kSecValueData as String: Data("legacy-global-secret".utf8),
    ])
    #expect(store.keyPresence(for: .selfHosted, selfHosted: nil) == .absent)
    #expect(store.keyPresence(for: .selfHosted, selfHosted: serverA) == .absent)
    #expect(try store.readKey(for: .selfHosted, selfHosted: serverA) == nil)

    // Keys stay isolated across base paths and API styles on the same host.
    try store.saveKey("sk-team-a", for: .selfHosted, selfHosted: serverA)
    #expect(try store.readKey(for: .selfHosted, selfHosted: serverA) == "sk-team-a")
    #expect(store.keyPresence(for: .selfHosted, selfHosted: serverB) == .absent)
    #expect(try store.readKey(for: .selfHosted, selfHosted: serverB) == nil)
    #expect(store.keyPresence(for: .selfHosted, selfHosted: serverAOllama) == .absent)

    try store.deleteKey(for: .selfHosted, selfHosted: serverB)
    #expect(try store.readKey(for: .selfHosted, selfHosted: serverA) == "sk-team-a")
  }

  @Test("saveKey retries update when SecItemAdd races with errSecDuplicateItem")
  func saveKeyRetriesUpdateOnDuplicateRace() throws {
    let backend = MockKeychainBackend()
    let (store, _) = makeStore(backend: backend)
    backend.enqueueUpdateStatuses([errSecItemNotFound, errSecSuccess])
    backend.enqueueAddStatuses([errSecDuplicateItem])

    try store.saveKey("sk-raced-key", for: .openAI)
    #expect(try store.readKey(for: .openAI) == "sk-raced-key")
  }

  @Test("Rejects empty/invalid configuration and empty keys")
  func rejectsInvalidConfigurationAndEmptyKey() {
    let (badServiceStore, _) = makeStore(service: "   ")
    #expect(throws: KeychainError.invalidConfiguration) {
      try badServiceStore.saveKey("sk-123", for: .openAI)
    }
    #expect(badServiceStore.keyPresence(for: .openAI) == .unreadable(.invalidConfiguration))

    let (badGroupStore, _) = makeStore(accessGroup: "")
    #expect(throws: KeychainError.invalidConfiguration) {
      _ = try badGroupStore.readKey(for: .gemini)
    }
    #expect(throws: KeychainError.invalidConfiguration) {
      try badGroupStore.deleteKey(for: .claude)
    }

    let (validStore, _) = makeStore()
    #expect(throws: KeychainError.emptyKey) {
      try validStore.saveKey("  \n\t ", for: .claude)
    }
  }

  @Test("Three-valued KeyPresence preserves unreadable errors instead of mapping to absent")
  func keyPresenceMapsFailuresToUnreadable() throws {
    let (store, backend) = makeStore()

    backend.setCopyMatchingOverride(status: errSecInteractionNotAllowed)
    #expect(store.keyPresence(for: .openAI) == .unreadable(.interactionNotAllowed))
    #expect(throws: KeychainError.interactionNotAllowed) {
      _ = try store.readKey(for: .openAI)
    }

    backend.setCopyMatchingOverride(status: errSecMissingEntitlement)
    #expect(store.keyPresence(for: .gemini) == .unreadable(.missingEntitlement))

    backend.setCopyMatchingOverride(status: errSecAuthFailed)
    #expect(store.keyPresence(for: .claude) == .unreadable(.operationFailed(errSecAuthFailed)))

    // Non-UTF8 bytes or non-Data object surface corruptData.
    backend.setCopyMatchingOverride(status: errSecSuccess, result: Data([0xFF, 0xFE]) as NSData)
    #expect(store.keyPresence(for: .openAI) == .unreadable(.corruptData))

    // Empty trimmed payload maps to absent.
    backend.setCopyMatchingOverride(status: errSecSuccess, result: Data("   ".utf8) as NSData)
    #expect(store.keyPresence(for: .openAI) == .absent)
    #expect(try store.readKey(for: .openAI) == nil)
  }

  @Test("saveKey and deleteKey surface OSStatus failures cleanly")
  func saveAndDeleteSurfaceOSStatusFailures() {
    let (store, backend) = makeStore()

    backend.enqueueUpdateStatuses([errSecInteractionNotAllowed])
    #expect(throws: KeychainError.interactionNotAllowed) {
      try store.saveKey("sk-123", for: .openAI)
    }

    backend.enqueueUpdateStatuses([errSecItemNotFound])
    backend.enqueueAddStatuses([errSecMissingEntitlement])
    #expect(throws: KeychainError.missingEntitlement) {
      try store.saveKey("sk-123", for: .openAI)
    }

    backend.setDeleteStatusOverride(errSecInteractionNotAllowed)
    #expect(throws: KeychainError.interactionNotAllowed) {
      try store.deleteKey(for: .openAI)
    }

    backend.setDeleteStatusOverride(errSecAuthFailed)
    #expect(throws: KeychainError.operationFailed(errSecAuthFailed)) {
      try store.deleteKey(for: .openAI)
    }
  }
}
