#if targetEnvironment(simulator)
  import UIKit
  import os

  /// Writes in the simulator's log when a text field starts and stops being typed in, and when the
  /// keyboard comes and goes. A new simulator now and then puts the first keyboard away before ours
  /// is chosen (#86), and the call stack at the end of typing says who did it. No text is logged.
  /// Goes once that is answered. `scripts/test-app.sh` prints it when a UI test fails.
  enum FocusLog {
    private static let log = Logger(subsystem: "ew.focus", category: "focus")

    @MainActor static func watch() {
      let events: [(String, Notification.Name)] = [
        ("typing began", UITextView.textDidBeginEditingNotification),
        ("typing ENDED", UITextView.textDidEndEditingNotification),
        ("one line typing began", UITextField.textDidBeginEditingNotification),
        ("one line typing ENDED", UITextField.textDidEndEditingNotification),
        ("keyboard will show", UIResponder.keyboardWillShowNotification),
        ("keyboard did show", UIResponder.keyboardDidShowNotification),
        ("keyboard WILL HIDE", UIResponder.keyboardWillHideNotification),
        ("keyboard did hide", UIResponder.keyboardDidHideNotification),
        ("app will resign active", UIApplication.willResignActiveNotification),
        ("app did become active", UIApplication.didBecomeActiveNotification),
      ]
      for (event, name) in events {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
          var line = event
          // The same field remade would be at another address.
          if let field = note.object.map({ $0 as AnyObject }) {
            line += " \(Unmanaged.passUnretained(field).toOpaque())"
          }
          if event.hasSuffix("ENDED") || event.hasSuffix("WILL HIDE") {
            let frames = Thread.callStackSymbols.dropFirst().prefix(24).map {
              $0.split(separator: " ").dropFirst().joined(separator: " ")
            }
            line += " | " + frames.joined(separator: " | ")
          }
          log.notice("\(line, privacy: .public)")
        }
      }
    }
  }
#endif
