#if targetEnvironment(simulator)
  import UIKit
  import notify
  import os

  /// Writes in the simulator's log when a text field starts and stops being typed in, and when the
  /// keyboard comes and goes. No text is logged. `scripts/test-app.sh` prints it when a UI test
  /// fails. On a stalled Mac iOS can lose its own keyboard program, and then takes the focus away
  /// itself (#86). The call stack at the end of typing tells that from a page that does so, and the
  /// UI tests, which may tap once more only after the first, are told with a signal.
  enum FocusLog {
    /// `KeyboardOpening` in the UI tests listens for this name.
    private static let droppedByIOS = "ew.focus.dropped"
    private static let log = Logger(subsystem: "ew.focus", category: "focus")

    @MainActor static func watch() {
      // For a UI test: an iPhone can say that the keyboard changed after ours is already up.
      var token: Int32 = 0
      notify_register_dispatch("ew.input-mode.again", &token, .main) { _ in
        NotificationCenter.default.post(
          name: UITextInputMode.currentInputModeDidChangeNotification, object: nil)
      }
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
            if event.hasSuffix("ENDED"), line.contains("queue_failedConnection") {
              notify_post(droppedByIOS)
            }
          }
          log.notice("\(line, privacy: .public)")
        }
      }
    }
  }
#endif
