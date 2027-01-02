import Foundation

/// Stages incoming local audio or video URLs into isolated temporary folders off the main actor
/// and cleans up `Documents/Inbox` and orphaned staging directories.
public enum IncomingAudioStaging {
  public static let folderPrefix = "ew-open-"

  public struct StagedImport: Equatable, Sendable {
    public let id: UUID
    public let fileURL: URL
    public let stagingDirectoryURL: URL
    public let inboxSourceURL: URL?

    public init(
      id: UUID,
      fileURL: URL,
      stagingDirectoryURL: URL,
      inboxSourceURL: URL? = nil
    ) {
      self.id = id
      self.fileURL = fileURL
      self.stagingDirectoryURL = stagingDirectoryURL
      self.inboxSourceURL = inboxSourceURL
    }
  }

  public enum StageError: Error, Equatable, Sendable {
    case notAFileURL
    case unreadable
    case copyFailed
  }

  public static func defaultInboxDirectory() -> URL? {
    FileManager.default
      .urls(for: .documentDirectory, in: .userDomainMask)
      .first?
      .appending(path: "Inbox", directoryHint: .isDirectory)
  }

  public static func stagingDirectoryName(for id: UUID) -> String {
    "\(folderPrefix)\(id.uuidString)"
  }

  public static func sanitizedFilename(for url: URL) -> String {
    let rawComponent = url.lastPathComponent
    if rawComponent.isEmpty || rawComponent == "/" || rawComponent == "." || rawComponent == ".." {
      return "Recording"
    }
    let raw =
      rawComponent
      .replacingOccurrences(of: "/", with: "-")
      .replacingOccurrences(of: ":", with: "-")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if raw.isEmpty || raw == "." || raw == ".." {
      return "Recording"
    }
    if raw.hasPrefix(".") {
      return "Recording\(raw)"
    }
    return raw
  }

  public static func isInsideInbox(_ url: URL, inboxDirectory: URL?) -> Bool {
    guard url.isFileURL, let inboxDirectory, inboxDirectory.isFileURL else {
      return false
    }
    let canonicalURL = url.resolvingSymlinksInPath().standardizedFileURL
    let canonicalInbox = inboxDirectory.resolvingSymlinksInPath().standardizedFileURL
    var inboxPath = canonicalInbox.path(percentEncoded: false)
    if !inboxPath.hasSuffix("/") {
      inboxPath += "/"
    }
    let targetPath = canonicalURL.path(percentEncoded: false)
    return targetPath.count > inboxPath.count && targetPath.hasPrefix(inboxPath)
  }

  public static func isReadyToDeliver(
    hasPending: Bool,
    isRecording: Bool,
    isWriting: Bool
  ) -> Bool {
    hasPending && !isRecording && !isWriting
  }

  /// Copies `sourceURL` off the main actor into `tempBaseURL/ew-open-<id>/<filename>` while
  /// holding any security-scoped access for the full copy lifetime. Records `inboxSourceURL` when
  /// verified inside `inboxDirectory` so the caller can remove it only after committing the import.
  @concurrent public static func stageCopy(
    from sourceURL: URL,
    id: UUID = UUID(),
    tempBaseURL: URL = FileManager.default.temporaryDirectory,
    inboxDirectory: URL? = defaultInboxDirectory()
  ) async throws -> StagedImport {
    guard sourceURL.isFileURL else {
      throw StageError.notAFileURL
    }

    let didAccess = sourceURL.startAccessingSecurityScopedResource()
    defer {
      if didAccess {
        sourceURL.stopAccessingSecurityScopedResource()
      }
    }

    try Task.checkCancellation()

    let fileManager = FileManager.default
    let sourcePath = sourceURL.path(percentEncoded: false)
    let resourceValues = try? sourceURL.resourceValues(forKeys: [
      .isRegularFileKey,
      .isDirectoryKey,
      .isSymbolicLinkKey,
    ])
    guard
      resourceValues?.isSymbolicLink != true,
      resourceValues?.isDirectory != true,
      resourceValues?.isRegularFile == true,
      fileManager.isReadableFile(atPath: sourcePath)
    else {
      throw StageError.unreadable
    }

    let directoryName = stagingDirectoryName(for: id)
    let stagingDirectoryURL = tempBaseURL.appending(
      path: directoryName, directoryHint: .isDirectory)
    let destinationURL = stagingDirectoryURL.appending(path: sanitizedFilename(for: sourceURL))

    do {
      try fileManager.createDirectory(at: stagingDirectoryURL, withIntermediateDirectories: true)
      try Task.checkCancellation()
      try fileManager.copyItem(at: sourceURL, to: destinationURL)
      try Task.checkCancellation()
    } catch is CancellationError {
      try? fileManager.removeItem(at: stagingDirectoryURL)
      throw CancellationError()
    } catch {
      try? fileManager.removeItem(at: stagingDirectoryURL)
      throw StageError.copyFailed
    }

    guard fileManager.fileExists(atPath: destinationURL.path(percentEncoded: false)) else {
      try? fileManager.removeItem(at: stagingDirectoryURL)
      throw StageError.copyFailed
    }

    let inboxSourceURL = isInsideInbox(sourceURL, inboxDirectory: inboxDirectory) ? sourceURL : nil

    return StagedImport(
      id: id,
      fileURL: destinationURL,
      stagingDirectoryURL: stagingDirectoryURL,
      inboxSourceURL: inboxSourceURL
    )
  }

  public static func removeInboxSourceIfNeeded(
    _ sourceURL: URL?,
    inboxDirectory: URL? = defaultInboxDirectory()
  ) {
    guard let sourceURL, isInsideInbox(sourceURL, inboxDirectory: inboxDirectory) else { return }
    try? FileManager.default.removeItem(at: sourceURL)
  }

  public static func removeStagingDirectory(_ directoryURL: URL) {
    guard directoryURL.isFileURL,
      directoryURL.lastPathComponent.hasPrefix(folderPrefix)
    else { return }
    try? FileManager.default.removeItem(at: directoryURL)
  }

  /// Removes orphaned `ew-open-*` staging folders in `tempBaseURL` and stale files in
  /// `inboxDirectory` left behind by earlier app launches.
  @concurrent public static func sweepOrphans(
    tempBaseURL: URL = FileManager.default.temporaryDirectory,
    inboxDirectory: URL? = defaultInboxDirectory(),
    excludingStagingDirectoryNames: Set<String> = [],
    excludingInboxPaths: Set<String> = [],
    tempModifiedBefore: Date? = nil,
    staleInboxAge: TimeInterval = 3_600,
    now: Date = .now
  ) async {
    let fileManager = FileManager.default

    if let tempItems = try? fileManager.contentsOfDirectory(
      at: tempBaseURL,
      includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
      options: []
    ) {
      for item in tempItems {
        let name = item.lastPathComponent
        guard name.hasPrefix(folderPrefix), !excludingStagingDirectoryNames.contains(name) else {
          continue
        }
        if let tempModifiedBefore {
          guard let itemDate = modificationOrCreationDate(of: item), itemDate <= tempModifiedBefore
          else {
            continue
          }
        }
        try? fileManager.removeItem(at: item)
      }
    }

    if let inboxDirectory,
      let inboxItems = try? fileManager.contentsOfDirectory(
        at: inboxDirectory,
        includingPropertiesForKeys: [
          .isDirectoryKey,
          .addedToDirectoryDateKey,
          .contentModificationDateKey,
          .creationDateKey,
        ],
        options: []
      )
    {
      let cutoff = now.addingTimeInterval(-max(0, staleInboxAge))
      for item in inboxItems {
        let canonicalItemPath = item.resolvingSymlinksInPath().standardizedFileURL.path(
          percentEncoded: false)
        if excludingInboxPaths.contains(canonicalItemPath) {
          continue
        }
        let values = try? item.resourceValues(forKeys: [
          .isDirectoryKey,
          .addedToDirectoryDateKey,
          .contentModificationDateKey,
          .creationDateKey,
        ])
        if values?.isDirectory == true {
          continue
        }
        guard let itemDate = inboxAgeDate(from: values), itemDate <= cutoff else {
          continue
        }
        try? fileManager.removeItem(at: item)
      }
    }
  }

  public static func inboxAgeDate(of url: URL) -> Date? {
    let values = try? url.resourceValues(forKeys: [
      .addedToDirectoryDateKey,
      .contentModificationDateKey,
      .creationDateKey,
    ])
    return inboxAgeDate(from: values)
  }

  private static func inboxAgeDate(from values: URLResourceValues?) -> Date? {
    values?.addedToDirectoryDate ?? values?.contentModificationDate ?? values?.creationDate
  }

  private static func modificationOrCreationDate(of url: URL) -> Date? {
    let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
    return values?.contentModificationDate ?? values?.creationDate
  }
}
