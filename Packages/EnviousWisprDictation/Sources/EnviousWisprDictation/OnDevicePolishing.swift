import EnviousWisprCore
import Foundation

/// A model that polishes on this iPhone: the text stays on it, and the person's own key is not used.
public protocol OnDevicePolishing: Sendable {
  /// Whether the person chose it and it took over. A dictation asks as it starts, so the answer
  /// must be quick. A chosen model that cannot polish says so when asked, and no company is asked.
  @MainActor var isChosen: Bool { get }
  /// Whether the model is prepared and ready on this iPhone, even when another polish choice is active.
  @MainActor var isReady: Bool { get }
  func polish(_ text: String, locale: Locale) async -> CloudPolishResult
  #if TESTER
    /// What it found when it was last asked whether it is chosen, or to polish.
    var lastLook: OnDeviceLook? { get }
  #endif
}

extension OnDevicePolishing {
  @MainActor public var isReady: Bool { isChosen }

  #if TESTER
    public var lastLook: OnDeviceLook? { nil }
  #endif

  /// Gives up when the pause ends, and then the text stays as it was.
  public func polish(
    _ text: String, locale: Locale,
    orGiveUpAfter pause: @escaping @Sendable () async throws -> Void
  ) async -> CloudPolishResult {
    await answer(for: text, orGiveUpAfter: pause) { await polish(text, locale: locale) }
  }
}

/// Whether EG-1 can polish in this process, and if not, why.
public enum OnDeviceEligibility: String, Codable, Sendable {
  case ready
  /// Not chosen, or chosen and not ready yet.
  case off, waiting
  case noRoom
  /// iOS closed the keyboard at it twice with this build.
  case stoppedHere
  /// The app has not made it ready.
  case notReady
  /// The dictation was given up before the model was loaded.
  case cancelled
  /// No mark could be written, or another polish holds it.
  case held
}

/// What polishes a dictation: the model on this iPhone when it is chosen, or else the company the
/// person chose for their own key. Nothing else gets the words.
enum PolishChoice {
  case off
  case onDevice(any OnDevicePolishing)
  case cloud(any TextPolishing, CloudPolishModel)

  @MainActor init(_ onDevice: (any OnDevicePolishing)?, _ polisher: (any TextPolishing)?) {
    if let onDevice, onDevice.isChosen {
      self = .onDevice(onDevice)
    } else if let polisher, let model = polisher.chosenModel {
      self = .cloud(polisher, model)
    } else {
      self = .off
    }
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
