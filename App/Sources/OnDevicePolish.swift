import EnviousWisprDictation
import EnviousWisprEG1
import EnviousWisprModels
import Observation
import UIKit

/// The download, as EG-1 asks for it. The engine's package and the download's know nothing of each
/// other.
@MainActor private final class EG1Download: EG1Files {
  private let download = ModelDownload.eg1

  func readyFolder() -> URL? { download.readyFolder() }

  func fetch() async {
    switch download.state {
    case .paused: await download.resume()
    case .notDownloaded, .notEnoughSpace, .damaged, .failed: await download.start()
    case .downloading, .waiting, .checking, .ready: break
    }
  }

  func remove(release: @escaping @Sendable () async -> Void) async {
    await download.remove(release: release)
  }
}

/// EG-1 in the app. Only the app links the model's engine and its download: the keyboard has no
/// memory for it. Nothing of the engine runs at launch.
@MainActor enum OnDevicePolish {
  static let choice = EG1Choice(
    engine: engine(), files: EG1Download(), settings: PolishSettings(appGroup: appGroup),
    isDictating: { isDictating },
    holdAwake: {
      // Going to another app must not cut a preparation off.
      let time = BackgroundTime()
      return { time.end() }
    })

  /// Called as the app launches.
  static func start() {
    let center = NotificationCenter.default
    let warned = center.notifications(named: UIApplication.didReceiveMemoryWarningNotification)
      .map { _ in }
    let shown = center.notifications(named: UIApplication.didBecomeActiveNotification)
      .map { _ in }
    Task {
      for await _ in warned { choice.memoryWarning() }
    }
    Task {
      for await _ in shown { await takeOver() }
    }
    // A download may end while the app is on screen.
    Task {
      for await state in Observations({ ModelDownload.eg1.state }) {
        guard case .ready = state else { continue }
        choice.filesChanged()
        await takeOver()
      }
    }
    // What could not happen beside a dictation happens after it.
    Task {
      for await busy in Observations({ isDictating }) {
        if !busy { await takeOver() }
      }
    }
  }

  private static var isDictating: Bool {
    let session = AppDictation.shared.session
    return session.isRecording || session.isWriting
  }

  private static func takeOver() async {
    guard UIApplication.shared.applicationState == .active else { return }
    await choice.takeOver()
  }

  private static func engine() -> any EG1Running {
    #if targetEnvironment(simulator)
      if UserDefaults.standard.bool(forKey: "standInModel") { return SimulatorModel.engine() }
    #endif
    // The engine keeps its copy of the model beside the download, so that removal takes both.
    return EG1Polish(cacheRoot: ModelDownload.eg1.root)
  }
}
