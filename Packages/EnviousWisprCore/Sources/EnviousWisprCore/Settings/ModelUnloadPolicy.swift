import Foundation

/// How long the app keeps EG-1 loaded in memory after polishing a dictation.
public enum ModelUnloadPolicy: String, Codable, CaseIterable, Sendable {
  case immediate
  case oneMinute
  case fiveMinutes
  case alwaysKeep

  /// How long the engine waits after polishing before unloading, or nil to stay loaded in the app.
  public var idleDuration: Duration? {
    switch self {
    case .immediate: .zero
    case .oneMinute: .seconds(60)
    case .fiveMinutes: .seconds(300)
    case .alwaysKeep: nil
    }
  }
}

/// The EG-1 memory policy saved on the AI polish page. Defaults to one minute.
public struct ModelUnloadPolicySettings: Codable, Equatable, Sendable {
  public var policy: ModelUnloadPolicy = .oneMinute

  public init(policy: ModelUnloadPolicy = .oneMinute) {
    self.policy = policy
  }

  private enum CodingKeys: String, CodingKey {
    case policy
  }

  /// An unknown or missing choice reads as one minute.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    if let raw = try? values.decodeIfPresent(String.self, forKey: .policy),
      let decoded = ModelUnloadPolicy(rawValue: raw)
    {
      policy = decoded
    } else {
      policy = .oneMinute
    }
  }
}

/// Stores the EG-1 unload policy in the shared App Group container.
public struct ModelUnloadPolicyStore: Sendable {
  private let fileURL: URL

  public init(rootURL: URL) {
    fileURL = rootURL.appendingPathComponent("model-unload-policy.json")
  }

  public init?(appGroup: String) {
    guard
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup)
    else { return nil }
    self.init(rootURL: container)
  }

  /// Defaults to one minute when nothing was chosen yet or the file cannot be read.
  public func read() -> ModelUnloadPolicySettings {
    guard let data = try? Data(contentsOf: fileURL),
      let settings = try? JSONDecoder().decode(ModelUnloadPolicySettings.self, from: data)
    else { return ModelUnloadPolicySettings() }
    return settings
  }

  public func write(_ settings: ModelUnloadPolicySettings) throws {
    try DurableFileIO.writeJSONAtomically(
      settings, to: fileURL, tempPrefix: "model-unload-policy")
  }

  /// Resolves the saved idle duration for the engine, keeping `.alwaysKeep` as nil while
  /// defaulting nil or unreadable stores to one minute.
  public static func idleDuration(from store: ModelUnloadPolicyStore?) -> Duration? {
    let policy = store?.read().policy ?? .oneMinute
    return policy.idleDuration
  }
}
