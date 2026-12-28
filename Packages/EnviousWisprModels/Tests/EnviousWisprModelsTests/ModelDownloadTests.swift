import CryptoKit
import Foundation
import Observation
import Testing

@testable import EnviousWisprModels

/// The real download, against a server on this Mac. The sessions are not background ones, which a
/// test run cannot have; everything else is what the app uses.
@MainActor struct ModelDownloadTests {
  @Test func everyFileArrivesAndIsLeftOutOfBackups() async throws {
    let phone = try await Phone()
    await phone.download.start()
    try await phone.download.reaches("ready") { $0.isReady }

    let folder = try #require(phone.download.readyFolder())
    for (name, data) in phone.files {
      #expect(try Data(contentsOf: folder.appending(path: name)) == data)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 5)
    let values = try phone.download.root.resourceValues(forKeys: [.isExcludedFromBackupKey])
    #expect(values.isExcludedFromBackup == true)
    #expect(try phone.inRoot() == [Phone.revision])
    // A locked iPhone can read it, once it has been unlocked after starting.
    let kept = [phone.download.root, folder] + phone.files.keys.map { folder.appending(path: $0) }
    for url in kept {
      let protection = try FileManager.default.attributesOfItem(atPath: url.path)[.protectionKey]
      #expect(
        protection as? FileProtectionType == .completeUntilFirstUserAuthentication,
        "\(url.lastPathComponent)")
    }
  }

  @Test func aFinishedModelIsStillThereAtTheNextLaunch() async throws {
    let phone = try await Phone()
    await phone.download.start()
    try await phone.download.reaches("ready") { $0.isReady }
    try await phone.end()
    let asked = phone.server.requests.count

    let again = phone.launchedAgain()
    await again.open()
    try await again.reaches("ready") { $0.isReady }
    #expect(again.readyFolder() != nil)
    #expect(phone.server.requests.count == asked, "nothing is downloaded a second time")
  }

  @Test func aFileThatDoesNotMatchIsThrownAway() async throws {
    let phone = try await Phone()
    var spoiled = phone.files[Phone.big]!
    spoiled[1000] ^= 1  // counted: the big file is larger
    phone.server.replace(Phone.big, with: spoiled)

    await phone.download.start()
    try await phone.download.reaches("damaged") { $0 == .damaged }

    #expect(phone.download.readyFolder() == nil)
    #expect(try phone.inPart() == ["failed"])
    #expect(phone.launchedAgain().state == .damaged)

    phone.server.replace(Phone.big, with: phone.files[Phone.big]!)
    await phone.download.start()
    try await phone.download.reaches("ready") { $0.isReady }
  }

  @Test func pauseAndResumeGoOnFromTheByteReached() async throws {
    let phone = try await Phone()
    phone.server.hold(Phone.big, after: Phone.part)
    await phone.download.start()
    try await phone.download.reaches("part of the big file") { $0.received >= Phone.someOfBig }

    await phone.download.pause()
    guard case .paused(let kept) = phone.download.state else {
      Issue.record("Not paused: \(phone.download.state)")
      return
    }
    #expect(kept >= Phone.someOfBig)
    #expect(phone.launchedAgain().state == .paused(received: kept))

    phone.server.letGo()
    await phone.download.resume()
    try await phone.download.reaches("ready") { $0.isReady }
    let ranged = phone.server.requests.filter { $0.file == Phone.big }.compactMap(\.from)
    #expect(ranged.contains { $0 > 0 })
  }

  @Test func aNewLaunchGoesOnWithAPausedDownload() async throws {
    let phone = try await Phone()
    phone.server.hold(Phone.big, after: Phone.part)
    await phone.download.start()
    try await phone.download.reaches("part of the big file") { $0.received >= Phone.someOfBig }
    await phone.download.pause()
    try await phone.end()

    let later = phone.launchedAgain()
    await later.open()
    guard case .paused = later.state else {
      Issue.record("A paused download went on by itself: \(later.state)")
      return
    }
    phone.server.letGo()
    await later.resume()
    try await later.reaches("ready") { $0.isReady }
  }

  /// The Wi-Fi session has limits, the other one has none, and what the first fetched is kept.
  @Test func cellularDataGoesOnFromWhatWiFiFetched() async throws {
    let phone = try await Phone()
    phone.server.hold(Phone.big, after: Phone.part)
    await phone.download.start()
    try await phone.download.reaches("part of the big file") { $0.received >= Phone.someOfBig }

    phone.network.change(to: .cellular)
    try await phone.download.reaches("waiting for Wi-Fi") { $0.wait == .wifi }
    phone.server.letGo()
    await phone.download.useCellularData()
    try await phone.download.reaches("ready") { $0.isReady }

    let ranged = phone.server.requests.filter { $0.file == Phone.big }.compactMap(\.from)
    #expect(ranged.contains { $0 > 0 })
    let wifi = try #require(phone.configurations.made("test"))
    #expect(!wifi.allowsExpensiveNetworkAccess)
    #expect(!wifi.allowsConstrainedNetworkAccess)
    let anyway = try #require(phone.configurations.made("test.anyway"))
    #expect(anyway.allowsExpensiveNetworkAccess)
    #expect(anyway.allowsConstrainedNetworkAccess)
  }

  @Test(arguments: [
    (NetworkPath.offline, ModelDownload.Wait.internet),
    (NetworkPath.cellular, .wifi),
    (NetworkPath.hotspot, .hotspot),
    (NetworkPath.lowDataWiFi, .lowData),
  ])
  func aDownloadThatCannotGoOnSaysWhy(_ path: NetworkPath, _ wait: ModelDownload.Wait) async throws
  {
    let phone = try await Phone(on: path)
    for name in phone.files.keys { phone.server.hold(name, after: 0) }
    await phone.download.start()
    try await phone.download.reaches("waiting") { $0.wait == wait }

    phone.network.change(to: NetworkPath())
    try await phone.download.reaches("downloading") { $0 == .downloading(received: 0) }
  }

  @Test func aDroppedLineGoesOnByItself() async throws {
    let phone = try await Phone()
    phone.server.drop(Phone.big, after: Phone.part)
    await phone.download.start()
    try await phone.download.reaches("ready") { $0.isReady }
    #expect(phone.server.requests.filter { $0.file == Phone.big }.count > 1)
  }

  @Test(arguments: [408, 429, 503, 522])
  func aBusyServerIsAskedAgain(_ status: Int) async throws {
    let phone = try await Phone()
    phone.server.busy(Phone.big, status, status)
    await phone.download.start()
    try await phone.download.reaches("ready") { $0.isReady }
    #expect(phone.server.requests.filter { $0.file == Phone.big }.count == 3)
  }

  /// iOS drops what it had of a file when a resume is answered so, and the file is fetched whole.
  @Test func aBusyAnswerToAResumeStillFinishes() async throws {
    let phone = try await Phone()
    phone.server.hold(Phone.big, after: Phone.part)
    await phone.download.start()
    try await phone.download.reaches("part of the big file") { $0.received >= Phone.someOfBig }
    await phone.download.pause()

    phone.server.letGo()
    phone.server.busy(Phone.big, 503)
    await phone.download.resume()
    try await phone.download.reaches("ready") { $0.isReady }
  }

  /// Still busy after every try: it says so, and Try again fetches it.
  @Test func aServerThatStaysBusyIsGivenUpOn() async throws {
    let phone = try await Phone()
    phone.server.busy(Phone.big, 503, 503, 503, 503)
    await phone.download.start()
    try await phone.download.reaches("failed") { $0 == .failed }
    #expect(phone.server.requests.filter { $0.file == Phone.big }.count == 4)

    await phone.download.start()
    try await phone.download.reaches("ready") { $0.isReady }
  }

  @Test func tooLittleRoomAsksTheServerForNothing() async throws {
    let phone = try await Phone(freeSpace: 1000)
    await phone.download.start()
    let needed = phone.download.model.installedBytes + phone.download.model.spareBytes
    #expect(phone.download.state == .notEnoughSpace(needed: needed, free: 1000))
    #expect(phone.server.requests.isEmpty)
    #expect(!phone.download.hasFiles)
  }

  /// What iOS hands back may be shut while the iPhone is locked. It is opened up where it lands.
  @Test func aHandedBackFileCanBeReadWhileLocked() throws {
    let file = Model.File(name: "weights", bytes: 1, sha256: "")
    let store = ModelStore(
      model: Model(
        folder: "m", revision: "r", server: URL(filePath: "/"), files: [file],
        workingCopyBytes: 0, spareBytes: 0),
      root: URL.temporaryDirectory.appending(path: "locked-\(UUID().uuidString)"))
    defer { store.delete(store.root) }
    try store.makePartFolder()
    let handedBack = store.root.appending(path: "download.tmp")
    try Data("x".utf8).write(to: handedBack)
    // Start it off shut. A virtual Mac, such as GitHub's, cannot change a file's protection, so
    // there the file starts as it is and only where it ends up is checked.
    try? FileManager.default.setAttributes(
      [.protectionKey: FileProtectionType.complete], ofItemAtPath: handedBack.path)

    try store.takeIn(handedBack, as: file)

    let protection = try FileManager.default.attributesOfItem(
      atPath: store.arrived(file).path)[.protectionKey]
    #expect(protection as? FileProtectionType == .completeUntilFirstUserAuthentication)
  }

  /// A tap that finds no room leaves a pause in place, so that nothing starts by itself later.
  @Test func noRoomLeavesAPausedDownloadPaused() async throws {
    let phone = try await Phone(freeSpace: 1000)
    try phone.leftMidway(.paused)

    await phone.download.resume()
    await phone.download.start()
    guard case .notEnoughSpace = phone.download.state else {
      Issue.record("Not told about the room: \(phone.download.state)")
      return
    }
    await phone.download.open()
    guard case .paused = phone.download.state else {
      Issue.record("Went on without room: \(phone.download.state)")
      return
    }
    #expect(phone.server.requests.isEmpty)
  }

  /// A download that was going on when the room ran out does not ask for more.
  @Test func aNewLaunchWithoutRoomSaysSoAndAsksForNothing() async throws {
    let phone = try await Phone(freeSpace: 1000)
    try phone.leftMidway()

    await phone.download.open()

    guard case .notEnoughSpace = phone.download.state else {
      Issue.record("Not told about the room: \(phone.download.state)")
      return
    }
    #expect(phone.server.requests.isEmpty)
  }

  /// A server that cuts off and will not go on from there is given up on.
  @Test func aLineThatAlwaysDropsIsGivenUpOn() async throws {
    let phone = try await Phone()
    phone.server.alwaysDrop(Phone.big, after: Phone.part)
    await phone.download.start()
    try await phone.download.reaches("failed") { $0 == .failed }
    // Asked again, and not for ever.
    #expect((4..<10).contains(phone.server.requests.filter { $0.file == Phone.big }.count))
  }

  @Test func aMissingFileSaysTheDownloadDidNotFinish() async throws {
    let phone = try await Phone()
    phone.server.lose(Phone.big)
    await phone.download.start()
    try await phone.download.reaches("failed") { $0 == .failed }
    #expect(phone.launchedAgain().state == .failed)

    phone.server.find(Phone.big)
    await phone.download.start()
    try await phone.download.reaches("ready") { $0.isReady }
  }

  @Test func aWrongSizeThrowsTheModelAndItsWorkingCopyAway() async throws {
    let phone = try await Phone()
    await phone.download.start()
    try await phone.download.reaches("ready") { $0.isReady }
    let folder = try #require(phone.download.readyFolder())
    try phone.writeWorkingCopy()
    try Data("short".utf8).write(to: folder.appending(path: Phone.big))

    let later = phone.launchedAgain()
    await later.open()
    #expect(later.state == .notDownloaded)
    #expect(try phone.inRoot() == [])
  }

  @Test func removingLetsTheEngineGoFirstAndLeavesNothing() async throws {
    let phone = try await Phone()
    await phone.download.start()
    try await phone.download.reaches("ready") { $0.isReady }
    try phone.writeWorkingCopy()
    let download: ModelDownload = phone.download
    let root = download.root

    await download.remove {
      #expect(FileManager.default.fileExists(atPath: root.path))
      #expect(await download.readyFolder() == nil)
    }

    #expect(download.state == .notDownloaded)
    #expect(try FileManager.default.contentsOfDirectory(atPath: phone.home.path).isEmpty)
  }

  @Test func removingAHalfDoneDownloadLeavesNothing() async throws {
    let phone = try await Phone()
    phone.server.hold(Phone.big, after: Phone.part)
    await phone.download.start()
    try await phone.download.reaches("part of the big file") { $0.received >= Phone.someOfBig }

    await phone.download.remove()

    #expect(phone.download.state == .notDownloaded)
    #expect(try FileManager.default.contentsOfDirectory(atPath: phone.home.path).isEmpty)
  }

  @Test func anOlderModelAndItsWorkingCopyGoWhenTheAppOpens() async throws {
    let phone = try await Phone()
    let old = phone.download.root.appending(path: "older-revision")
    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    try Data("old".utf8).write(to: old.appending(path: Phone.big))
    try phone.writeWorkingCopy()

    await phone.download.open()

    #expect(phone.download.state == .notDownloaded)
    #expect(try phone.inRoot() == [])
  }
}

/// One iPhone: a folder for the model, the server it fetches from, and the network it is on.
@MainActor private final class Phone {
  nonisolated static let revision = "test-model-1"
  nonisolated static let big = "weights.bin"
  /// Every file but the big one, one byte short of a megabyte in all.
  private nonisolated static let others = [
    "config.json": 254, "settings.json": 4138, "graph.bin": 40_000, "words.bin": 955_607,
  ]
  /// A count that shows only once some of the big file has arrived. A test cannot wait for more: the
  /// download tells of its progress once a megabyte, and iOS may keep the last bytes of a file held
  /// back to itself.
  nonisolated static let someOfBig = 1_000_000
  /// Well inside the big file.
  nonisolated static let part = 1 << 20

  let files: [String: Data]
  let server: TestServer
  let network: Network
  let configurations = Configurations()
  let home: URL
  private let model: Model
  private let freeSpace: Int64
  private(set) var download: ModelDownload!
  private let life = Life()

  init(on path: NetworkPath = NetworkPath(), freeSpace: Int64 = 1 << 40) async throws {
    let sizes = Self.others.merging([Self.big: 3 << 20]) { $1 }
    files = sizes.reduce(into: [:]) { files, file in
      files[file.key] = Data((0..<file.value).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
    }
    server = try await TestServer.start(files: files)
    network = Network(path)
    self.freeSpace = freeSpace
    home = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    model = Model(
      folder: "test", revision: Self.revision, server: server.address,
      files: files.map { name, data in
        Model.File(
          name: name, bytes: Int64(data.count),
          sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
      }.sorted { $0.name < $1.name },
      workingCopyBytes: 1000, spareBytes: 1000)
    download = launchedAgain(holding: life.hold())
  }

  deinit { try? FileManager.default.removeItem(at: home) }

  /// The folder a download leaves when the app is ended before it is done.
  func leftMidway(_ marker: ModelStore.Marker? = nil) throws {
    let store = ModelStore(model: download.model, root: download.root)
    try store.makePartFolder()
    if let marker { store.set(marker) }
  }

  /// The app is ended: nothing of this download runs on beside the next one. It may be in the middle
  /// of checking a file, so this waits until it has let go of everything.
  func end() async throws {
    download = nil
    try await life.isOver()
  }

  /// A new app process over the same folder.
  func launchedAgain(holding hold: Life.Hold? = nil) -> ModelDownload {
    ModelDownload(
      model: model, root: home.appending(path: "eg1-micro", directoryHint: .isDirectory),
      environment: ModelDownload.Environment(
        sessionName: "test",
        configuration: { [configurations] in configurations.make($0) },
        freeSpace: { [freeSpace] in withExtendedLifetime(hold) { freeSpace } },
        network: { [network] in network.changes() },
        retryDelays: [.zero, .zero, .zero]))
  }

  func writeWorkingCopy() throws {
    let folder = download.root.appending(path: "prepared-engine-chip")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("working".utf8).write(to: folder.appending(path: "weights"))
  }

  func inRoot() throws -> [String] {
    guard FileManager.default.fileExists(atPath: download.root.path) else { return [] }
    return try FileManager.default.contentsOfDirectory(atPath: download.root.path).sorted()
  }

  func inPart() throws -> [String] {
    try FileManager.default.contentsOfDirectory(
      atPath: download.root.appending(path: "\(Self.revision).part").path
    ).sorted()
  }
}

/// Tells when a download is gone: it alone keeps what `hold` returned.
private struct Life {
  final class Hold: Sendable {
    private let end: AsyncStream<Void>.Continuation
    init(_ end: AsyncStream<Void>.Continuation) { self.end = end }
    deinit { end.finish() }
  }

  private let life: AsyncStream<Void>
  private let end: AsyncStream<Void>.Continuation

  init() { (life, end) = AsyncStream.makeStream() }

  func hold() -> Hold { Hold(end) }

  func isOver() async throws {
    try await withDeadline("the end of the download") { [life] in for await _ in life {} }
  }
}

/// The network a test says the iPhone is on.
private final class Network: @unchecked Sendable {
  private let lock = NSLock()
  private var path: NetworkPath
  private var listeners: [AsyncStream<NetworkPath>.Continuation] = []

  init(_ path: NetworkPath) { self.path = path }

  func changes() -> AsyncStream<NetworkPath> {
    let (stream, continuation) = AsyncStream.makeStream(of: NetworkPath.self)
    lock.withLock {
      listeners.append(continuation)
      continuation.yield(path)
    }
    return stream
  }

  func change(to path: NetworkPath) {
    lock.withLock {
      self.path = path
      for listener in listeners { listener.yield(path) }
    }
  }
}

/// Keeps what was asked for, to see the limits the download puts on it.
private final class Configurations: @unchecked Sendable {
  private let lock = NSLock()
  private var byName: [String: URLSessionConfiguration] = [:]

  func make(_ name: String) -> URLSessionConfiguration {
    let configuration = URLSessionConfiguration.ephemeral
    lock.withLock { byName[name] = configuration }
    return configuration
  }

  func made(_ name: String) -> URLSessionConfiguration? { lock.withLock { byName[name] } }
}

extension NetworkPath {
  fileprivate static let offline = NetworkPath(isOnline: false, usesWiFi: false)
  fileprivate static let cellular = NetworkPath(
    usesWiFi: false, usesCellular: true, isExpensive: true)
  fileprivate static let hotspot = NetworkPath(isExpensive: true)
  fileprivate static let lowDataWiFi = NetworkPath(isConstrained: true)
}

extension ModelDownload.State {
  fileprivate var isReady: Bool { if case .ready = self { true } else { false } }

  fileprivate var received: Int {
    if case .downloading(let bytes) = self { Int(bytes) } else { 0 }
  }

  fileprivate var wait: ModelDownload.Wait? {
    if case .waiting(let wait, _) = self { wait } else { nil }
  }
}

private struct TooLong: Error, CustomStringConvertible {
  let description: String
}

private func withDeadline(
  _ name: String, _ wait: @escaping @Sendable () async -> Void
) async throws {
  try await withThrowingTaskGroup(of: Void.self) { group in
    group.addTask { await wait() }
    group.addTask {
      try await Task.sleep(for: .seconds(30))  // deadline-fallback: a stuck test says where
      throw TooLong(description: "Never reached \(name)")
    }
    try await group.next()
    group.cancelAll()
  }
}

extension ModelDownload {
  /// Waits for the state itself, not for a time.
  @MainActor fileprivate func reaches(
    _ name: String, _ isThere: @escaping @Sendable (State) -> Bool
  ) async throws {
    let states = Observations { self.state }
    try await withDeadline(name) { for await state in states where isThere(state) { return } }
  }
}
