import EnviousWisprDictation
import Foundation

/// Where the app and the keyboard hand their dictations to the outbox.
@MainActor enum TesterReports {
  private static var outbox: TesterOutbox?

  /// Once for each process, as its dictation is set up. `origin` says where the one going on was
  /// started, and `closures` how often iOS has closed the keyboard at EG-1.
  static func watch(
    _ session: DictationSession, as owner: TesterOutbox.Owner,
    closures: @escaping @Sendable () -> Int? = { nil }, origin: @escaping @MainActor () -> String
  ) {
    PhoneFacts.startCounting()
    guard outbox == nil, let outbox = TesterOutbox.make(owner) else { return }
    self.outbox = outbox
    session.report = { report in
      let origin = await origin()
      var facts = await PhoneFacts.read(inKeyboard: owner == .keyboard)
      facts.add("origin", origin)
      facts.add("eg1_closures", closures())
      // The polish waits for this one, so it does not wait for iOS to say how it is connected.
      if report.ending != .polishing { facts.add("network", await PhoneFacts.network()) }
      await outbox.keep(report, facts: facts)
      if report.ending != .polishing { await outbox.send() }
    }
    offer()
  }

  /// The keyboard came up, or the app is on screen: whatever is left goes now.
  static func offer() {
    guard let outbox else { return }
    Task { await outbox.send() }
  }

  /// iOS woke the app because uploads of the app, or of a keyboard that is gone, have ended.
  static func handleBackgroundEvents(session name: String) async {
    if name == TesterOutbox.sessionName(.app) {
      await outbox?.answered()
    } else {
      // Making the session again is what makes iOS report.
      await TesterOutbox.make(.keyboard)?.answered()
    }
  }
}
