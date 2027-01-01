import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("CustomDictionaryStore")
struct CustomDictionaryStoreTests {
  private func expectDictionaryError(
    _ expected: CustomDictionaryError,
    sourceLocation: SourceLocation = #_sourceLocation,
    operation: () throws -> Void
  ) {
    do {
      try operation()
      Issue.record(
        "Expected CustomDictionaryError.\(expected), but operation succeeded",
        sourceLocation: sourceLocation
      )
    } catch let actual as CustomDictionaryError {
      #expect(actual == expected, sourceLocation: sourceLocation)
    } catch {
      Issue.record(
        "Expected CustomDictionaryError.\(expected), got \(error)",
        sourceLocation: sourceLocation
      )
    }
  }

  @Test("init and lock-free reads never create directories, lock files, or files when missing")
  func lockFreeReadsCreateNothingWhenMissing() throws {
    try withTemporaryStoreDirectory { tempRoot in
      let nestedDir = tempRoot.appendingPathComponent("MissingParent/Dictionary", isDirectory: true)
      let fileURL = nestedDir.appendingPathComponent("custom-words.json")
      let store = CustomDictionaryStore(fileURL: fileURL)

      #expect(FileManager.default.fileExists(atPath: nestedDir.path) == false)
      let missingRecords = try store.readRecords()
      #expect(missingRecords.isEmpty)
      let missingEntries = try store.readCleanupEntries()
      #expect(missingEntries.isEmpty)
      #expect(FileManager.default.fileExists(atPath: nestedDir.path) == false)
      #expect(FileManager.default.fileExists(atPath: fileURL.path) == false)

      let rootBasedStore = CustomDictionaryStore(rootURL: nestedDir)
      let rootRecords = try rootBasedStore.readRecords()
      #expect(rootRecords.isEmpty)
      #expect(FileManager.default.fileExists(atPath: nestedDir.path) == false)

      #expect(CustomDictionaryStore(appGroup: "") == nil)
    }
  }

  @Test("Lock-free reads succeed immediately even while companion .lock is held")
  func lockFreeReadsSucceedWhileCompanionLockIsHeld() throws {
    try withTemporaryStoreDirectory { rootURL in
      let fileURL = rootURL.appendingPathComponent("custom-words.json")
      let store = CustomDictionaryStore(fileURL: fileURL, lockTimeout: 0.05)

      let added = try store.add(word: "EnviousWispr", aliases: ["envious wispr"])
      let lockURL = fileURL.appendingPathExtension("lock")

      let fd = lockURL.path.withCString { path in
        Foundation.open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
      }
      try #require(fd >= 0)
      defer { close(fd) }

      try #require(flock(fd, LOCK_EX) == 0)
      var unlocked = false
      defer {
        if !unlocked {
          _ = flock(fd, LOCK_UN)
        }
      }

      // Keyboard read path must never acquire flock or fail with .busy.
      let records = try store.readRecords()
      let entries = try store.readCleanupEntries()
      #expect(records == [added])
      #expect(entries == [added.cleanupEntry])

      // Mutating path under the same held lock must still respect lockTimeout and throw .busy.
      expectDictionaryError(.busy) {
        _ = try store.add(word: "Blocked")
      }

      #expect(flock(fd, LOCK_UN) == 0)
      unlocked = true
    }
  }

  @Test(
    "CRUD lifecycle normalizes aliases, enforces case-insensitive uniqueness, and sorts deterministically"
  )
  func crudNormalizationUniquenessAndDeterministicSort() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let store = CustomDictionaryStore(rootURL: rootURL, now: { clock.now })

      expectDictionaryError(.emptyWord) {
        _ = try store.add(word: "   \n\t  ")
      }

      // Alias normalization: trims, drops empty, drops canonical-equal aliases, deduplicates case-insensitively.
      let swiftUI = try store.add(
        word: "  SwiftUI  ",
        aliases: ["  ", "swiftui", "SWIFTUI", "swift ui", "Swift UI", "ui framework"],
        caseSensitive: false
      )
      #expect(swiftUI.word == "SwiftUI")
      #expect(swiftUI.aliases == ["swift ui", "ui framework"])
      #expect(swiftUI.caseSensitive == false)
      #expect(swiftUI.createdAt == clock.now)
      #expect(swiftUI.updatedAt == clock.now)
      #expect(
        swiftUI.cleanupEntry
          == CustomWordEntry(
            word: "SwiftUI",
            aliases: ["swift ui", "ui framework"],
            caseSensitive: false
          )
      )

      // Duplicate case-insensitive add throws .duplicateWord.
      expectDictionaryError(.duplicateWord("SwiftUI")) {
        _ = try store.add(word: "  swiftui  ", aliases: ["ignored"])
      }

      clock.advance(by: 5)
      let alpha = try store.add(word: "alpha", aliases: ["a1"])
      clock.advance(by: 5)
      let zeta = try store.add(word: "Zeta", aliases: ["z1"])

      // Upsert existing case-insensitive match preserves id & createdAt and updates fields.
      clock.advance(by: 10)
      let upsertedAlpha = try store.upsert(
        word: "Alpha",
        aliases: ["alpha", "A One", "a one", ""],
        caseSensitive: true
      )
      #expect(upsertedAlpha.id == alpha.id)
      #expect(upsertedAlpha.createdAt == alpha.createdAt)
      #expect(upsertedAlpha.updatedAt == clock.now)
      #expect(upsertedAlpha.word == "Alpha")
      #expect(upsertedAlpha.aliases == ["A One"])
      #expect(upsertedAlpha.caseSensitive == true)

      // Upsert new word inserts cleanly.
      clock.advance(by: 5)
      let beta = try store.upsert(word: "beta")
      #expect(beta.word == "beta")

      // Update missing ID throws .wordNotFound.
      let missingID = UUID()
      expectDictionaryError(.wordNotFound(missingID)) {
        _ = try store.update(id: missingID, word: "Missing")
      }

      // Renaming to collide with another record throws .duplicateWord.
      expectDictionaryError(.duplicateWord("Zeta")) {
        _ = try store.update(id: beta.id, word: "zeta")
      }

      // Renaming same ID to its own different casing succeeds and preserves id & createdAt.
      clock.advance(by: 5)
      let renamedBeta = try store.update(
        id: beta.id,
        word: "Beta",
        aliases: ["b-alias"],
        caseSensitive: true
      )
      #expect(renamedBeta.id == beta.id)
      #expect(renamedBeta.createdAt == beta.createdAt)
      #expect(renamedBeta.updatedAt == clock.now)
      #expect(renamedBeta.word == "Beta")
      #expect(renamedBeta.aliases == ["b-alias"])

      // Empty word in update throws .emptyWord without altering record.
      expectDictionaryError(.emptyWord) {
        _ = try store.update(id: beta.id, word: " ")
      }

      // Deterministic sort order: Alpha, Beta, SwiftUI, Zeta.
      let sortedWords = try store.readRecords().map(\.word)
      #expect(sortedWords == ["Alpha", "Beta", "SwiftUI", "Zeta"])

      // remove returns true when found, false when absent.
      #expect(try store.remove(id: alpha.id) == true)
      #expect(try store.remove(id: alpha.id) == false)
      #expect(try store.readRecords().map(\.word) == ["Beta", "SwiftUI", "Zeta"])
      #expect(zeta.word == "Zeta")
    }
  }

  @Test("Strictness persists through add, upsert, update, cleanupEntry, and legacy JSON decode")
  func strictnessPersistenceAndBackwardCompatibility() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let fileURL = rootURL.appendingPathComponent("custom-words.json")
      let store = CustomDictionaryStore(fileURL: fileURL, now: { clock.now })

      let legacyJSON = Data(
        """
        {
          "schemaVersion": 1,
          "words": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "word": "LegacyWord",
              "aliases": ["legasy word"],
              "caseSensitive": false,
              "createdAt": 0,
              "updatedAt": 0
            }
          ]
        }
        """.utf8
      )
      try legacyJSON.write(to: fileURL, options: .atomic)

      let decodedLegacy = try store.readRecords()
      #expect(decodedLegacy.count == 1)
      let legacyRecord = try #require(decodedLegacy.first)
      #expect(legacyRecord.strictness == nil)
      #expect(legacyRecord.cleanupEntry.minSimilarityOverride == nil)

      let loose = try store.add(word: "Zephyrly", strictness: .loose)
      #expect(loose.strictness == .loose)
      #expect(loose.cleanupEntry.minSimilarityOverride == CustomWordStrictness.loose)

      let strict = try store.upsert(word: "Qualtrics", strictness: .strict)
      #expect(strict.strictness == .strict)
      #expect(strict.cleanupEntry.minSimilarityOverride == CustomWordStrictness.strict)

      let updated = try store.update(
        id: loose.id,
        word: "Zephyrly",
        aliases: ["zefirly"],
        strictness: .strict
      )
      #expect(updated.strictness == .strict)
      #expect(updated.cleanupEntry.minSimilarityOverride == CustomWordStrictness.strict)

      // Omitting strictness preserves existing strictness (e.g. DictionaryLearning alias updates).
      let preserved = try store.update(
        id: loose.id,
        word: "Zephyrly",
        aliases: ["zefirly", "zeffirly"]
      )
      #expect(preserved.strictness == .strict)
      #expect(preserved.cleanupEntry.minSimilarityOverride == CustomWordStrictness.strict)

      // Passing .some(nil) explicitly resets strictness back to default (nil).
      let reset = try store.update(
        id: loose.id,
        word: "Zephyrly",
        aliases: ["zefirly"],
        strictness: .some(nil)
      )
      #expect(reset.strictness == nil)
      #expect(reset.cleanupEntry.minSimilarityOverride == nil)
    }
  }

  @Test("importRecords deduplicates against live disk state under flock and sets learned false")
  func importRecordsAtomicDeduplicationAndFields() throws {
    try withTemporaryStoreDirectory { rootURL in
      let clock = TestClock()
      let fileURL = rootURL.appendingPathComponent("custom-words.json")
      let storeA = CustomDictionaryStore(fileURL: fileURL, now: { clock.now })
      let storeB = CustomDictionaryStore(fileURL: fileURL, now: { clock.now })

      let existing = try storeA.add(word: "SwiftUI", strictness: .strict)

      // Another writer adds a record before importRecords runs; importRecords must re-read inside lock.
      clock.advance(by: 5)
      _ = try storeB.add(word: "Kubernetes")

      clock.advance(by: 5)
      let result = try storeA.importRecords([
        CustomWordsTransferEntry(word: "swiftui", aliases: ["ignored"]),
        CustomWordsTransferEntry(word: "kubernetes"),
        CustomWordsTransferEntry(
          word: "Siobhan",
          aliases: ["shivon", "shavonne"],
          caseSensitive: true,
          strictness: .loose
        ),
        CustomWordsTransferEntry(word: "siobhan", aliases: ["duplicate in batch"]),
        CustomWordsTransferEntry(word: "   "),
      ])

      #expect(result == CustomWordsImportResult(added: 1, skippedExisting: 3))

      let records = try storeA.readRecords()
      #expect(records.count == 3)
      let siobhan = try #require(records.first { $0.word == "Siobhan" })
      #expect(siobhan.aliases == ["shivon", "shavonne"])
      #expect(siobhan.caseSensitive == true)
      #expect(siobhan.strictness == .loose)
      #expect(siobhan.learned == false)
      #expect(siobhan.createdAt == clock.now)
      #expect(siobhan.id != existing.id)
    }
  }

  @Test(
    "removeMany removes matching records atomically and handles empty, missing, and non-matching sets"
  )
  func removeManyAtomicBatchRemoval() throws {
    try withTemporaryStoreDirectory { rootURL in
      let missingDir = rootURL.appendingPathComponent("Missing", isDirectory: true)
      let missingStore = CustomDictionaryStore(rootURL: missingDir)

      // Empty IDs or missing file return 0 without creating directories or lock files.
      #expect(try missingStore.removeMany(ids: []) == 0)
      #expect(try missingStore.removeMany(ids: [UUID()]) == 0)
      #expect(FileManager.default.fileExists(atPath: missingDir.path) == false)

      let fileURL = rootURL.appendingPathComponent("custom-words.json")
      let store = CustomDictionaryStore(fileURL: fileURL, lockTimeout: 0.05)

      let alpha = try store.add(word: "Alpha")
      let beta = try store.add(word: "Beta")
      let gamma = try store.add(word: "Gamma")
      let delta = try store.add(word: "Delta")

      // Empty set and unknown IDs leave all records untouched and return 0.
      #expect(try store.removeMany(ids: []) == 0)
      #expect(try store.removeMany(ids: [UUID(), UUID()]) == 0)
      #expect(try store.readRecords().map(\.word) == ["Alpha", "Beta", "Delta", "Gamma"])

      // Held lock still raises .busy for non-empty removeMany against an existing file.
      let lockURL = fileURL.appendingPathExtension("lock")
      let fd = lockURL.path.withCString { path in
        Foundation.open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
      }
      try #require(fd >= 0)
      defer { close(fd) }
      try #require(flock(fd, LOCK_EX) == 0)
      expectDictionaryError(.busy) {
        _ = try store.removeMany(ids: [alpha.id])
      }
      #expect(flock(fd, LOCK_UN) == 0)

      // Partial match removes matching IDs atomically in one write and returns removed count.
      let removed = try store.removeMany(ids: [alpha.id, gamma.id, UUID()])
      #expect(removed == 2)
      #expect(try store.readRecords().map(\.word) == ["Beta", "Delta"])
      #expect(beta.word == "Beta")
      #expect(delta.word == "Delta")

      // Removing remaining records leaves an empty sorted store.
      #expect(try store.removeMany(ids: [beta.id, delta.id]) == 2)
      #expect(try store.readRecords().isEmpty)
    }
  }

  @Test("Fail-closed on corrupt or wrong-schema file and quarantineCorruptedFile moves sidecar")
  func failClosedCorruptionAndQuarantine() throws {
    try withTemporaryStoreDirectory { rootURL in
      let fileURL = rootURL.appendingPathComponent("custom-words.json")
      let store = CustomDictionaryStore(fileURL: fileURL)

      // Missing file quarantine returns nil and touches nothing.
      #expect(try store.quarantineCorruptedFile() == nil)
      #expect(FileManager.default.fileExists(atPath: fileURL.path) == false)

      // Valid file quarantine returns nil and keeps records intact.
      let validRecord = try store.add(word: "Kubernetes")
      #expect(try store.quarantineCorruptedFile() == nil)
      #expect(try store.readRecords() == [validRecord])

      // Test both undecodable bytes and unsupported schemaVersion.
      let corruptPayloads = [
        Data("{not valid json".utf8),
        Data(#"{"schemaVersion": 99, "words": []}"#.utf8),
      ]

      for payload in corruptPayloads {
        try payload.write(to: fileURL, options: .atomic)

        expectDictionaryError(.corruptedFile) {
          _ = try store.readRecords()
        }
        expectDictionaryError(.corruptedFile) {
          _ = try store.readCleanupEntries()
        }
        expectDictionaryError(.corruptedFile) {
          _ = try store.add(word: "NewWord")
        }
        expectDictionaryError(.corruptedFile) {
          _ = try store.upsert(word: "NewWord")
        }
        expectDictionaryError(.corruptedFile) {
          _ = try store.update(id: validRecord.id, word: "Renamed")
        }
        expectDictionaryError(.corruptedFile) {
          _ = try store.remove(id: validRecord.id)
        }
        expectDictionaryError(.corruptedFile) {
          _ = try store.removeMany(ids: [validRecord.id])
        }

        // Corrupt bytes must never be overwritten by failed mutations.
        #expect(try Data(contentsOf: fileURL) == payload)

        let backupURL = try #require(try store.quarantineCorruptedFile())
        #expect(backupURL.deletingLastPathComponent() == rootURL)
        #expect(backupURL.lastPathComponent.hasPrefix("custom-words.json.corrupted-"))
        #expect(try Data(contentsOf: backupURL) == payload)
        #expect(FileManager.default.fileExists(atPath: fileURL.path) == false)
        let afterQuarantineRecords = try store.readRecords()
        #expect(afterQuarantineRecords.isEmpty)
        #expect(try store.quarantineCorruptedFile() == nil)

        // Fresh writes succeed cleanly after quarantine.
        let recovered = try store.add(word: "PostQuarantine")
        #expect(try store.readRecords() == [recovered])
      }
    }
  }

  @Test("Expiring activity callback aborts immediately and mid-flock-wait with .busy")
  func expiringActivityAbortsWithBusy() throws {
    try withTemporaryStoreDirectory { rootURL in
      let fileURL = rootURL.appendingPathComponent("custom-words.json")
      let seedStore = CustomDictionaryStore(fileURL: fileURL)
      let initial = try seedStore.add(word: "Initial")

      let immediateExpiredStore = CustomDictionaryStore(
        fileURL: fileURL,
        lockTimeout: 5.0,
        expiringActivityRunner: { _, handler in
          handler(true)
        }
      )
      expectDictionaryError(.busy) {
        _ = try immediateExpiredStore.add(word: "ShouldAbort")
      }
      #expect(try seedStore.readRecords() == [initial])

      let lockURL = fileURL.appendingPathExtension("lock")
      let fd = lockURL.path.withCString { path in
        Foundation.open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
      }
      try #require(fd >= 0)
      defer { close(fd) }
      try #require(flock(fd, LOCK_EX) == 0)
      var unlocked = false
      defer {
        if !unlocked {
          _ = flock(fd, LOCK_UN)
        }
      }

      let midWaitExpiredStore = CustomDictionaryStore(
        fileURL: fileURL,
        lockTimeout: 5.0,
        expiringActivityRunner: { _, handler in
          DispatchQueue.global(qos: .userInitiated).async {
            handler(false)
          }
          // test-fixture-timer: simulates iOS expiring the background assertion while waiting on flock.
          DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + .milliseconds(25))
          {
            handler(true)
          }
        }
      )
      let start = ProcessInfo.processInfo.systemUptime
      expectDictionaryError(.busy) {
        _ = try midWaitExpiredStore.add(word: "MidWaitAbort")
      }
      #expect(ProcessInfo.processInfo.systemUptime - start < 1.0)
      #expect(try seedStore.readRecords() == [initial])

      #expect(flock(fd, LOCK_UN) == 0)
      unlocked = true
    }
  }

  @Test(
    "Concurrent tasks mutate and read CustomDictionaryStore without losing words or corrupting JSON"
  )
  func concurrentTaskGroupContention() async throws {
    try await withTemporaryStoreDirectoryAsync { rootURL in
      let store = CustomDictionaryStore(rootURL: rootURL, lockTimeout: 5.0)
      let taskCount = 4
      let wordsPerTask = 15

      try await withThrowingTaskGroup(of: Void.self) { group in
        for taskIndex in 0..<taskCount {
          group.addTask {
            for wordIndex in 0..<wordsPerTask {
              _ = try store.upsert(
                word: "Term-\(taskIndex)-\(wordIndex)",
                aliases: ["alias-\(taskIndex)-\(wordIndex)"]
              )
              let records = try store.readRecords()
              #expect(records.contains { $0.word == "Term-\(taskIndex)-\(wordIndex)" })
            }
          }
        }
        try await group.waitForAll()
      }

      let finalRecords = try store.readRecords()
      #expect(finalRecords.count == taskCount * wordsPerTask)
    }
  }

  #if os(macOS)
    private static let workerEnvKey = "EW_CORE_DICT_CONCURRENCY_WORKER"
    private static let rootEnvKey = "EW_CORE_DICT_CONCURRENCY_ROOT"
    private static let workerIDEnvKey = "EW_CORE_DICT_CONCURRENCY_WORKER_ID"
    private static let countEnvKey = "EW_CORE_DICT_CONCURRENCY_COUNT"
    private static let readyMarker = "DICT_WORKER_READY\n"

    private final class DictionaryChildProcess: @unchecked Sendable {
      let process = Process()
      private let exitGroup = DispatchGroup()
      private let readyGroup = DispatchGroup()
      private let goPipe = Pipe()
      private let outputLock = NSLock()
      private var outputBuffer = ""
      private var signaledReady = false
      private var stdoutPipe: Pipe?
      private var stderrPipe: Pipe?

      init(
        executableURL: URL,
        testBundleExecutablePath: String,
        rootURL: URL,
        workerID: String,
        count: Int
      ) throws {
        let outPipe = Pipe()
        let errPipe = Pipe()
        self.stdoutPipe = outPipe
        self.stderrPipe = errPipe

        try Self.setCloseOnExec(goPipe.fileHandleForWriting.fileDescriptor)
        try Self.setCloseOnExec(outPipe.fileHandleForReading.fileDescriptor)
        try Self.setCloseOnExec(errPipe.fileHandleForReading.fileDescriptor)

        process.executableURL = executableURL
        process.arguments = [
          "--test-bundle-path", testBundleExecutablePath,
          "--testing-library", "swift-testing",
          "--filter", "CustomDictionaryStoreTests/twoProcessWorkerEntrypoint",
        ]

        var env = ProcessInfo.processInfo.environment
        env[CustomDictionaryStoreTests.workerEnvKey] = "1"
        env[CustomDictionaryStoreTests.rootEnvKey] = rootURL.path
        env[CustomDictionaryStoreTests.workerIDEnvKey] = workerID
        env[CustomDictionaryStoreTests.countEnvKey] = String(count)
        process.environment = env

        process.standardInput = goPipe.fileHandleForReading
        process.standardOutput = outPipe
        process.standardError = errPipe

        readyGroup.enter()
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
          let data = handle.availableData
          guard !data.isEmpty, let self else { return }
          let chunk = String(decoding: data, as: UTF8.self)
          var shouldLeave = false
          self.outputLock.withLock {
            self.outputBuffer += chunk
            if !self.signaledReady
              && self.outputBuffer.contains(CustomDictionaryStoreTests.readyMarker)
            {
              self.signaledReady = true
              shouldLeave = true
            }
          }
          if shouldLeave {
            self.readyGroup.leave()
          }
        }

        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
          let data = handle.availableData
          guard !data.isEmpty, let self else { return }
          let chunk = String(decoding: data, as: UTF8.self)
          self.outputLock.withLock {
            self.outputBuffer += chunk
          }
        }

        exitGroup.enter()
        process.terminationHandler = { [weak self, exitGroup] _ in
          if let self {
            let shouldLeaveReady = self.outputLock.withLock {
              let wasSignaled = self.signaledReady
              self.signaledReady = true
              return !wasSignaled
            }
            if shouldLeaveReady {
              self.readyGroup.leave()
            }
          }
          exitGroup.leave()
        }

        do {
          try process.run()
        } catch {
          process.terminationHandler = nil
          exitGroup.leave()
          if outputLock.withLock({
            let wasSignaled = signaledReady
            signaledReady = true
            return !wasSignaled
          }) {
            readyGroup.leave()
          }
          throw error
        }

        try goPipe.fileHandleForReading.close()
      }

      func waitUntilReady(timeoutSeconds: Double) -> Bool {
        // deadline-fallback: child writes DICT_WORKER_READY before blocking on stdin.
        readyGroup.wait(timeout: .now() + timeoutSeconds) == .success
      }

      func releaseStartGate() throws {
        try goPipe.fileHandleForWriting.write(contentsOf: Data("G\n".utf8))
        try goPipe.fileHandleForWriting.close()
      }

      func waitUntilExited(timeoutSeconds: Double) -> Bool {
        // deadline-fallback: child completion comes from terminationHandler; bound prevents hang.
        let finished = exitGroup.wait(timeout: .now() + timeoutSeconds) == .success
        stdoutPipe?.fileHandleForReading.readabilityHandler = nil
        stderrPipe?.fileHandleForReading.readabilityHandler = nil
        return finished
      }

      var capturedOutput: String {
        outputLock.withLock { outputBuffer }
      }

      private static func setCloseOnExec(_ fd: Int32) throws {
        let current = fcntl(fd, F_GETFD)
        if current == -1 || fcntl(fd, F_SETFD, current | FD_CLOEXEC) == -1 {
          throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
      }
    }

    @Test(
      "Two real OS processes contend on CustomDictionaryStore under flock without losing entries")
    func twoProcessContention() throws {
      let runnerExecutable = try Self.resolveSwiftPMTestingHelperURL()
      let testBundleExecutablePath = try Self.resolveTestBundleExecutablePath()

      try withTemporaryStoreDirectory { rootURL in
        let store = CustomDictionaryStore(rootURL: rootURL, lockTimeout: 5.0)
        _ = try store.add(word: "SeedWord")

        let countPerWorker = 25
        let childA = try DictionaryChildProcess(
          executableURL: runnerExecutable,
          testBundleExecutablePath: testBundleExecutablePath,
          rootURL: rootURL,
          workerID: "A",
          count: countPerWorker
        )
        let childB = try DictionaryChildProcess(
          executableURL: runnerExecutable,
          testBundleExecutablePath: testBundleExecutablePath,
          rootURL: rootURL,
          workerID: "B",
          count: countPerWorker
        )

        #expect(childA.waitUntilReady(timeoutSeconds: 15), "Worker A:\n\(childA.capturedOutput)")
        #expect(childB.waitUntilReady(timeoutSeconds: 15), "Worker B:\n\(childB.capturedOutput)")

        try childA.releaseStartGate()
        try childB.releaseStartGate()

        #expect(childA.waitUntilExited(timeoutSeconds: 30), "Worker A:\n\(childA.capturedOutput)")
        #expect(childB.waitUntilExited(timeoutSeconds: 30), "Worker B:\n\(childB.capturedOutput)")
        #expect(childA.process.terminationStatus == 0, "Worker A:\n\(childA.capturedOutput)")
        #expect(childB.process.terminationStatus == 0, "Worker B:\n\(childB.capturedOutput)")

        let records = try store.readRecords()
        #expect(records.count == 1 + 2 * countPerWorker)
        let words = Set(records.map(\.word))
        #expect(words.contains("SeedWord"))
        for index in 0..<countPerWorker {
          #expect(words.contains("Worker-A-\(index)"))
          #expect(words.contains("Worker-B-\(index)"))
        }
      }
    }

    @Test(
      "Child process worker entrypoint for CustomDictionaryStore two-process contention",
      .enabled(
        if: ProcessInfo.processInfo.environment[CustomDictionaryStoreTests.workerEnvKey] == "1"
      )
    )
    func twoProcessWorkerEntrypoint() throws {
      let env = ProcessInfo.processInfo.environment
      let rootPath = try #require(env[Self.rootEnvKey])
      let workerID = try #require(env[Self.workerIDEnvKey])
      let countString = try #require(env[Self.countEnvKey])
      let count = try #require(Int(countString))

      let store = CustomDictionaryStore(
        rootURL: URL(fileURLWithPath: rootPath, isDirectory: true),
        lockTimeout: 5.0
      )

      FileHandle.standardOutput.write(Data(Self.readyMarker.utf8))
      _ = FileHandle.standardInput.readData(ofLength: 2)

      for index in 0..<count {
        let word = "Worker-\(workerID)-\(index)"
        _ = try store.add(word: word, aliases: ["alias-\(workerID)-\(index)"])
        let snapshot = try store.readRecords()
        #expect(snapshot.contains { $0.word == word })
      }
    }

    private static func resolveSwiftPMTestingHelperURL() throws -> URL {
      let arg0 = ProcessInfo.processInfo.arguments[0]
      let url = URL(fileURLWithPath: arg0)
      if url.lastPathComponent == "swiftpm-testing-helper",
        FileManager.default.isExecutableFile(atPath: url.path)
      {
        return url
      }
      throw CustomDictionaryTestBootstrapError.missingRunner(arg0)
    }

    private static func resolveTestBundleExecutablePath() throws -> String {
      let args = ProcessInfo.processInfo.arguments
      if let flagIndex = args.firstIndex(of: "--test-bundle-path"),
        args.indices.contains(flagIndex + 1)
      {
        return args[flagIndex + 1]
      }
      if let bundle = Bundle.allBundles.first(where: { $0.bundleURL.pathExtension == "xctest" }),
        let executablePath = bundle.executablePath
      {
        return executablePath
      }
      throw CustomDictionaryTestBootstrapError.missingTestBundle
    }
  #endif
}

#if os(macOS)
  private enum CustomDictionaryTestBootstrapError: Error {
    case missingRunner(String)
    case missingTestBundle
  }
#endif
