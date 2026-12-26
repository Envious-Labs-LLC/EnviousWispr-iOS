import EnviousWisprCore
import EnviousWisprDictation
import Foundation
import Observation

/// EG-1's files, as the download keeps them.
@MainActor public protocol EG1Files: AnyObject {
  /// Where the finished model is, or nil.
  func readyFolder() -> URL?
  /// Starts the download, or goes on with one that was paused.
  func fetch() async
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
  }

  /// Read each time: a company chosen on the page leaves EG-1 by itself.
  public var choice: OnDeviceChoice? {
    _ = saves
    return settings?.onDevice
  }

  public var isChosen: Bool { choice == .on }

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
    if files.readyFolder() == nil { await files.fetch() }
    await takeOver()
  }

  /// The person chose a company, or Off. A download goes on, and EG-1 no longer takes over.
  public func choose(_ provider: CloudPolishProvider?) { save(provider, nil) }

  /// Cancels the download, or removes the model. The choice is saved before anything is awaited,
  /// so that an app ended halfway never shows EG-1 chosen with no files.
  public func remove() async {
    if let settings, let chosen = settings.onDevice {
      // Never silently back to a company: removed while on, AI polish is off.
      save(chosen == .on ? nil : settings.provider, nil)
    }
    couldNotStart = false
    await files.remove { [engine] in await engine.release() }
  }

  /// The download has a model for the engine, or no longer has one.
  public func filesChanged() { engine.use(modelAt: files.readyFolder()) }

  /// Makes EG-1 ready and lets it take over, if it is chosen. Call only while the app is on screen:
  /// iOS may stop an app off screen in the middle of preparing. Never beside a dictation, as
  /// preparing takes the most memory of all, and one begun with a company would lose its polish.
  public func takeOver() async {
    guard settings?.onDevice != nil, !isPreparing, !isDictating(), files.readyFolder() != nil
    else { return }
    filesChanged()
    if !engine.isReady {
      // One that a memory warning ended is made anew; one that failed waits for the person.
      couldNotStart = engine.condition == .failed
      isPreparing = true
      let done = holdAwake()
      await engine.prepare()
      done()
      isPreparing = false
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
    engine.forgetFailure()
    couldNotStart = false
    await takeOver()
  }

  public func memoryWarning() { engine.stop() }

  private func save(_ provider: CloudPolishProvider?, _ onDevice: OnDeviceChoice?) {
    settings?.save(provider: provider, onDevice: onDevice)
    saves += 1
  }
}
