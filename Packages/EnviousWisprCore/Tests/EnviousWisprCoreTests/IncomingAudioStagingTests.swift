import Foundation
import Testing

@testable import EnviousWisprCore

@Suite(.serialized)
struct IncomingAudioStagingTests {
  private func makeTempRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "ew-staging-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  @Test func rejectsNonFileURL() async throws {
    let root = try makeTempRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let remoteURL = try #require(URL(string: "https://example.com/memo.m4a"))
    do {
      _ = try await IncomingAudioStaging.stageCopy(
        from: remoteURL,
        tempBaseURL: root,
        inboxDirectory: nil
      )
      Issue.record("Expected StageError.notAFileURL")
    } catch let error as IncomingAudioStaging.StageError {
      #expect(error == .notAFileURL)
    }
  }

  @Test func rejectsMissingFileAndDirectory() async throws {
    let root = try makeTempRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let missing = root.appending(path: "missing.m4a")
    do {
      _ = try await IncomingAudioStaging.stageCopy(
        from: missing,
        tempBaseURL: root,
        inboxDirectory: nil
      )
      Issue.record("Expected StageError.unreadable for missing file")
    } catch let error as IncomingAudioStaging.StageError {
      #expect(error == .unreadable)
    }

    let folder = root.appending(path: "Folder", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    do {
      _ = try await IncomingAudioStaging.stageCopy(
        from: folder,
        tempBaseURL: root,
        inboxDirectory: nil
      )
      Issue.record("Expected StageError.unreadable for directory")
    } catch let error as IncomingAudioStaging.StageError {
      #expect(error == .unreadable)
    }
  }

  @Test func stagesExternalFileWithoutDeletingOriginal() async throws {
    let root = try makeTempRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let externalDir = root.appending(path: "External", directoryHint: .isDirectory)
    let inboxDir = root.appending(path: "Documents/Inbox", directoryHint: .isDirectory)
    let tempDir = root.appending(path: "tmp", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: inboxDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

    let source = externalDir.appending(path: "Voice Memo.m4a")
    let payload = Data("audio-bytes".utf8)
    try payload.write(to: source)

    let id = UUID()
    let staged = try await IncomingAudioStaging.stageCopy(
      from: source,
      id: id,
      tempBaseURL: tempDir,
      inboxDirectory: inboxDir
    )

    #expect(staged.id == id)
    #expect(staged.stagingDirectoryURL.lastPathComponent == "ew-open-\(id.uuidString)")
    #expect(staged.fileURL.lastPathComponent == "Voice Memo.m4a")
    #expect(try Data(contentsOf: staged.fileURL) == payload)
    #expect(FileManager.default.fileExists(atPath: source.path(percentEncoded: false)))
  }

  @Test func stagesInboxFileAndRemovesInboxSource() async throws {
    let root = try makeTempRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let inboxDir = root.appending(path: "Documents/Inbox", directoryHint: .isDirectory)
    let tempDir = root.appending(path: "tmp", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: inboxDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

    let source = inboxDir.appending(path: "meeting.wav")
    let payload = Data("wav-bytes".utf8)
    try payload.write(to: source)

    let staged = try await IncomingAudioStaging.stageCopy(
      from: source,
      tempBaseURL: tempDir,
      inboxDirectory: inboxDir
    )

    #expect(try Data(contentsOf: staged.fileURL) == payload)
    #expect(!FileManager.default.fileExists(atPath: source.path(percentEncoded: false)))
  }

  @Test func inboxContainmentRejectsLookalikesAndEscapingSymlinks() throws {
    let root = try makeTempRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let docs = root.appending(path: "Documents", directoryHint: .isDirectory)
    let inboxDir = docs.appending(path: "Inbox", directoryHint: .isDirectory)
    let lookalikeDir = docs.appending(path: "InboxEvil", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: inboxDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: lookalikeDir, withIntermediateDirectories: true)

    let validFile = inboxDir.appending(path: "clip.mp3")
    try Data("a".utf8).write(to: validFile)
    #expect(IncomingAudioStaging.isInsideInbox(validFile, inboxDirectory: inboxDir))

    let lookalikeFile = lookalikeDir.appending(path: "clip.mp3")
    try Data("b".utf8).write(to: lookalikeFile)
    #expect(!IncomingAudioStaging.isInsideInbox(lookalikeFile, inboxDirectory: inboxDir))
    #expect(!IncomingAudioStaging.isInsideInbox(inboxDir, inboxDirectory: inboxDir))

    let symlinkInInbox = inboxDir.appending(path: "escape.mp3")
    try FileManager.default.createSymbolicLink(
      at: symlinkInInbox, withDestinationURL: lookalikeFile)
    #expect(!IncomingAudioStaging.isInsideInbox(symlinkInInbox, inboxDirectory: inboxDir))
  }

  @Test func sanitizesFilenamesSafely() {
    #expect(
      IncomingAudioStaging.sanitizedFilename(for: URL(fileURLWithPath: "/tmp/Hello.m4a"))
        == "Hello.m4a"
    )
    #expect(
      IncomingAudioStaging.sanitizedFilename(for: URL(fileURLWithPath: "/tmp/.m4a"))
        == "Recording.m4a"
    )
    #expect(
      IncomingAudioStaging.sanitizedFilename(for: URL(fileURLWithPath: "/tmp/")) == "tmp"
    )
    #expect(
      IncomingAudioStaging.sanitizedFilename(for: URL(fileURLWithPath: "/")) == "Recording"
    )
  }

  @Test func sweepsOrphanTempAndStaleInboxOnly() async throws {
    let root = try makeTempRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let tempDir = root.appending(path: "tmp", directoryHint: .isDirectory)
    let inboxDir = root.appending(path: "Documents/Inbox", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: inboxDir, withIntermediateDirectories: true)

    let now = Date()
    let oldDate = now.addingTimeInterval(-7_200)
    let recentDate = now.addingTimeInterval(-10)

    let orphanDir = tempDir.appending(
      path: "ew-open-\(UUID().uuidString)", directoryHint: .isDirectory)
    let excludedDir = tempDir.appending(
      path: "ew-open-\(UUID().uuidString)", directoryHint: .isDirectory)
    let freshLaunchDir = tempDir.appending(
      path: "ew-open-\(UUID().uuidString)", directoryHint: .isDirectory)
    let unrelatedDir = tempDir.appending(path: "ew-fixture-123", directoryHint: .isDirectory)
    for dir in [orphanDir, excludedDir, freshLaunchDir, unrelatedDir] {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    try FileManager.default.setAttributes(
      [.modificationDate: oldDate], ofItemAtPath: orphanDir.path(percentEncoded: false))
    try FileManager.default.setAttributes(
      [.modificationDate: oldDate], ofItemAtPath: excludedDir.path(percentEncoded: false))
    try FileManager.default.setAttributes(
      [.modificationDate: recentDate], ofItemAtPath: freshLaunchDir.path(percentEncoded: false))

    let staleInboxFile = inboxDir.appending(path: "stale.m4a")
    let freshInboxFile = inboxDir.appending(path: "fresh.m4a")
    try Data("old".utf8).write(to: staleInboxFile)
    try Data("new".utf8).write(to: freshInboxFile)
    try FileManager.default.setAttributes(
      [.modificationDate: oldDate], ofItemAtPath: staleInboxFile.path(percentEncoded: false))
    try FileManager.default.setAttributes(
      [.modificationDate: recentDate], ofItemAtPath: freshInboxFile.path(percentEncoded: false))

    await IncomingAudioStaging.sweepOrphans(
      tempBaseURL: tempDir,
      inboxDirectory: inboxDir,
      excludingStagingDirectoryNames: [excludedDir.lastPathComponent],
      tempModifiedBefore: now.addingTimeInterval(-60),
      staleInboxAge: 3_600,
      now: now
    )

    #expect(!FileManager.default.fileExists(atPath: orphanDir.path(percentEncoded: false)))
    #expect(FileManager.default.fileExists(atPath: excludedDir.path(percentEncoded: false)))
    #expect(FileManager.default.fileExists(atPath: freshLaunchDir.path(percentEncoded: false)))
    #expect(FileManager.default.fileExists(atPath: unrelatedDir.path(percentEncoded: false)))
    #expect(!FileManager.default.fileExists(atPath: staleInboxFile.path(percentEncoded: false)))
    #expect(FileManager.default.fileExists(atPath: freshInboxFile.path(percentEncoded: false)))
  }

  @Test func removeStagingDirectoryOnlyDeletesPrefixedDirectories() throws {
    let root = try makeTempRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let stageDir = root.appending(path: "ew-open-\(UUID().uuidString)", directoryHint: .isDirectory)
    let otherDir = root.appending(path: "keep-me", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: otherDir, withIntermediateDirectories: true)

    IncomingAudioStaging.removeStagingDirectory(stageDir)
    IncomingAudioStaging.removeStagingDirectory(otherDir)

    #expect(!FileManager.default.fileExists(atPath: stageDir.path(percentEncoded: false)))
    #expect(FileManager.default.fileExists(atPath: otherDir.path(percentEncoded: false)))
  }

  @Test func deliveryReadinessRequiresFinishedFirstRunAndIdleSession() {
    #expect(
      IncomingAudioStaging.isReadyToDeliver(
        hasPending: true,
        isFirstRunFinished: true,
        isRecording: false,
        isWriting: false
      )
    )
    #expect(
      !IncomingAudioStaging.isReadyToDeliver(
        hasPending: false,
        isFirstRunFinished: true,
        isRecording: false,
        isWriting: false
      )
    )
    #expect(
      !IncomingAudioStaging.isReadyToDeliver(
        hasPending: true,
        isFirstRunFinished: false,
        isRecording: false,
        isWriting: false
      )
    )
    #expect(
      !IncomingAudioStaging.isReadyToDeliver(
        hasPending: true,
        isFirstRunFinished: true,
        isRecording: true,
        isWriting: false
      )
    )
    #expect(
      !IncomingAudioStaging.isReadyToDeliver(
        hasPending: true,
        isFirstRunFinished: true,
        isRecording: false,
        isWriting: true
      )
    )
  }
}
