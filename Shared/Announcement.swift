import Foundation
import notify

/// What the app and the keyboard tell each other while both are running. A message carries nothing:
/// whatever it is about is in the folder and the settings the two share.
enum Announcement: String {
  /// The app has words for the keyboard.
  case wordsWaiting = "words-waiting"
  /// One of the app's dictations began, stopped recording, ended or went.
  case dictationChanged = "dictation-changed"
  /// The keyboard has typed words that the app made.
  case wordsInserted = "words-inserted"
  /// The keyboard has typed dictated words into a field, whoever made them.
  case wordsTyped = "words-typed"
  case keyboardIsReady = "keyboard-ready"
  /// The keyboard's own microphone is busy, from the tap until the words are written.
  case keyboardIsDictating = "keyboard-dictating"
  /// The keyboard's own microphone waits for a tap.
  case keyboardIsNotDictating = "keyboard-not-dictating"
  /// The button beside "Listening" chose another language.
  case languageChosen = "language-chosen"
  /// The keyboard asked something of the app's dictation.
  case appAsked = "app-asked"
  /// The app asked the keyboard to finish the dictation it records.
  case keyboardAsked = "keyboard-asked"

  private var name: String { "com.enviouswispr.ios.\(rawValue)" }

  func post() { notify_post(name) }

  /// For as long as this process runs.
  func whenPosted(_ act: @escaping @MainActor () -> Void) {
    var token: Int32 = 0
    notify_register_dispatch(name, &token, .main) { _ in MainActor.assumeIsolated(act) }
  }

  /// Each time it is posted, until the task that reads them ends. For a page, which comes and goes.
  var posts: AsyncStream<Void> {
    AsyncStream { continuation in
      var token: Int32 = 0
      notify_register_dispatch(name, &token, .main) { _ in continuation.yield() }
      let registered = token
      continuation.onTermination = { _ in notify_cancel(registered) }
    }
  }
}
