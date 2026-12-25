import UIKit

extension UIAccessibility {
  /// Reads it to someone using VoiceOver, after what is being read already.
  @MainActor static func announce(_ message: String) {
    let message = NSAttributedString(
      string: message, attributes: [.accessibilitySpeechQueueAnnouncement: true])
    post(notification: .announcement, argument: message)
  }
}
