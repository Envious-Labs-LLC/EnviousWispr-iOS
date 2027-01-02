import Foundation
import Security

package protocol KeychainItemBackend: Sendable {
  func copyMatching(_ query: [String: Any]) -> (status: OSStatus, result: AnyObject?)
  func add(_ attributes: [String: Any]) -> OSStatus
  func update(_ query: [String: Any], attributesToUpdate: [String: Any]) -> OSStatus
  func delete(_ query: [String: Any]) -> OSStatus
}

package struct SecurityKeychainBackend: KeychainItemBackend {
  package init() {}

  package func copyMatching(_ query: [String: Any]) -> (status: OSStatus, result: AnyObject?) {
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    return (status, result)
  }

  package func add(_ attributes: [String: Any]) -> OSStatus {
    SecItemAdd(attributes as CFDictionary, nil)
  }

  package func update(_ query: [String: Any], attributesToUpdate: [String: Any]) -> OSStatus {
    SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
  }

  package func delete(_ query: [String: Any]) -> OSStatus {
    SecItemDelete(query as CFDictionary)
  }
}

public struct KeychainAPIKeyStore: Sendable {
  private let service: String
  private let accessGroup: String
  private let backend: any KeychainItemBackend

  public init(
    service: String = "com.enviouswispr.ios.api-keys",
    accessGroup: String
  ) {
    self.init(
      service: service,
      accessGroup: accessGroup,
      backend: SecurityKeychainBackend()
    )
  }

  package init(
    service: String = "com.enviouswispr.ios.api-keys",
    accessGroup: String,
    backend: any KeychainItemBackend
  ) {
    self.service = service
    self.accessGroup = accessGroup
    self.backend = backend
  }

  public func saveKey(
    _ key: String,
    for provider: CloudPolishProvider,
    selfHosted: SelfHostedConfig? = nil
  ) throws {
    let config = try validatedConfiguration()
    guard let account = Self.keychainAccount(for: provider, selfHosted: selfHosted) else {
      throw KeychainError.invalidConfiguration
    }
    let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedKey.isEmpty else {
      throw KeychainError.emptyKey
    }
    guard let data = trimmedKey.data(using: .utf8) else {
      throw KeychainError.corruptData
    }

    let query = baseQuery(
      service: config.service,
      accessGroup: config.accessGroup,
      account: account
    )
    let updateAttributes: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]

    let updateStatus = backend.update(query, attributesToUpdate: updateAttributes)
    switch updateStatus {
    case errSecSuccess:
      return
    case errSecItemNotFound:
      var addAttributes = query
      addAttributes[kSecValueData as String] = data
      addAttributes[kSecAttrAccessible as String] =
        kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      let addStatus = backend.add(addAttributes)
      switch addStatus {
      case errSecSuccess:
        return
      case errSecDuplicateItem:
        let retryStatus = backend.update(query, attributesToUpdate: updateAttributes)
        if retryStatus != errSecSuccess {
          throw Self.mapUnexpectedStatus(retryStatus)
        }
      default:
        throw Self.mapUnexpectedStatus(addStatus)
      }
    default:
      throw Self.mapUnexpectedStatus(updateStatus)
    }
  }

  public func readKey(
    for provider: CloudPolishProvider,
    selfHosted: SelfHostedConfig? = nil
  ) throws -> String? {
    let config = try validatedConfiguration()
    guard let account = Self.keychainAccount(for: provider, selfHosted: selfHosted) else {
      return nil
    }
    var query = baseQuery(
      service: config.service,
      accessGroup: config.accessGroup,
      account: account
    )
    query[kSecReturnData as String] = kCFBooleanTrue as Any
    query[kSecMatchLimit as String] = kSecMatchLimitOne

    let response = backend.copyMatching(query)
    switch response.status {
    case errSecSuccess:
      guard let data = response.result as? Data,
        let rawValue = String(data: data, encoding: .utf8)
      else {
        throw KeychainError.corruptData
      }
      let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    case errSecItemNotFound:
      return nil
    default:
      throw Self.mapUnexpectedStatus(response.status)
    }
  }

  public func keyPresence(
    for provider: CloudPolishProvider,
    selfHosted: SelfHostedConfig? = nil
  ) -> KeyPresence {
    do {
      return try readKey(for: provider, selfHosted: selfHosted) != nil ? .present : .absent
    } catch let error as KeychainError {
      return .unreadable(error)
    } catch {
      return .unreadable(.operationFailed(errSecParam))
    }
  }

  public func deleteKey(
    for provider: CloudPolishProvider,
    selfHosted: SelfHostedConfig? = nil
  ) throws {
    let config = try validatedConfiguration()
    guard let account = Self.keychainAccount(for: provider, selfHosted: selfHosted) else {
      return
    }
    let query = baseQuery(
      service: config.service,
      accessGroup: config.accessGroup,
      account: account
    )
    let status = backend.delete(query)
    switch status {
    case errSecSuccess, errSecItemNotFound:
      return
    default:
      throw Self.mapUnexpectedStatus(status)
    }
  }

  private static func mapUnexpectedStatus(_ status: OSStatus) -> KeychainError {
    switch status {
    case errSecInteractionNotAllowed:
      return .interactionNotAllowed
    case errSecMissingEntitlement:
      return .missingEntitlement
    case errSecSuccess, errSecItemNotFound, errSecDuplicateItem:
      return .operationFailed(status)
    default:
      return .operationFailed(status)
    }
  }

  private func validatedConfiguration() throws -> (service: String, accessGroup: String) {
    let trimmedService = service.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedAccessGroup = accessGroup.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedService.isEmpty, !trimmedAccessGroup.isEmpty else {
      throw KeychainError.invalidConfiguration
    }
    return (trimmedService, trimmedAccessGroup)
  }

  private static func keychainAccount(
    for provider: CloudPolishProvider,
    selfHosted: SelfHostedConfig?
  ) -> String? {
    switch provider {
    case .openAI, .gemini, .claude:
      return provider.keychainAccount
    case .selfHosted:
      guard let selfHosted else { return nil }
      return SelfHostedEndpointValidator.keychainAccount(for: selfHosted)
    }
  }

  private func baseQuery(
    service: String,
    accessGroup: String,
    account: String
  ) -> [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecAttrAccessGroup as String: accessGroup,
      kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
    ]
    #if os(macOS)
      query[kSecUseDataProtectionKeychain as String] = kCFBooleanTrue as Any
    #endif
    return query
  }
}
