import Foundation

/// Broad transport category for an audio input route.
public enum AudioInputPortKind: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
  case builtIn
  case bluetooth
  case wired
  case usb
  case other
}

/// User preference for which microphone app, Action button, Control Center, and widget
/// recordings should use.
public enum AudioInputPreference: Codable, Equatable, Hashable, Sendable {
  case automatic
  case pinned(uid: String, displayName: String, portKind: AudioInputPortKind)

  public var isAutomatic: Bool {
    if case .automatic = self { return true }
    return false
  }

  public var pinnedUID: String? {
    if case .pinned(let uid, _, _) = self { return uid }
    return nil
  }

  public var displayName: String {
    switch self {
    case .automatic: "Automatic"
    case .pinned(_, let displayName, _): displayName
    }
  }

  public var portKind: AudioInputPortKind? {
    switch self {
    case .automatic: nil
    case .pinned(_, _, let portKind): portKind
    }
  }

  private enum CodingKeys: String, CodingKey {
    case mode
    case uid
    case displayName
    case portKind
  }

  private enum Mode: String, Codable {
    case automatic
    case pinned
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let mode = try container.decode(Mode.self, forKey: .mode)
    switch mode {
    case .automatic:
      self = .automatic
    case .pinned:
      let uid = try container.decode(String.self, forKey: .uid)
      let displayName = try container.decode(String.self, forKey: .displayName)
      let portKind = try container.decode(AudioInputPortKind.self, forKey: .portKind)
      guard !uid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw DecodingError.dataCorruptedError(
          forKey: .uid, in: container, debugDescription: "Pinned UID must not be empty")
      }
      self = .pinned(uid: uid, displayName: displayName, portKind: portKind)
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .automatic:
      try container.encode(Mode.automatic, forKey: .mode)
    case .pinned(let uid, let displayName, let portKind):
      try container.encode(Mode.pinned, forKey: .mode)
      try container.encode(uid, forKey: .uid)
      try container.encode(displayName, forKey: .displayName)
      try container.encode(portKind, forKey: .portKind)
    }
  }
}

/// One currently available audio input route.
public struct AudioInputDescriptor: Identifiable, Equatable, Hashable, Sendable {
  public let uid: String
  public let displayName: String
  public let portKind: AudioInputPortKind
  public let isActiveRoute: Bool

  public var id: String { uid }

  public init(
    uid: String,
    displayName: String,
    portKind: AudioInputPortKind,
    isActiveRoute: Bool = false
  ) {
    self.uid = uid
    self.displayName = displayName
    self.portKind = portKind
    self.isActiveRoute = isActiveRoute
  }
}

/// Errors thrown by `MicrophonePreferenceStore` when reading or writing the preference.
public enum MicrophonePreferenceError: Error, Equatable, Sendable {
  case appGroupUnavailable(String)
  case invalidStoredData
  case invalidPinnedInput
}

/// Persists `AudioInputPreference` in App Group `UserDefaults`.
public struct MicrophonePreferenceStore: Sendable {
  public static let defaultAppGroup = "group.com.enviouswispr.ios"
  public static let defaultKey = "audio.input.preference"

  // `UserDefaults` is documented thread-safe by Apple across threads and queues.
  nonisolated(unsafe) private let defaults: UserDefaults?
  private let appGroupName: String
  private let key: String

  public init(defaults: UserDefaults, key: String = defaultKey) {
    self.defaults = defaults
    self.appGroupName = ""
    self.key = key
  }

  public init(appGroup: String, key: String = defaultKey) {
    let trimmed = appGroup.trimmingCharacters(in: .whitespacesAndNewlines)
    self.appGroupName = trimmed
    self.defaults = trimmed.isEmpty ? nil : UserDefaults(suiteName: trimmed)
    self.key = key
  }

  /// Reads the saved preference, returning `.automatic` when nothing has been stored yet.
  /// Throws when the App Group suite is unavailable or stored bytes cannot be decoded.
  public func read() throws -> AudioInputPreference {
    guard let defaults else {
      throw MicrophonePreferenceError.appGroupUnavailable(appGroupName)
    }
    guard let raw = defaults.object(forKey: key) else {
      return .automatic
    }
    guard let data = raw as? Data else {
      throw MicrophonePreferenceError.invalidStoredData
    }
    do {
      return try JSONDecoder().decode(AudioInputPreference.self, from: data)
    } catch {
      throw MicrophonePreferenceError.invalidStoredData
    }
  }

  /// Saves `preference` into the App Group `UserDefaults` store.
  /// Throws when the App Group suite is unavailable or a pinned UID is empty.
  public func write(_ preference: AudioInputPreference) throws {
    guard let defaults else {
      throw MicrophonePreferenceError.appGroupUnavailable(appGroupName)
    }
    if case .pinned(let uid, _, _) = preference,
      uid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      throw MicrophonePreferenceError.invalidPinnedInput
    }
    let data = try JSONEncoder().encode(preference)
    defaults.set(data, forKey: key)
  }

  /// Convenience helper for audio routing fallback when reading fails or no suite is available.
  public func readOrAutomatic() -> AudioInputPreference {
    (try? read()) ?? .automatic
  }
}
