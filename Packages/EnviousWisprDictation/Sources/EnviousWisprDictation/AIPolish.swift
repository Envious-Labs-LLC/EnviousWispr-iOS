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
    let (answers, answer) = AsyncStream.makeStream(of: CloudPolishResult.self)
    // Not a task group, which would itself wait for a polish that is stuck.
    let polishing = Task { answer.yield(await polish(text, with: model, locale: locale)) }
    let givingUp = Task {
      try await pause()
      answer.yield(CloudPolishResult(text: text, didPolish: false, fallbackReason: .timedOut))
    }
    defer {
      polishing.cancel()
      givingUp.cancel()
    }
    for await result in answers { return result }
    return CloudPolishResult(text: text, didPolish: false, fallbackReason: .cancelled)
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
    // Every way of sending ends here, so the yes is looked at here too.
    guard PolishSettings(appGroup: appGroup)?.isAllowed(model.provider) == true else {
      return CloudPolishResult(text: text, didPolish: false, fallbackReason: .cancelled)
    }
    // Made for each dictation, so that nothing of it stays in the keyboard's memory.
    return await CloudPolishClient(keyStore: KeychainAPIKeyStore(accessGroup: appGroup)).polish(
      text,
      configuration: CloudPolishConfiguration(
        model: model, language: locale.language.languageCode?.identifier,
        customWords: CustomDictionaryStore.words(in: appGroup)))
  }

  /// A model given only "Yeah" makes things up. The same limits as the Mac app.
  static func isLongEnough(_ text: String, locale: Locale) -> Bool {
    if let language = locale.language.languageCode?.identifier,
      languagesWithoutSpaces.contains(language)
    {
      return text.unicodeScalars.count { !$0.properties.isWhitespace } >= 10
    }
    return text.split(whereSeparator: \.isWhitespace).count > 3
  }
}

/// Why words were typed without the AI polish that was asked for.
public struct PolishProblem: Equatable, Sendable {
  public let provider: CloudPolishProvider
  public let reason: CloudPolishFallbackReason

  public init(provider: CloudPolishProvider, reason: CloudPolishFallbackReason) {
    self.provider = provider
    self.reason = reason
  }

  /// Nil when there is nothing worth telling someone who dictates: the polish worked, was stopped,
  /// or was turned down because it changed what was said.
  public init?(provider: CloudPolishProvider, result: CloudPolishResult) {
    switch result.fallbackReason {
    case nil, .emptyInput, .cancelled, .outputRejected: return nil
    case let reason?: self.init(provider: provider, reason: reason)
    }
  }
}
