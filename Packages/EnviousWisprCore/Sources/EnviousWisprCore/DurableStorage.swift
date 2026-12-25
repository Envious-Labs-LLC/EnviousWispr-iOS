import Foundation
import os

enum DurableStorageError: Error, Sendable, Equatable {
  case busy
}

package typealias ExpiringActivityRunner =
  @Sendable (
    _ reason: String,
    _ handler: @escaping @Sendable (_ expired: Bool) -> Void
  ) -> Void

private final class ExpiringLockBox<T: Sendable>: @unchecked Sendable {
  // Internal-locking state box: all mutable fields are serialized by stateLock.
  private let stateLock = NSLock()
  private let semaphore = DispatchSemaphore(value: 0)
  private var started = false
  private var expired = false
  private var result: Result<T, Error>?

  var isExpired: Bool {
    stateLock.withLock { expired }
  }

  func run(
    reason: String,
    using runner: ExpiringActivityRunner,
    _ operation: @escaping @Sendable (_ isExpired: @escaping @Sendable () -> Bool) throws -> T
  ) throws -> T {
    runner(reason) { [self] didExpire in
      if didExpire {
        var shouldSignal = false
        stateLock.withLock {
          expired = true
          if !started {
            started = true
            result = .failure(DurableStorageError.busy)
            shouldSignal = true
          }
        }
        if shouldSignal {
          semaphore.signal()
        }
        return
      }

      let shouldRun = stateLock.withLock { () -> Bool in
        guard !started && !expired else {
          return false
        }
        started = true
        return true
      }
      guard shouldRun else { return }

      let outcome = Result {
        try operation { [self] in self.isExpired }
      }

      stateLock.withLock {
        result = outcome
      }
      semaphore.signal()
    }

    semaphore.wait()
    let finalResult = stateLock.withLock { result }
    return try (finalResult ?? .failure(DurableStorageError.busy)).get()
  }
}

private final class PathLockGate: @unchecked Sendable {
  // Internal-locking FIFO gate: all mutable fields are serialized by condition.
  private let condition = NSCondition()
  private var holderActive = false
  private var waiterQueue: [UInt64] = []
  private var nextTicket: UInt64 = 0
  private var activeCount = 0

  func retain() {
    condition.lock()
    activeCount += 1
    condition.unlock()
  }

  func releaseReference() -> Bool {
    condition.lock()
    activeCount -= 1
    let shouldEvict = activeCount == 0 && !holderActive && waiterQueue.isEmpty
    condition.unlock()
    return shouldEvict
  }

  func acquire(
    deadlineUptime: TimeInterval,
    isExpired: () -> Bool
  ) throws {
    condition.lock()
    defer { condition.unlock() }

    let ticket = nextTicket
    nextTicket &+= 1
    waiterQueue.append(ticket)

    while holderActive || waiterQueue.first != ticket {
      if isExpired() {
        waiterQueue.removeAll { $0 == ticket }
        condition.broadcast()
        throw DurableStorageError.busy
      }
      let remaining = deadlineUptime - ProcessInfo.processInfo.systemUptime
      if remaining <= 0 {
        waiterQueue.removeAll { $0 == ticket }
        condition.broadcast()
        throw DurableStorageError.busy
      }
      condition.wait(until: Date(timeIntervalSinceNow: min(0.005, remaining)))
    }

    if isExpired() {
      waiterQueue.removeFirst()
      condition.broadcast()
      throw DurableStorageError.busy
    }

    waiterQueue.removeFirst()
    holderActive = true
  }

  func releaseLock() {
    condition.lock()
    holderActive = false
    condition.broadcast()
    condition.unlock()
  }
}

private final class InProcessLockTable: @unchecked Sendable {
  // Internal-locking table: gates dictionary is serialized by tableLock.
  static let shared = InProcessLockTable()

  private let tableLock = NSLock()
  private var gates: [String: PathLockGate] = [:]

  func withGate<T>(
    for lockURL: URL,
    deadlineUptime: TimeInterval,
    isExpired: () -> Bool,
    _ body: () throws -> T
  ) throws -> T {
    let key = lockURL.resolvingSymlinksInPath().standardizedFileURL.path
    let gate: PathLockGate = tableLock.withLock {
      let existing = gates[key] ?? PathLockGate()
      existing.retain()
      gates[key] = existing
      return existing
    }
    defer {
      tableLock.withLock {
        if gate.releaseReference(), gates[key] === gate {
          gates.removeValue(forKey: key)
        }
      }
    }

    try gate.acquire(deadlineUptime: deadlineUptime, isExpired: isExpired)
    defer { gate.releaseLock() }

    return try body()
  }
}

enum DurableFileIO {
  private static let defaultLockActivityReason = "EnviousWisprCore.DictationStore.lock"

  static let defaultExpiringActivityRunner: ExpiringActivityRunner = { reason, handler in
    #if os(iOS)
      ProcessInfo.processInfo.performExpiringActivity(withReason: reason, using: handler)
    #else
      handler(false)
    #endif
  }

  static func prepareDirectory(at url: URL, excludeFromBackup: Bool = false) throws {
    let fileManager = FileManager.default
    try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
    try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    applyFileProtectionBestEffort(at: url)
    if excludeFromBackup {
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      var mutableURL = url
      try? mutableURL.setResourceValues(values)
    }
  }

  static func applyFileProtectionBestEffort(at url: URL) {
    let fileManager = FileManager.default
    try? fileManager.setAttributes(
      [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
      ofItemAtPath: url.path
    )
  }

  static func withExclusiveLock<T: Sendable>(
    lockURL: URL,
    timeout: TimeInterval = 1.0,
    expiringActivityRunner: @escaping ExpiringActivityRunner = defaultExpiringActivityRunner,
    activityReason: String = defaultLockActivityReason,
    _ body: @escaping @Sendable () throws -> T
  ) throws -> T {
    try withExclusiveLock(
      lockURL: lockURL,
      timeout: timeout,
      expiringActivityRunner: expiringActivityRunner,
      activityReason: activityReason
    ) { _ in
      try body()
    }
  }

  static func withExclusiveLock<T: Sendable>(
    lockURL: URL,
    timeout: TimeInterval = 1.0,
    expiringActivityRunner: @escaping ExpiringActivityRunner = defaultExpiringActivityRunner,
    activityReason: String = defaultLockActivityReason,
    _ body: @escaping @Sendable (_ requestUnlink: @Sendable () -> Void) throws -> T
  ) throws -> T {
    try ExpiringLockBox<T>().run(
      reason: activityReason,
      using: expiringActivityRunner
    ) { isExpired in
      if isExpired() {
        throw DurableStorageError.busy
      }

      let clampedTimeout = max(0, timeout)
      let deadline = ProcessInfo.processInfo.systemUptime + clampedTimeout

      return try InProcessLockTable.shared.withGate(
        for: lockURL,
        deadlineUptime: deadline,
        isExpired: isExpired
      ) {
        while true {
          if isExpired() {
            throw DurableStorageError.busy
          }

          let fd = lockURL.path.withCString { path in
            Foundation.open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
          }
          guard fd >= 0 else {
            throw posixError(path: lockURL.path)
          }

          applyFileProtectionBestEffort(at: lockURL)

          var acquired = false
          while true {
            if isExpired() {
              close(fd)
              throw DurableStorageError.busy
            }
            if flock(fd, LOCK_EX | LOCK_NB) == 0 {
              if isSameInode(fd: fd, lockURL: lockURL) {
                acquired = true
                break
              }
              _ = flock(fd, LOCK_UN)
              close(fd)
              if ProcessInfo.processInfo.systemUptime >= deadline {
                throw DurableStorageError.busy
              }
              break
            }
            let currentErrno = errno
            if currentErrno == EINTR {
              if ProcessInfo.processInfo.systemUptime >= deadline {
                close(fd)
                throw DurableStorageError.busy
              }
              continue
            }
            if currentErrno == EWOULDBLOCK || currentErrno == EAGAIN {
              let remaining = deadline - ProcessInfo.processInfo.systemUptime
              if remaining <= 0 {
                close(fd)
                throw DurableStorageError.busy
              }
              let sleepSeconds = min(0.001, remaining)
              var req = timespec(
                tv_sec: 0,
                tv_nsec: max(1, Int((sleepSeconds * 1_000_000_000).rounded(.down)))
              )
              _ = nanosleep(&req, nil)
              continue
            }
            let error = posixError(path: lockURL.path)
            close(fd)
            throw error
          }

          guard acquired else { continue }

          let shouldUnlink = OSAllocatedUnfairLock(initialState: false)
          defer {
            if shouldUnlink.withLock({ $0 }) {
              unlinkIfSameInode(fd: fd, lockURL: lockURL)
            }
            _ = flock(fd, LOCK_UN)
            close(fd)
          }

          return try body {
            shouldUnlink.withLock { $0 = true }
          }
        }
      }
    }
  }

  static func tryRemovingOrphanLockFile(
    at lockURL: URL,
    whenMissing recordURL: URL,
    expiringActivityRunner: @escaping ExpiringActivityRunner = defaultExpiringActivityRunner,
    activityReason: String = defaultLockActivityReason
  ) -> Bool {
    (try? ExpiringLockBox<Bool>().run(
      reason: activityReason,
      using: expiringActivityRunner
    ) { isExpired in
      if isExpired() {
        return false
      }

      let fd = lockURL.path.withCString { path in
        Foundation.open(path, O_RDWR | O_CLOEXEC)
      }
      guard fd >= 0 else {
        return false
      }
      defer { close(fd) }

      while flock(fd, LOCK_EX | LOCK_NB) != 0 {
        if errno == EINTR {
          if isExpired() {
            return false
          }
          continue
        }
        return false
      }
      defer { _ = flock(fd, LOCK_UN) }

      guard isSameInode(fd: fd, lockURL: lockURL) else {
        return false
      }
      guard !FileManager.default.fileExists(atPath: recordURL.path) else {
        return false
      }
      return unlinkIfSameInode(fd: fd, lockURL: lockURL)
    }) ?? false
  }

  private static func isSameInode(fd: Int32, lockURL: URL) -> Bool {
    var fdStat = stat()
    guard fstat(fd, &fdStat) == 0 else {
      return false
    }
    var pathStat = stat()
    let statResult = lockURL.path.withCString { path in
      Foundation.lstat(path, &pathStat)
    }
    guard statResult == 0 else {
      return false
    }
    return fdStat.st_dev == pathStat.st_dev && fdStat.st_ino == pathStat.st_ino
  }

  @discardableResult
  private static func unlinkIfSameInode(fd: Int32, lockURL: URL) -> Bool {
    guard isSameInode(fd: fd, lockURL: lockURL) else {
      return false
    }
    return lockURL.path.withCString { path in
      Foundation.unlink(path) == 0
    }
  }

  static func writeTempFile(
    data: Data,
    in directory: URL,
    tempPrefix: String,
    fullSync: Bool = true
  ) throws -> URL {
    let tmpURL = directory.appendingPathComponent("\(tempPrefix).\(UUID().uuidString).tmp")
    do {
      let fd = tmpURL.path.withCString { path in
        Foundation.open(path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600)
      }
      guard fd >= 0 else {
        throw posixError(path: tmpURL.path)
      }

      let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
      if !data.isEmpty {
        try handle.write(contentsOf: data)
      }
      if fullSync {
        guard fcntl(fd, F_FULLFSYNC) != -1 else {
          throw posixError(path: tmpURL.path)
        }
      }
      try handle.close()

      applyFileProtectionBestEffort(at: tmpURL)
      return tmpURL
    } catch {
      try? FileManager.default.removeItem(at: tmpURL)
      throw error
    }
  }

  static func renameTempFile(
    _ tmpURL: URL,
    to destinationURL: URL,
    fullSyncDirectory: Bool = true
  ) throws {
    do {
      guard Foundation.rename(tmpURL.path, destinationURL.path) == 0 else {
        throw posixError(path: destinationURL.path)
      }
      if fullSyncDirectory {
        syncDirectoryBestEffort(destinationURL.deletingLastPathComponent())
      }
    } catch {
      try? FileManager.default.removeItem(at: tmpURL)
      throw error
    }
  }

  static func writeAtomically(
    data: Data,
    to destinationURL: URL,
    tempPrefix: String,
    fullSync: Bool = true
  ) throws {
    let directory = destinationURL.deletingLastPathComponent()
    let tmpURL = try writeTempFile(
      data: data,
      in: directory,
      tempPrefix: tempPrefix,
      fullSync: fullSync
    )
    try renameTempFile(tmpURL, to: destinationURL, fullSyncDirectory: fullSync)
  }

  static func writeJSONAtomically<Value: Encodable>(
    _ value: Value,
    to destinationURL: URL,
    tempPrefix: String
  ) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(value)
    try writeAtomically(data: data, to: destinationURL, tempPrefix: tempPrefix, fullSync: true)
  }

  static func writeJSONAtomically<Value: Encodable>(
    _ value: Value,
    to destinationURL: URL,
    stagingIn stagingDirectory: URL,
    tempPrefix: String
  ) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(value)
    let tmpURL = try writeTempFile(
      data: data,
      in: stagingDirectory,
      tempPrefix: tempPrefix,
      fullSync: true
    )
    try renameTempFile(tmpURL, to: destinationURL, fullSyncDirectory: true)
  }

  static func syncDirectoryBestEffort(_ directory: URL) {
    let dirFD = directory.path.withCString { path in
      Foundation.open(path, O_RDONLY | O_CLOEXEC)
    }
    if dirFD >= 0 {
      _ = fcntl(dirFD, F_FULLFSYNC)
      close(dirFD)
    }
  }

  static func posixError(path: String) -> NSError {
    NSError(
      domain: NSPOSIXErrorDomain,
      code: Int(errno),
      userInfo: [
        NSLocalizedDescriptionKey: String(cString: strerror(errno)),
        NSFilePathErrorKey: path,
      ]
    )
  }
}
