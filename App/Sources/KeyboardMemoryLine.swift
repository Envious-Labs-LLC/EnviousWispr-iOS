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
        guard await isForTesting else { return }
        line = Self.words(for: KeyboardMemory.recorded)
      }
  }

  /// A TestFlight build is signed by the App Store's sandbox. Asking does not ask for a sign-in.
  private var isForTesting: Bool {
    get async {
      #if DEBUG
        true
      #else
        (try? await AppTransaction.shared)?.unsafePayloadValue.environment == .sandbox
      #endif
    }
  }

  static func words(for memory: KeyboardMemory?) -> String {
    guard let memory else { return "Keyboard memory: not read yet" }
    func megabytes(_ bytes: Int) -> Int { bytes >> 20 }
    #if targetEnvironment(simulator)
      let limit = "no limit in the Simulator"
    #else
      let limit = memory.limit.map { "limit \(megabytes($0))" } ?? "limit not told"
    #endif
    return "Keyboard memory: \(megabytes(memory.inUse)) MB in use, "
      + "\(megabytes(memory.mostInUse)) at most, \(limit)"
  }
}
