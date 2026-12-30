#if targetEnvironment(simulator)
  import CryptoKit
  import EnviousWisprCore
  import EnviousWisprDictation
  import EnviousWisprEG1
  import EnviousWisprModels
  import Foundation
  import Synchronization

  /// EG-1 for tests and pictures in the Simulator, as the launch arguments say:
  /// - `-modelServer <url>` fetches the real files from a server on this Mac.
  /// - `-standInModel YES` is a tiny model made here, with no network, run by a stand-in engine,
  ///   as the real one cannot read it. `-standInReset YES` removes what an earlier run downloaded
  ///   of it, and what it chose. `-standInFails YES` is a model that cannot be made ready, and
  ///   `-standInStops YES` one that a memory warning cuts off each time.
  /// - `-modelPath cellular|hotspot|lowData|offline` says which network the iPhone is on, which the
  ///   Simulator cannot.
  /// - `-modelFreeSpace <bytes>` says how much room there is.
  /// - `-modelHoldCheck YES` stays on "Checking the download".
  @MainActor enum SimulatorModel {
    static func download() -> ModelDownload {
      let asked = UserDefaults.standard
      var model = Model.eg1Micro
      var environment = ModelDownload.Environment()
      if asked.bool(forKey: "standInModel") {
        model = StandIn.model
        environment.sessionName += ".standIn"
        environment.configuration = StandIn.configuration
        if asked.bool(forKey: "standInReset") {
          try? FileManager.default.removeItem(at: model.root)
          // With what was chosen or put away, so that a test starts as a new iPhone does.
          PolishSettings(appGroup: appGroup)?.save(provider: nil, onDevice: nil)
          asked.removeObject(forKey: EG1SetupCard.dismissedKey)
        }
      } else if let server = server(asked) {
        model = Model(
          folder: model.folder, revision: model.revision, earlier: model.earlier, server: server,
          files: model.files, workingCopyBytes: model.workingCopyBytes, spareBytes: model.spareBytes
        )
      }
      if let name = asked.string(forKey: "modelPath") {
        let path = path(named: name)
        environment.network = {
          AsyncStream { $0.yield(path) }
        }
      }
      if let free = asked.string(forKey: "modelFreeSpace").flatMap(Int64.init) {
        environment.freeSpace = { free }
      }
      if asked.bool(forKey: "modelHoldCheck") {
        environment.beforeCheck = { try? await Task.sleep(for: .seconds(600)) }
      }
      let root = model == StandIn.model ? nil : model.home(sharedIn: appGroup)
      return ModelDownload(model: model, root: root, environment: environment)
    }

    static func engine() -> any EG1Running {
      let asked = UserDefaults.standard
      return StandInEngine(
        fails: asked.bool(forKey: "standInFails"), isCutOff: asked.bool(forKey: "standInStops"))
    }

    /// Kept, so that a launch iOS makes by itself asks the same server.
    private static func server(_ asked: UserDefaults) -> URL? {
      if let server = asked.string(forKey: "modelServer") {
        asked.set(server, forKey: "modelServerKept")
      }
      return asked.string(forKey: "modelServerKept").flatMap(URL.init(string:))
    }

    private static func path(named name: String) -> NetworkPath {
      switch name {
      case "cellular": NetworkPath(usesWiFi: false, usesCellular: true, isExpensive: true)
      case "hotspot": NetworkPath(isExpensive: true)
      case "lowData": NetworkPath(isConstrained: true)
      default: NetworkPath(isOnline: false, usesWiFi: false)
      }
    }
  }

  /// Takes a second to make its model ready, and marks what it polished. It knows one model.
  private final class StandInEngine: EG1Running {
    private struct State {
      var folder: URL?
      var isPrepared = false
      var hasFailed = false
    }
    private let state = Mutex(State())
    private let fails: Bool
    private let isCutOff: Bool

    init(fails: Bool, isCutOff: Bool) {
      self.fails = fails
      self.isCutOff = isCutOff
    }

    var condition: EG1Condition {
      state.withLock {
        $0.folder == nil
          ? .missing : $0.hasFailed ? .failed : $0.isPrepared ? .ready : .unprepared
      }
    }
    var isReady: Bool { condition == .ready }

    func condition(of model: URL) -> EG1Condition {
      state.withLock(\.folder) == model ? condition : .unprepared
    }

    func use(modelAt folder: URL?) {
      state.withLock {
        if $0.folder != folder { $0 = State(folder: folder) }
      }
    }

    func prepare(modelAt folder: URL) async -> Bool {
      try? await Task.sleep(for: .seconds(1))
      guard !isCutOff else { return false }
      state.withLock {
        if $0.folder != nil {
          $0 = State(folder: folder, isPrepared: !fails, hasFailed: fails)
        }
      }
      return isReady
    }

    func forgetFailure(of model: URL) { state.withLock { $0.hasFailed = false } }
    func stop() {}
    func release() async { use(modelAt: nil) }

    func polish(_ text: String, locale: Locale) async -> CloudPolishResult {
      guard isReady else {
        return CloudPolishResult(text: text, didPolish: false, fallbackReason: .modelUnavailable)
      }
      return CloudPolishResult(text: "EG-1 heard: \(text)", didPolish: true)
    }
  }

  /// A model of a few megabytes, served from inside the app.
  private enum StandIn {
    static let sizes = [
      "config.json": 254, "llm_config.json": 4138, "llm.mnn": 60_000,
      "llm.mnn.weight": 2_800_000, "tokenizer.mtok": 140_000,
    ]

    static func contents(of name: String) -> Data {
      Data(repeating: UInt8(name.count), count: sizes[name] ?? 0)
    }

    static var model: Model {
      Model(
        folder: "eg1-micro-stand-in", revision: "stand-in-1",
        server: URL(string: "https://stand-in.invalid/eg1")!,
        files: sizes.keys.sorted().map { name in
          let data = contents(of: name)
          return Model.File(
            name: name, bytes: Int64(data.count),
            sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
        },
        workingCopyBytes: 3_000_000, spareBytes: 1_000_000)
    }

    @Sendable static func configuration(_ name: String) -> URLSessionConfiguration {
      let configuration = URLSessionConfiguration.ephemeral
      configuration.protocolClasses = [Server.self]
      return configuration
    }

    final class Server: URLProtocol {
      override class func canInit(with request: URLRequest) -> Bool { true }
      override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
      override func stopLoading() {}

      override func startLoading() {
        guard let url = request.url else { return }
        let data = StandIn.contents(of: url.lastPathComponent)
        let response = HTTPURLResponse(
          url: url, statusCode: 200, httpVersion: "HTTP/1.1",
          headerFields: ["Content-Length": String(data.count)])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
      }
    }
  }
#endif
