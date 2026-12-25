import EnviousWisprCore
import Foundation
import Testing

@Suite("DictationStore Concurrency")
struct DictationStoreConcurrencyTests {
  @Test(
    "Concurrent tasks contend safely on the same record with monotonic claims and zero JSON corruption"
  )
  func concurrentTaskGroupContentionOnSameRecord() async throws {
    try await withTemporaryStoreDirectoryAsync { rootURL in
      let store = DictationStore(rootURL: rootURL, lockTimeout: 5.0)
      let seedOwner = DictationOwner(kind: .app, instanceID: "seed")
      let seedClaim = try store.begin(owner: seedOwner, language: "en")
      try store.finishCapture(claim: seedClaim)
      try store.saveText(raw: "seed raw", final: "seed final", claim: seedClaim)

      let taskCount = 4
      let iterationsPerTask = 20
      let recordID = seedClaim.recordID

      let perTaskClaims = try await withThrowingTaskGroup(of: [Int].self) { group in
        for taskIndex in 0..<taskCount {
          let owner = DictationOwner(
            kind: taskIndex % 2 == 0 ? .app : .keyboard,
            instanceID: "task-\(taskIndex)"
          )
          group.addTask {
            var wonClaims: [Int] = []
            wonClaims.reserveCapacity(iterationsPerTask)
            var previousClaimNumber = 1

            for iter in 0..<iterationsPerTask {
              let claim = try store.claim(id: recordID, owner: owner)
              #expect(claim.claimNumber > previousClaimNumber)
              previousClaimNumber = claim.claimNumber
              wonClaims.append(claim.claimNumber)

              do {
                try store.updateFinalText(
                  "\(owner.instanceID)-\(iter)-claim-\(claim.claimNumber)",
                  claim: claim
                )
              } catch DictationStoreError.staleClaim, DictationStoreError.ownerMismatch {
                // Expected when another concurrent task supersedes our claim before updateFinalText.
              }

              let snapshot = try #require(try store.record(id: recordID))
              #expect(snapshot.id == recordID)
              #expect(snapshot.claimNumber >= claim.claimNumber)
              let allRecords = try store.records()
              #expect(allRecords.contains { $0.id == recordID })
            }

            return wonClaims
          }
        }

        var collected: [[Int]] = []
        for try await claims in group {
          collected.append(claims)
        }
        return collected
      }

      #expect(perTaskClaims.count == taskCount)
      for claims in perTaskClaims {
        #expect(claims.count == iterationsPerTask)
        #expect(claims == claims.sorted())
        #expect(Set(claims).count == iterationsPerTask)
      }

      let combined = perTaskClaims.flatMap { $0 }
      let expectedTotal = taskCount * iterationsPerTask
      #expect(combined.count == expectedTotal)
      #expect(Set(combined) == Set(2...(1 + expectedTotal)))

      let finalRecord = try #require(try store.record(id: recordID))
      #expect(finalRecord.claimNumber == 1 + expectedTotal)
      #expect(finalRecord.state == .ready)
      let finalText = try #require(finalRecord.finalText)
      #expect(finalText.hasPrefix("task-"))
      #expect(try store.records().map(\.id) == [recordID])
    }
  }

  #if os(macOS)
    private static let workerEnvKey = "EW_CORE_CONCURRENCY_WORKER"
    private static let rootEnvKey = "EW_CORE_CONCURRENCY_ROOT"
    private static let recordIDEnvKey = "EW_CORE_CONCURRENCY_RECORD_ID"
    private static let workerIDEnvKey = "EW_CORE_CONCURRENCY_WORKER_ID"
    private static let iterationsEnvKey = "EW_CORE_CONCURRENCY_ITERATIONS"
    private static let readyMarker = "WORKER_READY\n"

    private final class ChildProcess: @unchecked Sendable {
      let workerID: String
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
        recordID: UUID,
        workerID: String,
        iterations: Int
      ) throws {
        self.workerID = workerID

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
          "--filter", "DictationStoreConcurrencyTests/twoProcessWorkerEntrypoint",
        ]

        var env = ProcessInfo.processInfo.environment
        env[DictationStoreConcurrencyTests.workerEnvKey] = "1"
        env[DictationStoreConcurrencyTests.rootEnvKey] = rootURL.path
        env[DictationStoreConcurrencyTests.recordIDEnvKey] = recordID.uuidString
        env[DictationStoreConcurrencyTests.workerIDEnvKey] = workerID
        env[DictationStoreConcurrencyTests.iterationsEnvKey] = String(iterations)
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
              && self.outputBuffer.contains(DictationStoreConcurrencyTests.readyMarker)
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
        // deadline-fallback: child writes WORKER_READY before blocking on stdin; bound prevents test hang.
        readyGroup.wait(timeout: .now() + timeoutSeconds) == .success
      }

      func releaseStartGate() throws {
        try goPipe.fileHandleForWriting.write(contentsOf: Data("G\n".utf8))
        try goPipe.fileHandleForWriting.close()
      }

      func waitUntilExited(timeoutSeconds: Double) -> Bool {
        // deadline-fallback: child completion comes from terminationHandler; bound prevents test hang.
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
      "Two real OS processes contend on the same record under flock with monotonic claims and zero JSON corruption"
    )
    func twoProcessContentionOnSameRecord() throws {
      let runnerExecutable = try Self.resolveSwiftPMTestingHelperURL()
      let testBundleExecutablePath = try Self.resolveTestBundleExecutablePath()

      try withTemporaryStoreDirectory { rootURL in
        let store = DictationStore(rootURL: rootURL)
        let seedOwner = DictationOwner(kind: .app, instanceID: "seed")
        let seedClaim = try store.begin(owner: seedOwner, language: "en")
        try store.finishCapture(claim: seedClaim)
        try store.saveText(raw: "seed raw", final: "seed final", claim: seedClaim)

        let iterationsPerWorker = 35
        let childA = try ChildProcess(
          executableURL: runnerExecutable,
          testBundleExecutablePath: testBundleExecutablePath,
          rootURL: rootURL,
          recordID: seedClaim.recordID,
          workerID: "worker-A",
          iterations: iterationsPerWorker
        )
        let childB = try ChildProcess(
          executableURL: runnerExecutable,
          testBundleExecutablePath: testBundleExecutablePath,
          rootURL: rootURL,
          recordID: seedClaim.recordID,
          workerID: "worker-B",
          iterations: iterationsPerWorker
        )

        let readyA = childA.waitUntilReady(timeoutSeconds: 15)
        let readyB = childB.waitUntilReady(timeoutSeconds: 15)
        #expect(readyA, "Worker A failed to reach start gate. Output:\n\(childA.capturedOutput)")
        #expect(readyB, "Worker B failed to reach start gate. Output:\n\(childB.capturedOutput)")

        try childA.releaseStartGate()
        try childB.releaseStartGate()

        let exitedA = childA.waitUntilExited(timeoutSeconds: 30)
        let exitedB = childB.waitUntilExited(timeoutSeconds: 30)
        #expect(exitedA, "Worker A timed out. Output:\n\(childA.capturedOutput)")
        #expect(exitedB, "Worker B timed out. Output:\n\(childB.capturedOutput)")
        #expect(childA.process.terminationStatus == 0, "Worker A failed:\n\(childA.capturedOutput)")
        #expect(childB.process.terminationStatus == 0, "Worker B failed:\n\(childB.capturedOutput)")

        let claimsA = try Self.loadClaimNumbers(rootURL: rootURL, workerID: "worker-A")
        let claimsB = try Self.loadClaimNumbers(rootURL: rootURL, workerID: "worker-B")

        #expect(claimsA.count == iterationsPerWorker)
        #expect(claimsB.count == iterationsPerWorker)
        #expect(claimsA == claimsA.sorted())
        #expect(claimsB == claimsB.sorted())
        #expect(Set(claimsA).count == iterationsPerWorker)
        #expect(Set(claimsB).count == iterationsPerWorker)

        let combined = claimsA + claimsB
        let expectedRange = Set(2...(1 + 2 * iterationsPerWorker))
        #expect(Set(combined) == expectedRange)
        #expect(combined.count == 2 * iterationsPerWorker)

        let finalRecord = try #require(try store.record(id: seedClaim.recordID))
        #expect(finalRecord.claimNumber == 1 + 2 * iterationsPerWorker)
        #expect(finalRecord.state == .ready)
        let finalText = try #require(finalRecord.finalText)
        #expect(finalText.hasPrefix("worker-A-") || finalText.hasPrefix("worker-B-"))
        #expect(try store.records().map(\.id) == [seedClaim.recordID])
      }
    }

    @Test(
      "Child process worker entrypoint for two-process flock contention",
      .enabled(
        if: ProcessInfo.processInfo.environment[DictationStoreConcurrencyTests.workerEnvKey] == "1")
    )
    func twoProcessWorkerEntrypoint() throws {
      let env = ProcessInfo.processInfo.environment
      let rootPath = try #require(env[Self.rootEnvKey])
      let recordIDString = try #require(env[Self.recordIDEnvKey])
      let recordID = try #require(UUID(uuidString: recordIDString))
      let workerID = try #require(env[Self.workerIDEnvKey])
      let iterationsString = try #require(env[Self.iterationsEnvKey])
      let iterations = try #require(Int(iterationsString))

      let rootURL = URL(fileURLWithPath: rootPath, isDirectory: true)
      let store = DictationStore(rootURL: rootURL, lockTimeout: 5.0)
      let owner = DictationOwner(
        kind: workerID == "worker-A" ? .app : .keyboard, instanceID: workerID)

      // Signal readiness to parent and wait on stdin release so both OS processes start together.
      FileHandle.standardOutput.write(Data(Self.readyMarker.utf8))
      _ = FileHandle.standardInput.readData(ofLength: 2)

      var wonClaims: [Int] = []
      wonClaims.reserveCapacity(iterations)
      var previousClaimNumber = 1

      for index in 0..<iterations {
        let claim = try store.claim(id: recordID, owner: owner)
        #expect(claim.claimNumber > previousClaimNumber)
        previousClaimNumber = claim.claimNumber
        wonClaims.append(claim.claimNumber)

        do {
          try store.updateFinalText("\(workerID)-\(index)-claim-\(claim.claimNumber)", claim: claim)
        } catch DictationStoreError.staleClaim, DictationStoreError.ownerMismatch {
          // Expected when the sibling process claimed the record between our claim and updateFinalText.
        }

        // Concurrent reader check under contention: JSON must always decode cleanly.
        let snapshot = try #require(try store.record(id: recordID))
        #expect(snapshot.id == recordID)
        #expect(snapshot.claimNumber >= claim.claimNumber)
        let allRecords = try store.records()
        #expect(allRecords.contains { $0.id == recordID })
      }

      let outputURL = rootURL.appendingPathComponent("claims-\(workerID).txt")
      let payload = wonClaims.map(String.init).joined(separator: "\n")
      try Data(payload.utf8).write(to: outputURL, options: .atomic)
    }

    private static func loadClaimNumbers(rootURL: URL, workerID: String) throws -> [Int] {
      let url = rootURL.appendingPathComponent("claims-\(workerID).txt")
      let text = try String(contentsOf: url, encoding: .utf8)
      return
        text
        .split(separator: "\n")
        .compactMap { Int($0) }
    }

    private static func resolveSwiftPMTestingHelperURL() throws -> URL {
      let arg0 = ProcessInfo.processInfo.arguments[0]
      let url = URL(fileURLWithPath: arg0)
      if url.lastPathComponent == "swiftpm-testing-helper",
        FileManager.default.isExecutableFile(atPath: url.path)
      {
        return url
      }
      throw DictationStoreTestBootstrapError.missingRunner(arg0)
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
      throw DictationStoreTestBootstrapError.missingTestBundle
    }
  #endif
}

#if os(macOS)
  private enum DictationStoreTestBootstrapError: Error {
    case missingRunner(String)
    case missingTestBundle
  }
#endif
