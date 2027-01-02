import EnviousWisprCore
import Foundation

public protocol TextPolishing: Sendable {
  /// Nil while AI polish is off.
  var chosenModel: CloudPolishModel? { get }
  func polish(
    _ text: String, with model: CloudPolishModel, locale: Locale
  ) async -> CloudPolishResult
}

extension TextPolishing {
  /// Gives up when the pause ends. The company has a time limit of its own, but nothing limits
  /// the rest, such as reading the key, and the words must not wait for that.
  public func polish(
    _ text: String, with model: CloudPolishModel, locale: Locale,
    orGiveUpAfter pause: @escaping @Sendable () async throws -> Void
  ) async -> CloudPolishResult {
    await answer(for: text, orGiveUpAfter: pause) {
      await polish(text, with: model, locale: locale)
    }
  }
}

/// AI polish with the person's own key. Their text goes straight to the company they chose.
public struct AIPolish: TextPolishing {
  private static let languagesWithoutSpaces: Set<String> = [
    "zh", "yue", "ja", "th", "lo", "km", "my",
  ]

  private let appGroup: String

  /// The app and the keyboard share the settings, and the Keychain, through this App Group.
  public init(appGroup: String) { self.appGroup = appGroup }

  public var chosenModel: CloudPolishModel? { PolishSettings(appGroup: appGroup)?.chosenModel }

  public func polish(
    _ text: String, with model: CloudPolishModel, locale: Locale
  ) async -> CloudPolishResult {
    let settings = PolishSettings(appGroup: appGroup)
    let selfHostedConfig = model.provider == .selfHosted ? settings?.selfHostedConfig : nil
    if model.provider == .selfHosted, selfHostedConfig == nil {
      return CloudPolishResult(text: text, didPolish: false, fallbackReason: .invalidConfiguration)
    }
    // Every way of sending ends here, so the yes is looked at here too.
    guard settings?.isAllowed(model.provider, selfHosted: selfHostedConfig) == true else {
      return CloudPolishResult(text: text, didPolish: false, fallbackReason: .cancelled)
    }
    let selfHostedSupportsThinking: Bool =
      if model.provider == .selfHosted {
        model.supportsThinking
          ?? settings?.discoveredModels(for: .selfHosted)
          .first(where: { $0.id == model.id })?.supportsThinking
          ?? false
      } else {
        false
      }
    // Made for each dictation, so that nothing of it stays in the keyboard's memory.
    return await CloudPolishClient(keyStore: KeychainAPIKeyStore(accessGroup: appGroup)).polish(
      text,
      configuration: CloudPolishConfiguration(
        model: model, language: locale.language.languageCode?.identifier,
        customWords: CustomDictionaryStore.words(in: appGroup),
        selfHostedConfig: selfHostedConfig,
        selfHostedSupportsThinking: selfHostedSupportsThinking))
  }

  /// A model given only "Yeah" makes things up. The same limits as the Mac app.
  public static func isLongEnough(
    _ text: String, locale: Locale, excludingSentinels sentinels: [String] = []
  ) -> Bool {
    let remaining = sentinels.reduce(text) { partial, sentinel in
      sentinel.isEmpty ? partial : partial.replacingOccurrences(of: sentinel, with: " ")
    }
    if let language = locale.language.languageCode?.identifier,
      languagesWithoutSpaces.contains(language)
    {
      return remaining.unicodeScalars.count { !$0.properties.isWhitespace } >= 10
    }
    return remaining.split(whereSeparator: \.isWhitespace).count { token in
      token.contains { $0.isLetter || $0.isNumber }
    } > 3
  }
}

/// Why words were typed without the AI polish that was asked for.
public struct PolishProblem: Equatable, Sendable {
  public enum Source: Equatable, Sendable {
    /// A company, with the person's own key.
    case company(CloudPolishProvider)
    /// The model on this iPhone.
    case thisIPhone
  }

  public let source: Source
  public let reason: CloudPolishFallbackReason

  public init(source: Source, reason: CloudPolishFallbackReason) {
    self.source = source
    self.reason = reason
  }

  public init(provider: CloudPolishProvider, reason: CloudPolishFallbackReason) {
    self.init(source: .company(provider), reason: reason)
  }

  /// Nil when there is nothing worth telling someone who dictates: the polish worked, was stopped,
  /// or was turned down because it changed what was said. About the model on this iPhone only that
  /// it was too slow, or not ready, can be said.
  public init?(source: Source, result: CloudPolishResult) {
    switch (source, result.fallbackReason) {
    case (_, nil), (_, .emptyInput), (_, .cancelled), (_, .outputRejected): return nil
    case (.thisIPhone, .timedOut), (.thisIPhone, .modelUnavailable), (.company, _):
      break
    case (.thisIPhone, _): return nil
    }
    guard let reason = result.fallbackReason else { return nil }
    self.init(source: source, reason: reason)
  }
}
