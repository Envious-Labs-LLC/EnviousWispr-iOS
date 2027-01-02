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
  private(set) var deliverableID: UUID?
  private(set) var isStaging = false
  private(set) var errorMessage: String?

  @ObservationIgnored private var activeStagingTask: Task<Void, Never>?
  @ObservationIgnored private var stagingToken = 0
  @ObservationIgnored private var activeStagingDirectories: Set<String> = []
  @ObservationIgnored private var activeInboxSourcePaths: Set<String> = []
  @ObservationIgnored private var hasSweptOnLaunch = false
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

  var isDeliverable: Bool {
    Self.canDeliver(
      pending: pending,
      firstRun: FirstRun.decided(),
      isRecording: AppDictation.shared.session.isRecording,
      isWriting: AppDictation.shared.session.isWriting
    )
  }

  static func canDeliver(
    pending: PendingImport?,
    firstRun: FirstRun,
    isRecording: Bool,
    isWriting: Bool
  ) -> Bool {
    IncomingAudioStaging.isReadyToDeliver(
      hasPending: pending != nil,
      isFirstRunFinished: firstRun == .finished,
      isRecording: isRecording,
      isWriting: isWriting
    )
  }

  func sweepOrphansOnLaunch() {
    guard !hasSweptOnLaunch else { return }
    hasSweptOnLaunch = true
    let tempBaseURL = tempBaseURL
    let inboxDirectory = inboxDirectory
    let excluded = excludedStagingDirectoryNames()
    let excludedInbox = activeInboxSourcePaths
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
    activeInboxSourcePaths.insert(canonicalSourcePath)
    isStaging = true

    let tempBaseURL = tempBaseURL
    let inboxDirectory = inboxDirectory

    activeStagingTask = Task { [weak self] in
      defer {
        self?.activeStagingDirectories.remove(directoryName)
        self?.activeInboxSourcePaths.remove(canonicalSourcePath)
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
        _ = self.deliverIfReady()
      } catch is CancellationError {
        return
      } catch {
        guard let self, self.stagingToken == token else { return }
        self.errorMessage = String(localized: "Could not open that file.")
      }
    }
  }

  @discardableResult
  func deliverIfReady(
    firstRun: FirstRun = FirstRun.decided(),
    isRecording: Bool = AppDictation.shared.session.isRecording,
    isWriting: Bool = AppDictation.shared.session.isWriting
  ) -> PendingImport? {
    guard
      Self.canDeliver(
        pending: pending,
        firstRun: firstRun,
        isRecording: isRecording,
        isWriting: isWriting
      ),
      let pending
    else {
      deliverableID = nil
      return nil
    }
    deliverableID = pending.id
    return pending
  }

  func consumePending(id: UUID) -> PendingImport? {
    guard let current = pending, current.id == id else { return nil }
    pending = nil
    deliverableID = nil
    return current
  }

  func clearPending() {
    if let current = pending {
      IncomingAudioStaging.removeStagingDirectory(current.cleanupURL)
    }
    pending = nil
    deliverableID = nil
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
}
