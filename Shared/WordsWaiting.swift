import Foundation
import notify

/// Tells a keyboard that is already on screen that the app has words for it. The message carries
/// nothing: the words are in the folder the two share.
enum WordsWaiting {
  private static let name = "com.enviouswispr.ios.words-waiting"

  static func announce() { notify_post(name) }

  /// For as long as this process runs.
  static func whenAnnounced(_ act: @escaping @MainActor () -> Void) {
    var token: Int32 = 0
    notify_register_dispatch(name, &token, .main) { _ in MainActor.assumeIsolated(act) }
  }
}
