import EnviousWisprCore
import Foundation

/// EG-1, the model on this iPhone, as the person's choice. Only the app writes it.
public enum OnDeviceChoice: String, Sendable {
  /// Chosen, but not ready yet. A company chosen before goes on polishing until EG-1 takes over.
  case waiting
  /// EG-1 polishes, and no company gets the words. It never goes back by itself.
  case on
}

/// What the person chose for AI polish. The app writes it and the keyboard reads it for each
/// dictation. Keys are in the Keychain, never here.
public struct PolishSettings {
  private static let providerKey = "polish.provider"
  private static let onDeviceKey = "polish.eg1"
  private static let selfHostedEndpointKey = "polish.selfHosted.endpoint"
  private static let selfHostedAPIStyleKey = "polish.selfHosted.apiStyle"
  private static let selfHostedConsentedDestinationKey = "polish.selfHosted.consentedDestination"

  private let defaults: UserDefaults

  public init(defaults: UserDefaults) { self.defaults = defaults }

  /// Nil when this process may not use what the app and the keyboard share.
  public init?(appGroup: String) {
    guard let defaults = UserDefaults(suiteName: appGroup) else { return nil }
    self.init(defaults: defaults)
  }

  /// The company whose key the person chose, or nil. While `onDevice` is on it polishes nothing,
  /// and is only remembered. Choosing another company, or Off, also leaves EG-1. Writing back the
  /// saved one changes nothing, as a page does while it loads: that must never end EG-1.
  public var provider: CloudPolishProvider? {
    get { defaults.string(forKey: Self.providerKey).flatMap(CloudPolishProvider.init) }
    nonmutating set {
      guard newValue != provider else { return }
      save(provider: newValue, onDevice: nil)
    }
  }

  public var onDevice: OnDeviceChoice? {
    defaults.string(forKey: Self.onDeviceKey).flatMap(OnDeviceChoice.init)
  }

  /// The company is written first and EG-1 last, and `chosenModel` reads them the other way round,
  /// so that the keyboard, which reads in another process, never finds a company that was only
  /// being remembered.
  public func save(provider: CloudPolishProvider?, onDevice: OnDeviceChoice?) {
    defaults.set(provider?.rawValue, forKey: Self.providerKey)
    defaults.set(onDevice?.rawValue, forKey: Self.onDeviceKey)
  }

  /// Nobody's model is swapped. One still on the list is sent with the list's settings of today,
  /// which may have changed since it was chosen. One that left the list is as it was saved.
  public func model(for provider: CloudPolishProvider) -> CloudPolishModel? {
    let saved = defaults.data(forKey: Self.modelKey(provider))
      .flatMap { try? JSONDecoder().decode(CloudPolishModel.self, from: $0) }
    return CloudPolishModel.choices(for: provider).first { $0.id == saved?.id } ?? saved
  }

  public func choose(_ model: CloudPolishModel?, for provider: CloudPolishProvider) {
    defaults.set(model.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.modelKey(provider))
  }

  public func discoveredModels(for provider: CloudPolishProvider) -> [CloudPolishModel] {
    defaults.data(forKey: Self.discoveredModelsKey(provider))
      .flatMap { try? JSONDecoder().decode([CloudPolishModel].self, from: $0) } ?? []
  }

  public func saveDiscoveredModels(
    _ models: [CloudPolishModel], for provider: CloudPolishProvider
  ) {
    let key = Self.discoveredModelsKey(provider)
    if models.isEmpty {
      defaults.removeObject(forKey: key)
    } else {
      defaults.set(try? JSONEncoder().encode(models), forKey: key)
    }
  }

  /// Whether the person said yes to their words going to this company. It is asked once for each,
  /// and for self-hosted servers it is bound to the exact normalized destination.
  public func isAllowed(
    _ provider: CloudPolishProvider, selfHosted: SelfHostedConfig? = nil
  ) -> Bool {
    guard provider == .selfHosted else {
      return defaults.bool(forKey: Self.allowedKey(provider))
    }
    guard let target = selfHosted ?? selfHostedConfig,
      let destinationKey = SelfHostedEndpointValidator.destinationKey(for: target)
    else {
      return false
    }
    return defaults.string(forKey: Self.selfHostedConsentedDestinationKey) == destinationKey
  }

  public func allow(
    _ allowed: Bool, for provider: CloudPolishProvider, selfHosted: SelfHostedConfig? = nil
  ) {
    guard provider == .selfHosted else {
      defaults.set(allowed, forKey: Self.allowedKey(provider))
      return
    }
    guard allowed,
      let target = selfHosted ?? selfHostedConfig,
      let destinationKey = SelfHostedEndpointValidator.destinationKey(for: target)
    else {
      defaults.removeObject(forKey: Self.selfHostedConsentedDestinationKey)
      return
    }
    defaults.set(destinationKey, forKey: Self.selfHostedConsentedDestinationKey)
  }

  public var selfHostedEndpoint: URL? {
    get {
      guard let raw = defaults.string(forKey: Self.selfHostedEndpointKey),
        case .success(let normalized) = SelfHostedEndpointValidator.validate(raw)
      else {
        return nil
      }
      return normalized
    }
    nonmutating set {
      let previousConfig = selfHostedConfig
      let next: URL?
      if let newValue,
        case .success(let normalized) = SelfHostedEndpointValidator.validate(newValue)
      {
        next = normalized
      } else {
        next = nil
      }
      if let next {
        defaults.set(next.absoluteString, forKey: Self.selfHostedEndpointKey)
      } else {
        defaults.removeObject(forKey: Self.selfHostedEndpointKey)
      }
      if !SelfHostedEndpointValidator.hasSameDestination(previousConfig, selfHostedConfig) {
        allow(false, for: .selfHosted)
      }
    }
  }

  public var selfHostedAPIStyle: SelfHostedAPIStyle {
    get {
      defaults.string(forKey: Self.selfHostedAPIStyleKey).flatMap(SelfHostedAPIStyle.init)
        ?? .openAICompatible
    }
    nonmutating set {
      guard newValue != selfHostedAPIStyle else { return }
      defaults.set(newValue.rawValue, forKey: Self.selfHostedAPIStyleKey)
      allow(false, for: .selfHosted)
    }
  }

  public var selfHostedConfig: SelfHostedConfig? {
    guard let endpoint = selfHostedEndpoint else { return nil }
    return SelfHostedConfig(endpointURL: endpoint, apiStyle: selfHostedAPIStyle)
  }

  /// The company model that polishes, or nil. There is no default model, and nothing goes to a
  /// company without a yes: until both are there, words are typed without AI polish.
  public var chosenModel: CloudPolishModel? {
    // Read in this order: see `save`.
    guard onDevice != .on else { return nil }
    return provider.flatMap { provider in
      let activeSelfHosted = provider == .selfHosted ? selfHostedConfig : nil
      if provider == .selfHosted, activeSelfHosted == nil { return nil }
      guard isAllowed(provider, selfHosted: activeSelfHosted) else { return nil }
      return model(for: provider)
    }
  }

  private static func allowedKey(_ provider: CloudPolishProvider) -> String {
    "polish.allowed.\(provider.rawValue)"
  }

  private static func modelKey(_ provider: CloudPolishProvider) -> String {
    "polish.model.\(provider.rawValue)"
  }

  private static func discoveredModelsKey(_ provider: CloudPolishProvider) -> String {
    "polish.discoveredModels.\(provider.rawValue)"
  }
}

extension CloudPolishModel {
  /// "claude-haiku-5-5" reads "Claude Haiku 5.5", and "gpt-5.6-luna" reads "GPT-5.6 Luna".
  /// Self-hosted servers use exact model IDs and tags such as "qwen3:8b".
  public var displayName: String {
    if provider == .selfHosted { return id }
    var name = ""
    var isAfterNumber = false
    for word in id.split(separator: "-") {
      let isNumber = word.allSatisfy(\.isNumber)
      if isNumber, isAfterNumber {
        name += "."
      } else if !name.isEmpty {
        name += name == "GPT" ? "-" : " "
      }
      switch word {
      case "gpt": name += "GPT"
      case "mini", "nano", "pro": name += word
      default: name += word.prefix(1).uppercased() + word.dropFirst()
      }
      isAfterNumber = isNumber
    }
    return name
  }
}
