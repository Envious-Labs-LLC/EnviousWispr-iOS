import CryptoKit
import Darwin
import Foundation

public enum SelfHostedEndpointValidationError: Error, Equatable, Sendable {
  case empty
  case invalidURL
  case unsupportedScheme
  case missingHost
  case userinfoNotAllowed
  case queryOrFragmentNotAllowed
  case unspecifiedAddressNotAllowed
  case httpNotAllowedForRemoteHost
}

public enum SelfHostedEndpointValidator {
  public static func validate(_ rawString: String) -> Result<
    URL, SelfHostedEndpointValidationError
  > {
    let trimmed = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      return .failure(.empty)
    }

    guard var components = URLComponents(string: trimmed) else {
      return .failure(.invalidURL)
    }

    guard let rawScheme = components.scheme?.lowercased(),
      rawScheme == "http" || rawScheme == "https"
    else {
      return .failure(.unsupportedScheme)
    }

    if components.user != nil || components.password != nil
      || components.percentEncodedUser != nil || components.percentEncodedPassword != nil
    {
      return .failure(.userinfoNotAllowed)
    }

    if components.query != nil || components.percentEncodedQuery != nil
      || components.fragment != nil || components.percentEncodedFragment != nil
    {
      return .failure(.queryOrFragmentNotAllowed)
    }

    if let port = components.port {
      guard (1...65535).contains(port) else {
        return .failure(.invalidURL)
      }
    }

    guard let rawHost = components.host, !rawHost.isEmpty else {
      return .failure(.missingHost)
    }

    var normalizedHost = rawHost.lowercased()
    if normalizedHost.hasSuffix(".") {
      normalizedHost.removeLast()
    }

    guard !normalizedHost.isEmpty, !normalizedHost.hasSuffix(".") else {
      return .failure(.missingHost)
    }

    if isUnspecifiedHost(normalizedHost) {
      return .failure(.unspecifiedAddressNotAllowed)
    }

    if rawScheme == "http" && !isATSLocalHost(normalizedHost) {
      return .failure(.httpNotAllowedForRemoteHost)
    }

    components.scheme = rawScheme
    components.host = normalizedHost
    components.path = normalizePath(components.path)

    guard let url = components.url else {
      return .failure(.invalidURL)
    }
    return .success(url)
  }

  public static func validate(_ url: URL) -> Result<URL, SelfHostedEndpointValidationError> {
    validate(url.absoluteString)
  }

  public static func endpointURL(base: URL, appendingPath suffix: String) -> URL? {
    guard case .success(let normalizedBase) = validate(base),
      var components = URLComponents(url: normalizedBase, resolvingAgainstBaseURL: false)
    else {
      return nil
    }
    let cleanSuffix = suffix.hasPrefix("/") ? suffix : "/\(suffix)"
    let basePath = normalizePath(components.path)
    if basePath.hasSuffix(cleanSuffix) {
      components.path = basePath
    } else if basePath.hasSuffix("/v1"), cleanSuffix.hasPrefix("/v1/") {
      components.path = basePath + String(cleanSuffix.dropFirst(3))
    } else if basePath.hasSuffix("/v1/chat/completions"), cleanSuffix == "/v1/models" {
      components.path = String(basePath.dropLast("/chat/completions".count)) + "/models"
    } else if basePath.hasSuffix("/api/chat"),
      cleanSuffix == "/api/tags" || cleanSuffix == "/api/show"
    {
      components.path = String(basePath.dropLast("/api/chat".count)) + cleanSuffix
    } else {
      components.path = basePath + cleanSuffix
    }
    return components.url
  }

  public static func destinationKey(for config: SelfHostedConfig) -> String? {
    guard case .success(let normalized) = validate(config.endpointURL),
      let key = originKey(for: normalized)
    else {
      return nil
    }
    let path = normalizePath(normalized.path)
    return "\(config.apiStyle.rawValue)|\(key.scheme)://\(key.host):\(key.port)\(path)"
  }

  public static func keychainAccount(for config: SelfHostedConfig) -> String? {
    guard let key = destinationKey(for: config) else { return nil }
    let digest = SHA256.hash(data: Data(key.utf8))
    let hex = digest.map { String(format: "%02x", $0) }.joined()
    return "self-hosted-api-key-\(hex)"
  }

  public static func hasSameDestination(_ lhs: SelfHostedConfig?, _ rhs: SelfHostedConfig?) -> Bool
  {
    switch (lhs, rhs) {
    case (nil, nil):
      return true
    case (let left?, let right?):
      guard let leftKey = destinationKey(for: left),
        let rightKey = destinationKey(for: right)
      else {
        return left == right
      }
      return leftKey == rightKey
    default:
      return false
    }
  }

  public static func hasSameOrigin(_ lhs: URL?, _ rhs: URL?) -> Bool {
    switch (lhs, rhs) {
    case (nil, nil):
      return true
    case (let left?, let right?):
      guard let leftKey = originKey(for: left),
        let rightKey = originKey(for: right)
      else {
        return left == right
      }
      return leftKey == rightKey
    default:
      return false
    }
  }

  public static func isLocalNetworkURL(_ url: URL) -> Bool {
    guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
    let trimmed = host.hasSuffix(".") ? String(host.dropLast()) : host
    return isATSLocalHost(trimmed)
  }

  public static func displayHost(for url: URL) -> String {
    guard let rawHost = url.host, !rawHost.isEmpty else {
      return url.absoluteString
    }
    let host = rawHost.hasSuffix(".") ? String(rawHost.dropLast()) : rawHost
    let formattedHost =
      (host.contains(":") && !host.hasPrefix("[")) ? "[\(host)]" : host
    if let port = url.port {
      return "\(formattedHost):\(port)"
    }
    return formattedHost
  }

  public static func displayDestination(for url: URL) -> String {
    let host = displayHost(for: url)
    let path = normalizePath(url.path)
    return path.isEmpty ? host : "\(host)\(path)"
  }

  // MARK: - Helpers

  private struct OriginKey: Equatable {
    let scheme: String
    let host: String
    let port: Int
  }

  private static func originKey(for url: URL) -> OriginKey? {
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      let scheme = components.scheme?.lowercased(),
      let rawHost = components.host?.lowercased(),
      !rawHost.isEmpty
    else {
      return nil
    }
    var host = rawHost
    if host.hasSuffix(".") {
      host.removeLast()
    }
    guard !host.isEmpty else { return nil }
    let defaultPort = scheme == "https" ? 443 : 80
    return OriginKey(scheme: scheme, host: host, port: components.port ?? defaultPort)
  }

  private static func normalizePath(_ path: String) -> String {
    var result = path
    while result.hasSuffix("/") {
      result.removeLast()
    }
    return result
  }

  private static func isUnspecifiedHost(_ host: String) -> Bool {
    if let ipv4 = parseIPv4(host) {
      return (ipv4 & 0xFF00_0000) == 0
    }
    if let bytes = parseIPv6Bytes(host) {
      if bytes.allSatisfy({ $0 == 0 }) {
        return true
      }
      if let mapped = ipv4FromMappedIPv6(bytes) {
        return (mapped & 0xFF00_0000) == 0
      }
    }
    return false
  }

  private static func isATSLocalHost(_ host: String) -> Bool {
    if host == "ts.net" || host.hasSuffix(".ts.net") {
      return false
    }
    if host == "localhost" || host.hasSuffix(".localhost") {
      return true
    }
    if host.hasSuffix(".local"), host.count > ".local".count {
      return true
    }
    if let ipv4 = parseIPv4(host) {
      return isLocalIPv4(ipv4)
    }
    if let bytes = parseIPv6Bytes(host) {
      // ::1 loopback
      if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 {
        return true
      }
      // fe80::/10 link-local
      if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 {
        return true
      }
      // fc00::/7 ULA
      if (bytes[0] & 0xFE) == 0xFC {
        return true
      }
      // ::ffff:<ipv4> IPv4-mapped IPv6
      if let mapped = ipv4FromMappedIPv6(bytes) {
        return isLocalIPv4(mapped)
      }
      return false
    }
    return false
  }

  private static func isLocalIPv4(_ address: UInt32) -> Bool {
    // 127.0.0.0/8 loopback
    if (address & 0xFF00_0000) == 0x7F00_0000 { return true }
    // 10.0.0.0/8 RFC1918
    if (address & 0xFF00_0000) == 0x0A00_0000 { return true }
    // 172.16.0.0/12 RFC1918
    if (address & 0xFFF0_0000) == 0xAC10_0000 { return true }
    // 192.168.0.0/16 RFC1918
    if (address & 0xFFFF_0000) == 0xC0A8_0000 { return true }
    // 169.254.0.0/16 link-local
    if (address & 0xFFFF_0000) == 0xA9FE_0000 { return true }
    return false
  }

  private static func parseIPv4(_ host: String) -> UInt32? {
    var addr = in_addr()
    guard inet_pton(AF_INET, host, &addr) == 1 else { return nil }
    return UInt32(bigEndian: addr.s_addr)
  }

  private static func parseIPv6Bytes(_ host: String) -> [UInt8]? {
    var bare = host
    if bare.hasPrefix("["), bare.hasSuffix("]"), bare.count >= 2 {
      bare = String(bare.dropFirst().dropLast())
    }
    let strippedZone = bare.split(separator: "%", maxSplits: 1).first.map(String.init) ?? bare
    var addr = in6_addr()
    guard inet_pton(AF_INET6, strippedZone, &addr) == 1 else { return nil }
    return withUnsafeBytes(of: addr) { Array($0) }
  }

  private static func ipv4FromMappedIPv6(_ bytes: [UInt8]) -> UInt32? {
    guard bytes.count == 16,
      bytes[0..<10].allSatisfy({ $0 == 0 }),
      bytes[10] == 0xFF,
      bytes[11] == 0xFF
    else {
      return nil
    }
    return (UInt32(bytes[12]) << 24)
      | (UInt32(bytes[13]) << 16)
      | (UInt32(bytes[14]) << 8)
      | UInt32(bytes[15])
  }
}
