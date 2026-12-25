import EnviousWisprCore
import Foundation

/// What the person chose for AI polish. The app writes it and the keyboard reads it for each
/// dictation. Keys are in the Keychain, never here.
public struct PolishSettings {
  private static let providerKey = "polish.provider"

  private let defaults: UserDefaults

  public init(defaults: UserDefaults) { self.defaults = defaults }

  /// Nil when this process may not use what the app and the keyboard share.
  public init?(appGroup: String) {
    guard let defaults = UserDefaults(suiteName: appGroup) else { return nil }
    self.init(defaults: defaults)
  }

  /// Nil while AI polish is off.
  public var provider: CloudPolishProvider? {
    get { defaults.string(forKey: Self.providerKey).flatMap(CloudPolishProvider.init) }
    nonmutating set { defaults.set(newValue?.rawValue, forKey: Self.providerKey) }
  }

  /// Saved whole, so a choice outlives the list it was made from: nobody's model is swapped.
  public func model(for provider: CloudPolishProvider) -> CloudPolishModel? {
    defaults.data(forKey: Self.modelKey(provider))
      .flatMap { try? JSONDecoder().decode(CloudPolishModel.self, from: $0) }
  }

  public func choose(_ model: CloudPolishModel?, for provider: CloudPolishProvider) {
    defaults.set(model.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.modelKey(provider))
  }

  /// There is no default model: until one is chosen, words are typed without AI polish.
  public var chosenModel: CloudPolishModel? { provider.flatMap(model) }

  private static func modelKey(_ provider: CloudPolishProvider) -> String {
    "polish.model.\(provider.rawValue)"
  }
}

extension CloudPolishModel {
  /// "claude-haiku-5-5" reads "Claude Haiku 5.5", and "gpt-5.6-luna" reads "GPT-5.6 Luna".
  public var displayName: String {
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
