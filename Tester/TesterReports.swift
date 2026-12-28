import EnviousWisprDictation
import EnviousWisprTester
import Foundation

/// Where the app and the keyboard hand their dictations to the outbox.
@MainActor enum TesterReports {
  enum Owner: String { case app, keyboard }

  nonisolated static let sessionPrefix = "com.enviouswispr.ios.reports."
  private static var outbox: TesterOutbox?

  private static func sessionName(_ owner: Owner) -> String { sessionPrefix + owner.rawValue }

  /// Nil for a build made without the server's address and key.
  private static func make(_ owner: Owner) -> TesterOutbox? {
    let info = Bundle.main.infoDictionary
    guard let text = info?["TesterReportsURL"] as? String, let address = URL(string: text),
      address.host() != nil, let key = info?["TesterKey"] as? String, !key.isEmpty,
      let settings = UserDefaults(suiteName: appGroup),
      let shared = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup)
    else { return nil }
    let configuration = URLSessionConfiguration.background(withIdentifier: sessionName(owner))
    // A keyboard may use a background session only through the folder it shares with the app.
    configuration.sharedContainerIdentifier = appGroup
    configuration.sessionSendsLaunchEvents = true
    configuration.isDiscretionary = false
    configuration.timeoutIntervalForResource = 24 * 60 * 60
    return TesterOutbox(
      // One each: neither can see what the other has handed to iOS.
      folder: shared.appending(
        path: "\(TesterTraces.folderName)/\(owner.rawValue)", directoryHint: .isDirectory),
      server: .init(address: address, key: key), settings: settings, configuration: configuration,
      device: { DeviceID.current })
  }

  /// Once for each process, as its dictation is set up. `origin` says where the one going on was
  /// started, and `closures` how often iOS has closed the keyboard at EG-1.
  static func watch(
    _ session: DictationSession, as owner: Owner,
    closures: @escaping @Sendable () -> Int? = { nil }, origin: @escaping @MainActor () -> String
  ) {
    PhoneFacts.startCounting()
    guard outbox == nil, let outbox = make(owner) else { return }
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
    if name == sessionName(.app) {
      await outbox?.answered()
    } else {
      // Making the session again is what makes iOS report.
      await make(.keyboard)?.answered()
    }
  }
}
