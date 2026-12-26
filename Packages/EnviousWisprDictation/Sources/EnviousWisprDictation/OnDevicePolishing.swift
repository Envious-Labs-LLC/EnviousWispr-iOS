import EnviousWisprCore
import Foundation

/// A model that polishes on this iPhone: the text stays on it, and the person's own key is not used.
public protocol OnDevicePolishing: Sendable {
  /// Whether it can polish now. A dictation asks as it starts, so the answer must be quick.
  var isReady: Bool { get }
  func polish(_ text: String, locale: Locale) async -> CloudPolishResult
}

extension OnDevicePolishing {
  /// Gives up when the pause ends, and then the text stays as it was.
  public func polish(
    _ text: String, locale: Locale,
    orGiveUpAfter pause: @escaping @Sendable () async throws -> Void
  ) async -> CloudPolishResult {
    await answer(for: text, orGiveUpAfter: pause) { await polish(text, locale: locale) }
  }
}

/// What `polish` makes of the text, or the text as it was when the pause ends first or the caller
/// gives up.
func answer(
  for text: String, orGiveUpAfter pause: @escaping @Sendable () async throws -> Void,
  from polish: @escaping @Sendable () async -> CloudPolishResult
) async -> CloudPolishResult {
  let (answers, answer) = AsyncStream.makeStream(of: CloudPolishResult.self)
  // Not a task group, which would itself wait for a polish that is stuck.
  let polishing = Task { answer.yield(await polish()) }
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
