import EnviousWisprCore
import EnviousWisprDictation
import Foundation
import Synchronization

/// EG-1 for the keyboard's own microphone. iOS holds a keyboard to little memory and ends it without
/// a word, so the model is loaded for one polish, only where there is room, and let go of at once.
public final class EG1InKeyboard: OnDevicePolishing {
  /// What one polish may take at its largest, about 81 MB for a long dictation, and a margin.
  public static let roomNeeded = 105 << 20

  private let isOn: @MainActor @Sendable () -> Bool
  private let model: URL
  private let mark: EG1LoadMark
  private let room: @Sendable () -> Int
  private let make: @Sendable (Duration) -> any EG1Running
  private let answered: @Sendable () -> Void
  private let running = Mutex<(any EG1Running)?>(nil)

  init(
    model: URL, mark: EG1LoadMark, isOn: @escaping @MainActor @Sendable () -> Bool,
    room: @escaping @Sendable () -> Int,
    make: @escaping @Sendable (Duration) -> any EG1Running,
    answered: @escaping @Sendable () -> Void = {}
  ) {
    self.model = model
    self.mark = mark
    self.isOn = isOn
    self.room = room
    self.make = make
    self.answered = answered
  }

  /// `model` is the finished model's folder and `modelRoot` the folder over it, where the app
  /// keeps the engine's copy. `state` is a folder the app and the keyboard share. `room` is the
  /// memory iOS still allows this process, and `answered` runs while the model is still loaded.
  public convenience init(
    model: URL, modelRoot: URL, state: URL, build: String,
    isOn: @escaping @MainActor @Sendable () -> Bool, room: @escaping @Sendable () -> Int,
    answered: @escaping @Sendable () -> Void = {}
  ) {
    self.init(
      model: model, mark: EG1LoadMark(folder: state, build: build), isOn: isOn, room: room,
      make: { EG1Polish(readingFrom: modelRoot, budget: $0) }, answered: answered)
  }

  /// False keeps today's words: not chosen, no room, not made ready by the app, or turned off here
  /// after iOS closed the keyboard at it twice.
  @MainActor public var isChosen: Bool {
    guard isOn(), room() >= Self.roomNeeded, !mark.isOff else { return false }
    let eg1 = make(.zero)
    eg1.use(modelAt: model)
    return eg1.isReady
  }

  /// Short enough that nobody is left waiting on a slow iPhone. A short dictation takes under a
  /// second on a fast Mac and 900 characters about 3 seconds.
  static func budget(for text: String) -> Duration {
    min(.seconds(3) + .milliseconds(text.utf16.count * 1000 / 150), .seconds(9))
  }

  public func polish(_ text: String, locale: Locale) async -> CloudPolishResult {
    // Looked at again: recording and transcribing have taken their memory since it began. No
    // reason that would be said: the words are typed as they are without EG-1.
    let unpolished = CloudPolishResult(text: text, didPolish: false, fallbackReason: .cancelled)
    guard room() >= Self.roomNeeded, !mark.isOff, !Task.isCancelled, let held = mark.hold() else {
      return unpolished
    }
    defer { held.release() }
    let eg1 = make(Self.budget(for: text))
    eg1.use(modelAt: model)
    running.withLock { $0 = eg1 }
    let result = await eg1.polish(text, locale: locale)
    answered()
    await eg1.release()
    running.withLock { $0 = nil }
    // What the engine gave back goes to iOS now, not when something else asks for it.
    malloc_zone_pressure_relief(nil, 0)
    return result
  }

  /// The keyboard is leaving the screen.
  public func left() {
    running.withLock { $0 }?.stop()
    mark.leave()
  }

  /// A memory warning ends the polish and lets go of the model.
  public func memoryWarning() {
    running.withLock { $0 }?.stop()
  }
}
