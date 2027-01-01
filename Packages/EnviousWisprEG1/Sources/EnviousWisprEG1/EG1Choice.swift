import EnviousWisprCore
import EnviousWisprDictation
import Foundation
import Observation

/// EG-1's files, as the download keeps them.
@MainActor public protocol EG1Files: AnyObject {
  /// Where the finished models are, the newest first. A second one is an earlier model, which stays
  /// until the newest works.
  func readyFolders() -> [URL]
  /// Starts the download, or goes on with one that was paused.
  func fetch() async
  /// The newest model works, so an earlier one can go. What all of it takes up is read again.
  func dropEarlier() async
  /// Gives the space back. `release` must make the engine let go of the files first.
  func remove(release: @escaping @Sendable () async -> Void) async
}

/// EG-1 as the person's choice: the one place that joins the engine, the download and what was
/// saved. Nothing else touches the three together.
@MainActor @Observable public final class EG1Choice: OnDevicePolishing {
  /// What to say when its copy could not be made.
  public enum Trouble: Equatable {
    /// No company gets the words, so they are only tidied.
    case tidiedOnly
    /// The person's key goes on polishing.
    case keyPolishes(CloudPolishProvider)
  }

  /// Making the model ready, which takes seconds.
  public private(set) var isPreparing = false
  /// Its copy could not be made, or a memory warning ended it, so the words are tidied only.
  public private(set) var couldNotStart = false
  /// The same for the new model of an update, while the earlier one goes on polishing.
  public private(set) var updateCouldNotStart = false

  @ObservationIgnored private let engine: any EG1Running
  @ObservationIgnored private let files: any EG1Files
  /// Nil when this app may not use what it shares with the keyboard. Then nothing is ever chosen.
  @ObservationIgnored private let settings: PolishSettings?
  @ObservationIgnored private let isDictating: @MainActor () -> Bool
  /// Keeps the app running through a preparation. Returns what ends that.
  @ObservationIgnored private let holdAwake: @MainActor () -> @MainActor () -> Void
  /// Counts the saves made here, so that a page showing the choice draws again.
  private var saves = 0

  /// Also runs when the Action button or Control Center launches the app with no screen.
  public init(
    engine: any EG1Running, files: any EG1Files, settings: PolishSettings?,
    isDictating: @escaping @MainActor () -> Bool,
    holdAwake: @escaping @MainActor () -> @MainActor () -> Void = { {} }
  ) {
    self.engine = engine
    self.files = files
    self.settings = settings
    self.isDictating = isDictating
    self.holdAwake = holdAwake
    filesChanged()
    couldNotStart = engine.condition == .failed
    updateCouldNotStart = updateFailed
  }

  /// Read each time: a company chosen on the page leaves EG-1 by itself.
  public var choice: OnDeviceChoice? {
    _ = saves
    return settings?.onDevice
  }

  public var isChosen: Bool { choice == .on }

  public var isReady: Bool { engine.isReady }

  /// Nil unless its copy could not be made. It goes by what the keyboard goes by, so that no page
  /// says the words stay here while a key is polishing them.
  public var trouble: Trouble? {
    guard couldNotStart else { return nil }
    guard let company = settings?.chosenModel?.provider else { return .tidiedOnly }
    return .keyPolishes(company)
  }

  nonisolated public func polish(_ text: String, locale: Locale) async -> CloudPolishResult {
    await engine.polish(text, locale: locale)
  }

  /// The person chose EG-1. A company chosen before goes on polishing until EG-1 is ready. Chosen
  /// again while it is on, as to fetch a model that is gone, it stays on.
  public func choose() async {
    guard let settings else { return }
    filesChanged()
    if settings.onDevice != .on { save(settings.provider, engine.isReady ? .on : .waiting) }
    if files.readyFolders().isEmpty { await files.fetch() }
    await takeOver()
  }

  /// The person chose a company, or Off. A download goes on, and EG-1 no longer takes over.
  public func choose(_ provider: CloudPolishProvider?) {
    let wasChosen = settings?.onDevice != nil
    save(provider, nil)
    if wasChosen { engine.stop() }
  }

  /// Cancels the download, or removes the model. The choice is saved before anything is awaited,
  /// so that an app ended halfway never shows EG-1 chosen with no files.
  public func remove() async {
    if let settings, let chosen = settings.onDevice {
      // Never silently back to a company: removed while on, AI polish is off.
      save(chosen == .on ? nil : settings.provider, nil)
    }
    couldNotStart = false
    updateCouldNotStart = false
    await files.remove { [engine] in await engine.release() }
  }

  /// The download has a model for the engine, or no longer has one. A new model that is not ready
  /// yet never takes the place of one that is.
  public func filesChanged() {
    let models = files.readyFolders()
    engine.use(modelAt: engine.ready(among: models) ?? models.first)
  }

  /// The new model of an update cannot be made ready, and the earlier one is still there.
  private var updateFailed: Bool {
    let models = files.readyFolders()
    guard models.count > 1, let newest = models.first else { return false }
    return engine.condition(of: newest) == .failed && engine.ready(among: models) != nil
  }

  /// Makes the newest EG-1 ready and lets it take over, if it is chosen. Call only while the app is
  /// on screen: iOS may stop an app off screen in the middle of preparing. Never beside a dictation,
  /// as preparing takes the most memory of all, and one begun with a company would lose its polish.
  public func takeOver() async {
    guard settings?.onDevice != nil, !isPreparing, !isDictating(),
      let newest = files.readyFolders().first
    else { return }
    // An earlier one that is ready stays in use until the newest has answered.
    filesChanged()
    // The new one of an update that failed waits for the person.
    let hadToPrepare = !updateFailed && engine.condition(of: newest) != .ready
    if hadToPrepare {
      // One that a memory warning ended is made anew; one that failed waits for the person.
      couldNotStart = engine.condition == .failed
      isPreparing = true
      let done = holdAwake()
      await engine.prepare(modelAt: newest)
      done()
      isPreparing = false
    }
    updateCouldNotStart = updateFailed
    if hadToPrepare || files.readyFolders().count > 1, engine.condition(of: newest) == .ready {
      await files.dropEarlier()
    }
    // Nothing goes on by itself now. Removed meanwhile, it has nothing to start.
    couldNotStart = [.failed, .unprepared].contains(engine.condition)
    // The choice may have changed, or a dictation begun, while it was preparing.
    guard let settings, settings.onDevice == .waiting, engine.isReady, !isDictating()
    else { return }
    save(settings.provider, .on)
  }

  /// After a copy that could not be made.
  public func tryAgain() async {
    files.readyFolders().first.map(engine.forgetFailure(of:))
    couldNotStart = false
    updateCouldNotStart = false
    await takeOver()
  }

  public func memoryWarning() { engine.stop() }

  private func save(_ provider: CloudPolishProvider?, _ onDevice: OnDeviceChoice?) {
    settings?.save(provider: provider, onDevice: onDevice)
    saves += 1
  }
}
