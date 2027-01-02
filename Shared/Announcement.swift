import EnviousWisprCore
import Foundation
import UIKit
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
  /// The keyboard came or went, its microphone changed, or it typed dictated words. What holds now
  /// is in `KeyboardState` and `KeyboardSetup`.
  case keyboardChanged = "keyboard-changed"
  /// The button beside "Listening" chose another language.
  case languageChosen = "language-chosen"
  /// The keyboard asked something of the app's dictation.
  case appAsked = "app-asked"
  /// The app asked the keyboard to finish the dictation it records.
  case keyboardAsked = "keyboard-asked"
  /// The app's appearance setting changed between System, Light, and Dark.
  case appearanceChanged = "appearance-changed"
  /// One of the app's typing switches changed.
  case typingChanged = "typing-changed"
  /// Dictation history changed on disk (ready, edited, delivered, or deleted).
  case historyChanged = "history-changed"

  private var name: String { "com.enviouswispr.ios.\(rawValue)" }

  func post() { notify_post(name) }

  /// For as long as this process runs.
  func whenPosted(_ act: @escaping @MainActor () -> Void) {
    var token: Int32 = 0
    notify_register_dispatch(name, &token, .main) { _ in MainActor.assumeIsolated(act) }
  }

  /// Each time it is posted, until the task that reads them ends. For a page, which comes and goes.
  var posts: AsyncStream<Void> {
    #if targetEnvironment(simulator)
      // For a UI test, `-simulatorDeafToKeyboard YES`: an iPhone where no message reaches a page.
      if UserDefaults.standard.bool(forKey: "simulatorDeafToKeyboard") {
        return AsyncStream { _ in }
      }
    #endif
    return AsyncStream { continuation in
      var token: Int32 = 0
      notify_register_dispatch(name, &token, .main) { _ in continuation.yield() }
      let registered = token
      continuation.onTermination = { _ in notify_cancel(registered) }
    }
  }
}

extension AppearancePreference {
  var userInterfaceStyle: UIUserInterfaceStyle {
    switch self {
    case .system: .unspecified
    case .light: .light
    case .dark: .dark
    }
  }
}
