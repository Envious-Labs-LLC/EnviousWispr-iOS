import CoreHaptics
import Foundation

/// Key-tap haptic driver backed directly by Core Haptics (`CHHapticEngine`).
///
/// Prebuilds one crisp, light transient `CHHapticPatternPlayer`, sets
/// `playsHapticsOnly = true` (no audio graph overhead or key-click interference) and
/// `isAutoShutdownEnabled = true` (powers down when idle), and handles `stoppedHandler`,
/// `resetHandler`, and lazy restart on the next key tap.
///
/// The engine lives on a queue of its own: `start()` holds back every touch on the thread that
/// calls it until the engine is up, and a key's letter is typed after its tap is asked for. iOS
/// stops the engine after about two minutes without a key, and at audio interruptions.
nonisolated final class KeyTickHaptics: @unchecked Sendable {
  private static let intensity: Float = 0.45
  private static let sharpness: Float = 0.85

  /// Minimum pause after a failed rebuild before trying again, so an unavailable haptic
  /// server (for example during an audio interruption) never stalls typing.
  private static let failureCooldown: TimeInterval = 0.5

  private let supportsHaptics: Bool
  private let queue = DispatchQueue(
    label: "EnviousWisprKeyboardKit.haptics", qos: .userInteractive)
  // What follows is touched on `queue` only.
  private var engine: CHHapticEngine?
  private var player: CHHapticPatternPlayer?
  private var needsStart = true
  private var needsRebuild = false
  private var lastFailureAt: TimeInterval = -.infinity

  init(supportsHaptics: Bool = CHHapticEngine.capabilitiesForHardware().supportsHaptics) {
    self.supportsHaptics = supportsHaptics
  }

  /// Warms up the engine when the keyboard appears.
  func prepare() {
    queue.async { [self] in _ = start() }
  }

  /// Asks for the prebuilt tap, one for every call, and returns at once.
  func tick() {
    guard supportsHaptics else { return }
    queue.async { [self] in play() }
  }

  /// Stops the engine and releases the prebuilt player so idle/hidden memory and Taptic power
  /// stay zero.
  func tearDown() {
    queue.async { [self] in discard() }
  }

  /// Plays the tap, lazily starting or rebuilding the engine once if iOS stopped or reset it.
  private func play() {
    if playIfReady() { return }

    let now = ProcessInfo.processInfo.systemUptime
    guard now - lastFailureAt >= Self.failureCooldown else { return }
    discard()
    if !playIfReady() {
      lastFailureAt = now
      discard()
    }
  }

  private func discard() {
    player = nil
    engine?.stop(completionHandler: nil)
    engine = nil
    needsStart = true
    needsRebuild = false
  }

  private func start() -> Bool {
    guard ensureReady(), let engine else { return false }
    if needsStart {
      do {
        try engine.start()
        needsStart = false
      } catch {
        needsStart = true
        return false
      }
    }
    return true
  }

  private func playIfReady() -> Bool {
    guard start(), let player else { return false }
    do {
      try player.start(atTime: CHHapticTimeImmediate)
      return true
    } catch {
      needsStart = true
      return false
    }
  }

  private func ensureReady() -> Bool {
    guard supportsHaptics else { return false }
    if engine == nil {
      do {
        let created = try CHHapticEngine()
        created.playsHapticsOnly = true
        created.isAutoShutdownEnabled = true
        created.stoppedHandler = { [weak self] _ in
          guard let self else { return }
          self.queue.async { self.needsStart = true }
        }
        created.resetHandler = { [weak self] in
          guard let self else { return }
          self.queue.async { self.handleReset() }
        }
        engine = created
        needsStart = true
        needsRebuild = true
      } catch {
        return false
      }
    }
    if needsRebuild || player == nil {
      guard let engine else { return false }
      do {
        let event = CHHapticEvent(
          eventType: .hapticTransient,
          parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: Self.intensity),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: Self.sharpness),
          ],
          relativeTime: 0
        )
        player = try engine.makePlayer(with: CHHapticPattern(events: [event], parameters: []))
        needsRebuild = false
      } catch {
        player = nil
        needsRebuild = true
        return false
      }
    }
    return player != nil
  }

  private func handleReset() {
    player = nil
    needsRebuild = true
    needsStart = true
  }
}
