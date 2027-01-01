import EnviousWisprCore
import EnviousWisprDictation
import EnviousWisprEG1
import EnviousWisprModels
import Observation
import UIKit

/// The download, as EG-1 asks for it. The engine's package and the download's know nothing of each
/// other.
@MainActor private final class EG1Download: EG1Files {
  private let download = ModelDownload.eg1

  func readyFolders() -> [URL] { download.readyFolders() }

  func fetch() async {
    switch download.state {
    case .paused: await download.resume()
    case .notDownloaded, .notEnoughSpace, .damaged, .failed: await download.start()
    case .downloading, .waiting, .checking, .ready: break
    }
  }

  func dropEarlier() async { await download.dropEarlier() }

  func remove(release: @escaping @Sendable () async -> Void) async {
    await download.remove(release: release)
  }
}

/// EG-1 in the app. Only the app downloads the model and makes its copy: the keyboard reads both,
/// where there is room. Nothing of the engine runs at launch.
@MainActor enum OnDevicePolish {
  private static let running = makeEngine()
  static let choice = EG1Choice(
    engine: running, files: EG1Download(), settings: PolishSettings(appGroup: appGroup),
    isDictating: { isDictating },
    holdAwake: {
      // Going to another app must not cut a preparation off.
      let time = BackgroundTime()
      return { time.end() }
    })

  /// Called as the app launches.
  static func start() {
    guard ModelOffer.isOn else {
      // Taken away again. Nobody is left with a model that they have no page to remove.
      Task { await choice.remove() }
      return
    }
    let center = NotificationCenter.default
    let warned = center.notifications(named: UIApplication.didReceiveMemoryWarningNotification)
      .map { _ in }
    let shown = center.notifications(named: UIApplication.didBecomeActiveNotification)
      .map { _ in }
    Task {
      for await _ in warned { choice.memoryWarning() }
    }
    Task {
      for await _ in shown {
        await takeOver()
        await look()
      }
    }
    // A new model on its way stops for someone who leaves EG-1.
    Task {
      var last = choice.choice
      for await now in Observations({ choice.choice }) where now != last {
        last = now
        await look()
      }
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
      var wasBusy = false
      for await busy in Observations({ isDictating }) {
        if !busy {
          // Someone who has dictated with EG-1 needs no card about it.
          if wasBusy, choice.isChosen { EG1SetupCard.dismiss() }
          await takeOver()
        }
        wasBusy = busy
      }
    }
  }

  /// Goes on with the download that should be going on. The new model of an app update starts so too.
  static func look() async { await ModelDownload.eg1.open(isWanted: choice.choice != nil) }

  private static var isDictating: Bool {
    let session = AppDictation.shared.session
    return session.isRecording || session.isWriting
  }

  private static func takeOver() async {
    guard UIApplication.shared.applicationState == .active else { return }
    await choice.takeOver()
  }

  /// Applies the latest saved idle unload policy to the in-app EG-1 engine.
  static func refreshIdlePolicy() {
    guard let polish = running as? EG1Polish else { return }
    Task { await polish.refreshIdlePolicy() }
  }

  private static func makeEngine() -> any EG1Running {
    #if targetEnvironment(simulator)
      if UserDefaults.standard.bool(forKey: "standInModel") { return SimulatorModel.engine() }
    #endif
    // The engine keeps its copy of the model beside the download, so that removal takes both.
    let store = ModelUnloadPolicyStore(appGroup: appGroup)
    return EG1Polish(
      cacheRoot: ModelDownload.eg1.root, allowsKeepLoaded: true,
      idleDuration: {
        store?.read().policy.idleDuration ?? ModelUnloadPolicy.oneMinute.idleDuration
      })
  }
}
