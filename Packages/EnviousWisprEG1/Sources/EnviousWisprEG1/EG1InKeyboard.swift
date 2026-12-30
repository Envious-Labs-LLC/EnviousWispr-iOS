import EnviousWisprCore
import EnviousWisprDictation
import Foundation
import Synchronization

/// EG-1 for the keyboard's own microphone. iOS holds a keyboard to little memory and ends it without
/// a word, so the model is loaded for one polish, only where there is room, and let go of at once.
public final class EG1InKeyboard: OnDevicePolishing {
  /// What one polish may take at its largest, about 81 MB for a long dictation, and a margin.
  public static let roomNeeded = 105 << 20

  private let choice: @MainActor @Sendable () -> OnDeviceChoice?
  private let models: [URL]
  private let mark: EG1LoadMark
  private let room: @Sendable () -> Int
  private let make: @Sendable (Duration) -> any EG1Running
  private let answered: @Sendable () -> Void
  private let running = Mutex<(any EG1Running)?>(nil)
  #if TESTER
    private let look = Mutex<OnDeviceLook?>(nil)
    public var lastLook: OnDeviceLook? { look.withLock { $0 } }
    /// How often iOS has closed the keyboard at the model, with this build.
    public var closures: Int { mark.count }
  #endif

  init(
    models: [URL], mark: EG1LoadMark, choice: @escaping @MainActor @Sendable () -> OnDeviceChoice?,
    room: @escaping @Sendable () -> Int,
    make: @escaping @Sendable (Duration) -> any EG1Running,
    answered: @escaping @Sendable () -> Void = {}
  ) {
    self.models = models
    self.mark = mark
    self.choice = choice
    self.room = room
    self.make = make
    self.answered = answered
  }

  /// `models` are the folders a finished model can be in, the newest first, and `modelRoot` the
  /// folder over them, where the app keeps the engine's copies. `state` is a folder the app and the
  /// keyboard share. `room` is the memory iOS still allows this process, and `answered` runs while
  /// the model is still loaded.
  public convenience init(
    models: [URL], modelRoot: URL, state: URL, build: String,
    choice: @escaping @MainActor @Sendable () -> OnDeviceChoice?,
    room: @escaping @Sendable () -> Int,
    answered: @escaping @Sendable () -> Void = {}
  ) {
    self.init(
      models: models, mark: EG1LoadMark(folder: state, build: build), choice: choice, room: room,
      make: { EG1Polish(readingFrom: modelRoot, budget: $0) }, answered: answered)
  }

  /// False keeps today's words: not chosen, no room, not made ready by the app, or turned off here
  /// after iOS closed the keyboard at it twice.
  @MainActor public var isChosen: Bool {
    let choice = choice()
    let left = room()
    let found = eligibility(choice, room: left)
    note(found, room: left)
    return found == .ready
  }

  private func eligibility(_ choice: OnDeviceChoice?, room: Int) -> OnDeviceEligibility {
    switch choice {
    case nil: return .off
    case .waiting: return .waiting
    case .on: break
    }
    if let obstacle = obstacle(room: room) { return obstacle }
    return make(.zero).ready(among: models) == nil ? .notReady : .ready
  }

  private func obstacle(room: Int) -> OnDeviceEligibility? {
    guard room >= Self.roomNeeded else { return .noRoom }
    return mark.isOff ? .stoppedHere : nil
  }

  /// Only a tester build keeps it.
  private func note(_ found: OnDeviceEligibility, room: Int) {
    #if TESTER
      look.withLock { $0 = OnDeviceLook(state: found, bytesLeft: room) }
    #endif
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
    let left = room()
    if let obstacle = obstacle(room: left) {
      note(obstacle, room: left)
      return unpolished
    }
    guard !Task.isCancelled else {
      note(.cancelled, room: left)
      return unpolished
    }
    guard let held = mark.hold() else {
      note(.held, room: left)
      return unpolished
    }
    note(.ready, room: left)
    defer { held.release() }
    let eg1 = make(Self.budget(for: text))
    eg1.use(modelAt: eg1.ready(among: models))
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
