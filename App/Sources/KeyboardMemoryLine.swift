import MarketplaceKit
import StoreKit
import SwiftUI

/// What the keyboard wrote about its memory, for a tester to copy. In a debug build and a TestFlight
/// one, never in the App Store's.
struct KeyboardMemoryLine: View {
  @Environment(\.scenePhase) private var scenePhase
  @State private var line = ""

  var body: some View {
    Text(verbatim: line)
      .quiet()
      .textSelection(.enabled)
      // Again on coming back: the keyboard may have been up in another app meanwhile.
      .task(id: scenePhase) {
        guard await Self.isForTesting() else { return }
        line = Self.words(for: KeyboardMemory.recorded)
      }
  }

  /// Either sign of TestFlight will do, and the App Store's build gives neither. iOS says where the
  /// app came from; a TestFlight build also belongs to StoreKit's sandbox. Neither asks for a
  /// sign-in, and either can fail to answer.
  @concurrent
  private static func isForTesting() async -> Bool {
    #if DEBUG
      return true
    #else
      if case .testFlight? = try? await AppDistributor.current { return true }
      return (try? await AppTransaction.shared)?.unsafePayloadValue.environment == .sandbox
    #endif
  }

  static func words(for memory: KeyboardMemory?) -> String {
    guard let memory else { return "Keyboard memory: not read yet" }
    // To the nearest: a limit read a few bytes short must not show as one less.
    func megabytes(_ bytes: Int) -> Int { (bytes + (1 << 19)) >> 20 }
    #if targetEnvironment(simulator)
      let limit = "no limit in the Simulator"
    #else
      let limit = memory.limit > 0 ? "limit \(megabytes(memory.limit))" : "limit not told"
    #endif
    return "Keyboard memory: \(megabytes(memory.inUse)) MB in use, "
      + "\(megabytes(memory.mostInUse)) at most, \(limit)"
  }
}
