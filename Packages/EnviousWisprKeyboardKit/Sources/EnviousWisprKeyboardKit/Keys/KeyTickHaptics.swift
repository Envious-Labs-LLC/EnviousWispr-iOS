import CoreHaptics
import Foundation

/// Key-tap haptic driver backed directly by Core Haptics (`CHHapticEngine`).
///
/// Prebuilds one crisp, light transient `CHHapticPatternPlayer`, sets
/// `playsHapticsOnly = true` (no audio graph overhead or key-click interference) and
/// `isAutoShutdownEnabled = true` (powers down when idle), and handles `stoppedHandler`,
/// `resetHandler`, and lazy restart on the next key tap.
@MainActor
final class KeyTickHaptics {
  private static let intensity: Float = 0.45
  private static let sharpness: Float = 0.85

  /// Minimum pause after a failed rebuild before trying again, so an unavailable haptic
  /// server (for example during an audio interruption) never stalls typing.
  private static let failureCooldown: TimeInterval = 0.5

  private let supportsHaptics: Bool
  private var engine: CHHapticEngine?
  private var player: CHHapticPatternPlayer?
  private var needsStart = true
  private var needsRebuild = false
  private var lastFailureAt: TimeInterval = -.infinity

  init(supportsHaptics: Bool = CHHapticEngine.capabilitiesForHardware().supportsHaptics) {
    self.supportsHaptics = supportsHaptics
  }

  /// Warms up the engine asynchronously when the keyboard appears, without blocking the
  /// first frame.
  func prepare() {
    guard ensureReady(), needsStart, let engine else { return }
    needsStart = false
    engine.start { [weak self] error in
      guard error != nil else { return }
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self?.needsStart = true
        }
      }
    }
  }

  /// Plays the prebuilt tap, lazily starting or rebuilding the
  /// engine once if iOS stopped or reset it.
  func tick() {
    guard supportsHaptics else { return }
    if playIfReady() { return }

    let now = ProcessInfo.processInfo.systemUptime
    guard now - lastFailureAt >= Self.failureCooldown else { return }
    tearDown()
    if !playIfReady() {
      lastFailureAt = now
      tearDown()
    }
  }

  /// Stops the engine and releases the prebuilt player so idle/hidden memory and Taptic power
  /// stay zero.
  func tearDown() {
    player = nil
    engine?.stop(completionHandler: nil)
    engine = nil
    needsStart = true
    needsRebuild = false
  }

  private func playIfReady() -> Bool {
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
    guard let player else { return false }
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
          DispatchQueue.main.async {
            MainActor.assumeIsolated {
              self?.needsStart = true
            }
          }
        }
        created.resetHandler = { [weak self] in
          DispatchQueue.main.async {
            MainActor.assumeIsolated {
              self?.handleReset()
            }
          }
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
