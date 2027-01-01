import Foundation
import Observation

/// Downloads one model to the iPhone, checks it, and removes it.
///
/// The download goes on while the app is in the background, waits for Wi-Fi unless the person allows
/// cellular data for this one or for all, and continues after a lost connection or an ended app.
/// After an app update that names a new model it starts by itself, and the earlier model stays until
/// the new one works. What is true is read from disk, so a new launch shows what the last one left.
/// Taps, reports from iOS and network changes are handled one at a time.
@MainActor @Observable public final class ModelDownload {
  public enum State: Equatable, Sendable {
    case notDownloaded
    case notEnoughSpace(needed: Int64, free: Int64)
    case downloading(received: Int64)
    case waiting(Wait, received: Int64)
    case paused(received: Int64)
    case checking
    case ready(bytesOnDisk: Int64)
    case damaged
    case failed
  }

  /// What a download that is not moving waits for.
  public enum Wait: Equatable, Sendable {
    case wifi
    /// Wi-Fi with Low Data Mode on.
    case lowData
    /// Another phone's hotspot.
    case hotspot
    case internet
  }

  /// What the download takes from the iPhone, so that tests and the Simulator can hand in their own.
  public struct Environment: Sendable {
    /// Names the background sessions. iOS hands the name back when it wakes the app.
    public var sessionName: String
    public var configuration: @Sendable (String) -> URLSessionConfiguration
    public var freeSpace: @Sendable () -> Int64?
    public var network: @Sendable () -> AsyncStream<NetworkPath>
    public var initialPath: (@Sendable () -> NetworkPath?)?
    /// The waits before each new try of a file that stopped without getting further.
    public var retryDelays: [Duration]
    public var beforeCheck: @Sendable () async -> Void

    public static let defaultSessionName = "com.enviouswispr.ios.models"

    public init(
      sessionName: String = Environment.defaultSessionName,
      configuration: @escaping @Sendable (String) -> URLSessionConfiguration = Environment
        .background,
      freeSpace: @escaping @Sendable () -> Int64? = Environment.freeSpaceOnThisDevice,
      network: @escaping @Sendable () -> AsyncStream<NetworkPath> = NetworkPath.live,
      initialPath: (@Sendable () -> NetworkPath?)? = nil,
      retryDelays: [Duration] = [.seconds(1), .seconds(5), .seconds(20)],
      beforeCheck: @escaping @Sendable () async -> Void = {}
    ) {
      self.sessionName = sessionName
      self.configuration = configuration
      self.freeSpace = freeSpace
      self.network = network
      self.initialPath = initialPath
      self.retryDelays = retryDelays
      self.beforeCheck = beforeCheck
    }

    @Sendable public static func background(_ name: String) -> URLSessionConfiguration {
      let configuration = URLSessionConfiguration.background(withIdentifier: name)
      configuration.sessionSendsLaunchEvents = true
      configuration.isDiscretionary = false
      return configuration
    }

    @Sendable public static func freeSpaceOnThisDevice() -> Int64? {
      let key = URLResourceKey.volumeAvailableCapacityForImportantUsageKey
      return (try? URL.homeDirectory.resourceValues(forKeys: [key]))?
        .volumeAvailableCapacityForImportantUsage
    }
  }

  public private(set) var state: State = .notDownloaded
  public private(set) var isRemoving = false
  /// An earlier model is in use while the new one is on its way, or stopped.
  public private(set) var isUpdate = false
  /// The person's setting for every download. Off, models wait for Wi-Fi.
  public private(set) var allowsCellularData: Bool
  /// A new model waits for Wi-Fi, the iPhone is on cellular data, and the person has not been asked
  /// about this one.
  public private(set) var asksAboutCellularData = false
  public let model: Model

  private enum Failure: String {
    case damaged
    case incomplete
    case space
  }

  @ObservationIgnored private let store: ModelStore
  @ObservationIgnored private let environment: Environment
  @ObservationIgnored private let settings: UserDefaults
  @ObservationIgnored private let delegate: ModelSessionDelegate
  @ObservationIgnored private var sessions: [String: URLSession] = [:]
  @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
  @ObservationIgnored private var received: [String: Int64] = [:]
  @ObservationIgnored private var tries: [String: Int] = [:]
  /// How far each file has ever got since `tries` was last forgotten.
  @ObservationIgnored private var furthest: [String: Int64] = [:]
  @ObservationIgnored private var path: NetworkPath?
  @ObservationIgnored private var pathWatch: Task<Void, Never>?
  @ObservationIgnored private var line: Task<Void, Never>?
  @ObservationIgnored private var handledSessions: Set<String> = []
  @ObservationIgnored private var wakes: [String: CheckedContinuation<Void, Never>] = [:]

  private static let cellularKey = "models.cellular"
  /// The revision the person was last asked about.
  private static let answeredKey = "models.cellularAnswered"

  /// `settings` keeps what the person decided about cellular data.
  public init(
    model: Model, root: URL? = nil, settings: UserDefaults = .standard,
    environment: Environment = Environment()
  ) {
    self.model = model
    self.settings = settings
    self.environment = environment
    allowsCellularData = settings.bool(forKey: Self.cellularKey)
    store = ModelStore(model: model, root: root ?? model.root)
    let (events, continuation) = AsyncStream.makeStream(of: SessionEvent.self)
    delegate = ModelSessionDelegate(store: store, events: continuation)
    update()
    Task { [weak self] in
      for await event in events {
        await self?.inTurn { await self?.handle(event) }
      }
    }
  }

  /// The model's folder, which the engine also keeps its working copy in.
  public var root: URL { store.root }

  /// True once anything of the model is on this iPhone, so a launch knows whether to look.
  public var hasFiles: Bool { store.exists(store.root) }

  /// What all of it takes up on the iPhone now.
  public var bytesOnDisk: Int64 { store.bytesOnDisk }

  /// Where the finished models are, for the engine, the newest first: this app's own and, until that
  /// works, an earlier one. None from the moment a removal starts.
  public func readyFolders() -> [URL] {
    guard !isRemoving else { return [] }
    if store.discardBrokenModel() { update() }
    return [store.isReady ? store.ready : nil, store.earlierReady].compactMap(\.self)
  }

  // MARK: What the person and the app ask for

  /// Looks at what is on the iPhone and goes on with a download that should be going on.
  ///
  /// `isWanted` says whether the person's choice is this model. If it is, a new model is fetched
  /// without a tap where an earlier one has been. The model's folder says so: a removal takes it
  /// away, and it is in no backup. If it is not, a download that nobody tapped for ends.
  public func open(isWanted: Bool) async {
    await inTurn {
      guard !self.isRemoving else { return }
      self.store.deleteLeftovers()
      let wasPaused = self.store.hasOldPause
      let hadOldModel = self.store.deleteOldRevisions()
      self.store.discardBrokenModel()
      guard !self.store.isReady else { return self.update() }
      if isWanted {
        self.beginUpdate(paused: wasPaused)
      } else if self.isUnasked {
        await self.drop()
      }
      if hadOldModel || self.store.exists(self.store.part) {
        self.store.leaveOutOfBackups()
        await self.carryOn()
      }
      self.update()
    }
  }

  /// The earlier model goes once the new one has answered.
  public func dropEarlier() async {
    await inTurn {
      guard !self.isRemoving else { return }
      self.store.deleteEarlier()
      self.update()
    }
  }

  /// Download, and Try again.
  public func start() async {
    await inTurn {
      guard !self.isRemoving else { return }
      self.store.discardBrokenModel()
      guard !self.store.isReady else { return self.update() }
      await self.begin(clearing: [.paused, .cellular, .failed])
    }
  }

  public func pause() async {
    await inTurn {
      guard !self.isRemoving, self.canChange else { return }
      self.store.set(.paused)
      await self.stopTasks()
      self.update()
    }
  }

  public func resume() async {
    await inTurn {
      guard !self.isRemoving, self.store.has(.paused) else { return }
      await self.begin(clearing: [.paused])
    }
  }

  /// For this download only: the choice goes when the download is finished, failed or removed.
  public func useCellularData() async {
    await inTurn {
      guard !self.isRemoving, self.canChange else { return }
      self.store.set(.cellular)
      self.store.clear(.paused)
      await self.stopTasks()
      await self.startMissing()
      self.update()
    }
  }

  /// The setting for every download. One that is going on or waiting follows it at once, and off
  /// also takes back what was allowed for that one.
  public func allowCellularData(_ allowed: Bool) async {
    let usedAnyNetwork = usesAnyNetwork
    allowsCellularData = allowed
    settings.set(allowed, forKey: Self.cellularKey)
    await inTurn {
      guard !self.isRemoving else { return }
      if !allowed { self.store.clear(.cellular) }
      if self.canChange, !self.store.has(.paused), self.usesAnyNetwork != usedAnyNetwork {
        await self.stopTasks()
        await self.startMissing()
      }
      self.update()
    }
  }

  /// The answer to `asksAboutCellularData`, for this model only.
  public func answerAboutCellularData(downloadNow: Bool) async {
    settings.set(model.revision, forKey: Self.answeredKey)
    if downloadNow { await useCellularData() } else { update() }
  }

  /// Gives the space back, whether the model is here or on its way. `release` must make the engine
  /// let go of the files before they are deleted.
  public func remove(release: @escaping @Sendable () async -> Void = {}) async {
    isRemoving = true
    await inTurn {
      await self.forgetTasks()
      await release()
      await Self.delete(self.store.setAside())
      self.state = .notDownloaded
      self.isRemoving = false
      self.update()
    }
  }

  /// For `.backgroundTask(.urlSession(matching:))`, which iOS runs when it wakes the app for the
  /// download. Returns once what it held back has been handled.
  public func handleBackgroundEvents(session name: String) async {
    guard sessionNames.contains(name) else { return }
    // Making the session is what makes iOS report.
    await inTurn { _ = self.session(name) }
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        if handledSessions.remove(name) != nil || Task.isCancelled {
          continuation.resume()
        } else {
          wakes[name] = continuation
        }
      }
    } onCancel: {
      Task { @MainActor [weak self] in self?.wakes.removeValue(forKey: name)?.resume() }
    }
  }

  // MARK: Downloading

  /// Starts the new model of an app update, or goes on with one that stopped for room or for the
  /// line. One that arrived damaged waits for a tap, so that a bad file is not fetched again at
  /// every opening.
  private func beginUpdate(paused: Bool) {
    guard store.exists(store.root) else { return }
    if store.exists(store.part) {
      guard isUnasked, store.has(.failed),
        store.value(of: .failed) != Failure.damaged.rawValue
      else { return }
      store.clear(.cellular)
      store.clear(.failed)
    } else if (try? store.makePartFolder()) != nil {
      store.set(.automatic)
      if paused { store.set(.paused) }
    }
  }

  /// This download came with an app update: it brings a new model to an iPhone that has had one.
  /// Trying it again after it stopped does not make it a download the person asked for.
  private var isUnasked: Bool {
    store.exists(store.part) && (store.has(.automatic) || store.earlierReady != nil)
  }

  private func drop() async {
    await forgetTasks()
    store.delete(store.part)
    // Nor is it short of room any more.
    state = .notDownloaded
  }

  private func forgetTasks() async {
    for name in sessionNames {
      for task in await session(name).allTasks { task.cancel() }
    }
    tasks = [:]
    received = [:]
    forgetTries()
    stopWatching()
  }

  /// Checks for room before the server is asked for anything, then downloads. Without room,
  /// what the download remembers stays as it was.
  private func begin(clearing markers: [ModelStore.Marker]) async {
    if let shortage = shortage() {
      state = shortage
      return
    }
    markers.forEach(store.clear)
    do {
      try store.makePartFolder()
    } catch {
      state = .failed
      return
    }
    forgetTries()
    await carryOn()
    update()
  }

  /// Takes up the download where it is: the tasks iOS still has, the files that have arrived, and a
  /// new task for each file that has neither.
  private func carryOn() async {
    await takeUpTasks()
    // A pause or a failure that the app was ended in the middle of.
    if store.has(.paused) || store.has(.failed) { await stopTasks() }
    await checkArrived()
    await startMissing()
  }

  private var sessionNames: [String] {
    [environment.sessionName, "\(environment.sessionName).anyway"]
  }

  /// The first session waits for Wi-Fi. The second is for the person who allowed cellular data.
  private func session(_ name: String) -> URLSession {
    if let session = sessions[name] { return session }
    let configuration = environment.configuration(name)
    if name == environment.sessionName {
      configuration.allowsExpensiveNetworkAccess = false
      configuration.allowsConstrainedNetworkAccess = false
    }
    let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    sessions[name] = session
    return session
  }

  /// The tasks iOS still has, from before this launch as well.
  private func takeUpTasks() async {
    for name in sessionNames {
      for case let task as URLSessionDownloadTask in await session(name).allTasks
      where task.state == .running || task.state == .suspended {
        guard let file = ModelSessionDelegate.file(of: task, in: model), !isDone(file),
          tasks[file.name] == nil || tasks[file.name] === task
        else {
          task.cancel()
          continue
        }
        tasks[file.name] = task
        received[file.name] = max(task.countOfBytesReceived, store.savedBytes(of: file))
      }
    }
  }

  /// The only place a download task is made: after a tap, a new launch, a change of network or a
  /// stopped file.
  private func startMissing() async {
    guard store.exists(store.part), !store.has(.paused), !store.has(.failed) else { return }
    let missing = model.files.filter { !isDone($0) && tasks[$0.name] == nil }
    if !missing.isEmpty, shortage() != nil { return await fail(.space) }
    watchNetwork()
    let name = usesAnyNetwork ? sessionNames[1] : sessionNames[0]
    for file in missing {
      let task: URLSessionDownloadTask
      if let data = store.resumeData(of: file) {
        task = session(name).downloadTask(withResumeData: data)
        received[file.name] = store.savedBytes(of: file)
      } else {
        task = session(name).downloadTask(with: model.url(of: file))
        received[file.name] = 0
      }
      task.taskDescription = ModelSessionDelegate.taskName(of: file, in: model)
      tasks[file.name] = task
      task.resume()
    }
  }

  /// Stops every task and keeps what is needed to go on from where each one was.
  private func stopTasks() async {
    let running = tasks
    tasks = [:]
    for file in model.files {
      guard let task = running[file.name] else { continue }
      let bytes = max(task.countOfBytesReceived, received[file.name] ?? 0)
      // A task that never got going has nothing to give: what an earlier one left still counts.
      guard let data = await task.cancelByProducingResumeData() else { continue }
      store.saveResume(data, bytes: bytes, for: file)
      received[file.name] = bytes
    }
  }

  private func checkArrived() async {
    for file in model.files where store.exists(store.arrived(file)) {
      // A second copy, started before the first one was reported.
      tasks.removeValue(forKey: file.name)?.cancel()
      update()
      await environment.beforeCheck()
      guard await ModelStore.matches(store.arrived(file), file) else {
        await fail(.damaged)
        return
      }
      store.delete(store.passed(file))
      do {
        try FileManager.default.moveItem(at: store.arrived(file), to: store.passed(file))
      } catch {
        await fail(.incomplete)
        return
      }
      store.forgetResume(of: file)
      received[file.name] = nil
    }
    guard model.files.allSatisfy({ store.exists(store.passed($0)) }) else { return }
    do {
      try store.finish()
      stopWatching()
    } catch {
      await fail(.incomplete)
    }
  }

  private func handle(_ event: SessionEvent) async {
    switch event {
    case .progress(let task, let name, let bytes):
      guard tasks[name] === task else { return }
      let shown = receivedBytes / 1_000_000
      received[name] = bytes
      if bytes > furthest[name, default: 0] {
        furthest[name] = bytes
        tries[name] = 0
      }
      if receivedBytes / 1_000_000 != shown { update() }
    case .arrived:
      guard !isRemoving, store.exists(store.part) else { return }
      await checkArrived()
      update()
    case .refused(let task, let name):
      guard !isRemoving, tasks[name] === task, let file = file(named: name) else { return }
      tasks[name] = nil
      store.forgetResume(of: file)
      await fail(.incomplete)
    case .stopped(let task, let name, let stop):
      guard !isRemoving, store.exists(store.part), let file = file(named: name) else { return }
      await stopped(file, task, stop)
      update()
    case .backgroundEventsHandled(let name):
      if let wake = wakes.removeValue(forKey: name) {
        wake.resume()
      } else {
        handledSessions.insert(name)
      }
    }
  }

  /// A file stopped short: a lost connection, a full disk, or iOS ending the task.
  private func stopped(_ file: Model.File, _ task: URLSessionDownloadTask, _ stop: Stop) async {
    if let current = tasks[file.name], current !== task {
      // Only the task iOS ended at a force quit, reported after its file was started again, is
      // worth more than the new one.
      guard stop.endedByIOS, stop.resumeData != nil, stop.received > current.countOfBytesReceived
      else { return }
      current.cancel()
    } else if stop.isOurOwn {
      return
    }
    guard !isDone(file) else { return }
    tasks[file.name] = nil
    if let data = stop.resumeData {
      store.saveResume(data, bytes: stop.received, for: file)
      received[file.name] = stop.received
    } else if path?.isOnline != false {
      // What we had no longer works. Offline, it may still.
      store.forgetResume(of: file)
      received[file.name] = 0
    }
    if stop.endedByIOS {
      await startMissing()
    } else if path?.isOnline != false {
      await tryAgain(file)
    }
    // Offline, the next change of network starts it.
  }

  private func tryAgain(_ file: Model.File) async {
    let attempt = tries[file.name, default: 0]
    guard attempt < environment.retryDelays.count else { return await fail(.incomplete) }
    tries[file.name] = attempt + 1
    let delay = environment.retryDelays[attempt]
    Task { [weak self] in
      try? await Task.sleep(for: delay)
      await self?.inTurn {
        await self?.startMissing()
        self?.update()
      }
    }
  }

  private func forgetTries() {
    tries = [:]
    furthest = [:]
  }

  private func fail(_ failure: Failure) async {
    await stopTasks()
    if failure == .damaged {
      // Thrown away, whole. The folder stays only to remember why, and who started it.
      let wasAutomatic = store.has(.automatic)
      store.delete(store.part)
      try? store.makePartFolder()
      if wasAutomatic { store.set(.automatic) }
      received = [:]
    }
    store.set(.failed, failure.rawValue)
    // It was for this download only.
    store.clear(.cellular)
    stopWatching()
    update()
  }

  // MARK: What is true now

  /// Not enough room for what is left to download, the engine's working copy and a little over.
  private func shortage() -> State? {
    let needed = model.downloadBytes - receivedBytes + model.workingCopyBytes + model.spareBytes
    guard let free = environment.freeSpace(), free < needed else { return nil }
    return .notEnoughSpace(needed: needed, free: free)
  }

  private var usesAnyNetwork: Bool { allowsCellularData || store.has(.cellular) }

  private var canChange: Bool { store.exists(store.part) && !store.has(.failed) }

  private func file(named name: String) -> Model.File? { model.files.first { $0.name == name } }

  private func isDone(_ file: Model.File) -> Bool {
    store.exists(store.passed(file)) || store.exists(store.arrived(file))
  }

  private var receivedBytes: Int64 {
    model.files.reduce(0) { total, file in
      total
        + (isDone(file)
          ? file.bytes : min(file.bytes, received[file.name] ?? store.savedBytes(of: file)))
    }
  }

  private var wait: Wait? {
    guard let path else { return nil }
    guard path.isOnline else { return .internet }
    guard !usesAnyNetwork, path.isExpensive || path.isConstrained else { return nil }
    // Someone who is on Wi-Fi is never told to wait for it.
    guard path.usesWiFi, !path.usesCellular else { return .wifi }
    return path.isConstrained ? .lowData : .hotspot
  }

  private func update() {
    guard !isRemoving else { return }
    state = current()
    isUpdate = !store.isReady && store.earlierReady != nil
    let waitsForWiFi = if case .waiting(.wifi, _) = state { true } else { false }
    asksAboutCellularData =
      waitsForWiFi && isUnasked && settings.string(forKey: Self.answeredKey) != model.revision
  }

  private func current() -> State {
    if store.isReady { return .ready(bytesOnDisk: store.bytesOnDisk) }
    if let failure = store.value(of: .failed).flatMap(Failure.init) {
      if failure == .damaged { return .damaged }
      if failure == .space, let shortage = shortage() { return shortage }
      return .failed
    }
    guard store.exists(store.part) else {
      if case .notEnoughSpace = state { return state }
      return .notDownloaded
    }
    if store.has(.paused) { return .paused(received: receivedBytes) }
    if model.files.allSatisfy(isDone) { return .checking }
    if let wait { return .waiting(wait, received: receivedBytes) }
    return .downloading(received: receivedBytes)
  }

  private func watchNetwork() {
    guard pathWatch == nil else { return }
    path = environment.initialPath?()
    let changes = environment.network()
    pathWatch = Task { [weak self] in
      for await path in changes {
        await self?.inTurn {
          guard let self, self.pathWatch != nil else { return }
          self.path = path
          if path.isOnline {
            self.forgetTries()
            await self.startMissing()
          }
          self.update()
        }
      }
    }
  }

  private func stopWatching() {
    pathWatch?.cancel()
    pathWatch = nil
    path = nil
  }

  private func inTurn(_ work: @escaping @MainActor () async -> Void) async {
    let before = line
    let turn = Task { @MainActor in
      await before?.value
      await work()
    }
    line = turn
    await turn.value
  }

  @concurrent private static func delete(_ folder: URL) async {
    try? FileManager.default.removeItem(at: folder)
  }
}
