import EnviousWisprCore
import Foundation
import Observation

struct PendingImport: Equatable, Sendable {
  let id: UUID
  let url: URL

  var cleanupURL: URL {
    url.deletingLastPathComponent()
  }
}

@MainActor @Observable final class IncomingAudioFile {
  static let shared = IncomingAudioFile()

  private(set) var pending: PendingImport?
  private(set) var isStaging = false
  private(set) var errorMessage: String?

  @ObservationIgnored private var activeStagingTask: Task<Void, Never>?
  @ObservationIgnored private var stagingToken = 0
  @ObservationIgnored private var activeStagingDirectories: Set<String> = []
  @ObservationIgnored private var activeInboxSourcePaths: [UUID: String] = [:]
  @ObservationIgnored private var hasSweptOnLaunch = false
  #if targetEnvironment(simulator)
    @ObservationIgnored private var hasTriggeredSimulatorOpen = false
  #endif
  @ObservationIgnored private let launchDate: Date
  @ObservationIgnored private let tempBaseURL: URL
  @ObservationIgnored private let inboxDirectory: URL?

  init(
    launchDate: Date = .now,
    tempBaseURL: URL = FileManager.default.temporaryDirectory,
    inboxDirectory: URL? = IncomingAudioStaging.defaultInboxDirectory()
  ) {
    self.launchDate = launchDate
    self.tempBaseURL = tempBaseURL
    self.inboxDirectory = inboxDirectory
  }

  var deliverableID: UUID? {
    guard
      let pending,
      IncomingAudioStaging.isReadyToDeliver(
        hasPending: true,
        isRecording: AppDictation.shared.session.isRecording,
        isWriting: AppDictation.shared.session.isWriting
      )
    else { return nil }
    return pending.id
  }

  func sweepOrphansOnLaunch() {
    guard !hasSweptOnLaunch else { return }
    hasSweptOnLaunch = true
    let tempBaseURL = tempBaseURL
    let inboxDirectory = inboxDirectory
    let excluded = excludedStagingDirectoryNames()
    let excludedInbox = Set(activeInboxSourcePaths.values)
    let tempCutoff = launchDate.addingTimeInterval(-1)
    Task.detached(priority: .utility) {
      await IncomingAudioStaging.sweepOrphans(
        tempBaseURL: tempBaseURL,
        inboxDirectory: inboxDirectory,
        excludingStagingDirectoryNames: excluded,
        excludingInboxPaths: excludedInbox,
        tempModifiedBefore: tempCutoff
      )
    }
  }

  func handle(_ url: URL) {
    guard url.isFileURL else {
      errorMessage = String(localized: "Could not open that file.")
      return
    }
    errorMessage = nil
    activeStagingTask?.cancel()
    stagingToken &+= 1
    let token = stagingToken
    let importID = UUID()
    let directoryName = IncomingAudioStaging.stagingDirectoryName(for: importID)
    let canonicalSourcePath = url.resolvingSymlinksInPath().standardizedFileURL.path(
      percentEncoded: false)
    activeStagingDirectories.insert(directoryName)
    activeInboxSourcePaths[importID] = canonicalSourcePath
    isStaging = true

    let tempBaseURL = tempBaseURL
    let inboxDirectory = inboxDirectory

    activeStagingTask = Task { [weak self] in
      defer {
        self?.activeStagingDirectories.remove(directoryName)
        self?.activeInboxSourcePaths.removeValue(forKey: importID)
        if self?.stagingToken == token {
          self?.isStaging = false
        }
      }
      do {
        let staged = try await IncomingAudioStaging.stageCopy(
          from: url,
          id: importID,
          tempBaseURL: tempBaseURL,
          inboxDirectory: inboxDirectory
        )
        guard !Task.isCancelled, let self, self.stagingToken == token else {
          IncomingAudioStaging.removeStagingDirectory(staged.stagingDirectoryURL)
          return
        }
        self.replacePending(with: PendingImport(id: staged.id, url: staged.fileURL))
      } catch is CancellationError {
        return
      } catch {
        guard let self, self.stagingToken == token else { return }
        self.errorMessage = String(localized: "Could not open that file.")
      }
    }
  }

  func consumePending(id: UUID) -> PendingImport? {
    guard let current = pending, current.id == id else { return nil }
    pending = nil
    return current
  }

  func clearPending() {
    if let current = pending {
      IncomingAudioStaging.removeStagingDirectory(current.cleanupURL)
    }
    pending = nil
  }

  func clearError() {
    errorMessage = nil
  }

  private func replacePending(with next: PendingImport) {
    if let previous = pending, previous.cleanupURL != next.cleanupURL {
      IncomingAudioStaging.removeStagingDirectory(previous.cleanupURL)
    }
    pending = next
  }

  private func excludedStagingDirectoryNames() -> Set<String> {
    var excluded = activeStagingDirectories
    if let pending {
      excluded.insert(pending.cleanupURL.lastPathComponent)
    }
    return excluded
  }

  #if targetEnvironment(simulator)
    func triggerSimulatorOpenAudioIfRequested(requireActiveRecording: Bool = false) {
      guard !hasTriggeredSimulatorOpen else { return }
      let defaults = UserDefaults.standard
      let deferUntilRecording = defaults.bool(forKey: "simulatorDeferOpenAudioUntilRecording")
      guard deferUntilRecording == requireActiveRecording else { return }
      guard
        let mode = defaults.string(forKey: "simulatorOpenAudioFile")?
          .trimmingCharacters(in: .whitespacesAndNewlines),
        !mode.isEmpty
      else { return }
      hasTriggeredSimulatorOpen = true

      switch mode {
      case "invalid-url":
        if let url = URL(string: "https://example.com/not-a-file.m4a") {
          handle(url)
        }
      case "corrupt":
        guard let inbox = inboxDirectory ?? IncomingAudioStaging.defaultInboxDirectory() else {
          return
        }
        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let corruptURL = inbox.appending(path: "corrupt.m4a")
        try? Data("not an audio file".utf8).write(to: corruptURL)
        handle(corruptURL)
      case "sample":
        guard let inbox = inboxDirectory ?? IncomingAudioStaging.defaultInboxDirectory() else {
          return
        }
        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let sampleURL = inbox.appending(path: "sample-recording.wav")
        if let wav = Self.makeSimulatorSampleWAV(durationSeconds: 2.0) {
          try? wav.write(to: sampleURL)
          handle(sampleURL)
        }
      default:
        handle(URL(fileURLWithPath: mode))
      }
    }

    private static func makeSimulatorSampleWAV(durationSeconds: Double) -> Data? {
      let sampleRate = 16_000.0
      let frameCount = max(1, Int((sampleRate * durationSeconds).rounded()))
      var pcm = Data(capacity: frameCount * MemoryLayout<Int16>.size)
      for frame in 0..<frameCount {
        let wave = sin(2.0 * Double.pi * 220.0 * Double(frame) / sampleRate) * 0.25
        var sample = Int16(max(-32_767, min(32_767, Int((wave * 32_767.0).rounded())))).littleEndian
        withUnsafeBytes(of: &sample) { pcm.append(contentsOf: $0) }
      }
      return SavedAudioWAV.wavData(from: pcm)
    }
  #endif
}
