import Foundation
import os

/// The process that recorded a diagnostic entry.
public enum DiagnosticProcess: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
  case app
  case keyboard
  case widgets

  public var filePrefix: String { rawValue }

  public var displayName: String {
    switch self {
    case .app: "App"
    case .keyboard: "Keyboard"
    case .widgets: "Widgets"
    }
  }
}

/// The subsystem that emitted a diagnostic entry.
public enum DiagnosticSubsystem: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
  case audio
  case speech
  case polish
  case eg1
  case keyboard
  case ipc
  case memory
  case widget
}

/// Closed set of diagnostic lifecycle events.
public enum DiagnosticEvent: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
  case sessionStart
  case firstAudio
  case asrFinished
  case polishFinished
  case polishFallback
  case eg1Loaded
  case eg1Unloaded
  case memoryWarning
  case keyboardOpen
  case routeChanged
}

/// Closed set of error/fallback codes; never accepts free-form strings.
public enum DiagnosticProblemCode: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
  // DictationSession.Problem
  case cannotRecord
  case notEnoughMemory
  case microphoneRefused
  case microphoneSilent
  case nothingHeard
  case languageNotReady
  case languageNotSupported
  case transcriptionFailed

  // CloudPolishFallbackReason
  case emptyInput
  case invalidConfiguration
  case apiKeyMissing
  case apiKeyUnreadable
  case apiKeyRejected
  case accessDenied
  case modelUnavailable
  case rateLimited
  case outOfCredits
  case inputTooLong
  case contentBlocked
  case outputTruncated
  case emptyResponse
  case badRequest
  case redirectBlocked
  case providerServerError
  case timedOut
  case cancelled
  case networkError
  case invalidResponse
  case outputRejected

  // KeychainError
  case keychainInvalidConfiguration
  case keychainEmptyKey
  case keychainInteractionNotAllowed
  case keychainMissingEntitlement
  case keychainCorruptData
  case keychainOperationFailed

  // Operational fallbacks
  case eg1PrepareFailed
  case eg1CircuitBroken
  case fullAccessOff
  case audioSessionFailed
  case storageError

  public init(fallbackReason: CloudPolishFallbackReason) {
    switch fallbackReason {
    case .emptyInput: self = .emptyInput
    case .invalidConfiguration: self = .invalidConfiguration
    case .apiKeyMissing: self = .apiKeyMissing
    case .apiKeyUnreadable: self = .apiKeyUnreadable
    case .apiKeyRejected: self = .apiKeyRejected
    case .accessDenied: self = .accessDenied
    case .modelUnavailable: self = .modelUnavailable
    case .rateLimited: self = .rateLimited
    case .outOfCredits: self = .outOfCredits
    case .inputTooLong: self = .inputTooLong
    case .contentBlocked: self = .contentBlocked
    case .outputTruncated: self = .outputTruncated
    case .emptyResponse: self = .emptyResponse
    case .badRequest: self = .badRequest
    case .redirectBlocked: self = .redirectBlocked
    case .providerServerError: self = .providerServerError
    case .timedOut: self = .timedOut
    case .cancelled: self = .cancelled
    case .networkError: self = .networkError
    case .invalidResponse: self = .invalidResponse
    case .outputRejected: self = .outputRejected
    }
  }

  public init(keychainError: KeychainError) {
    switch keychainError {
    case .invalidConfiguration: self = .keychainInvalidConfiguration
    case .emptyKey: self = .keychainEmptyKey
    case .interactionNotAllowed: self = .keychainInteractionNotAllowed
    case .missingEntitlement: self = .keychainMissingEntitlement
    case .corruptData: self = .keychainCorruptData
    case .operationFailed: self = .keychainOperationFailed
    }
  }
}

/// Strictly numeric diagnostic measurements; contains zero string fields.
public struct DiagnosticMetrics: Codable, Equatable, Hashable, Sendable {
  public var durationMs: Int?
  public var bytes: Int?
  public var freeMB: Int?
  public var footprintMB: Int?
  public var statusCode: Int?
  public var osStatus: Int32?

  public init(
    durationMs: Int? = nil,
    bytes: Int? = nil,
    freeMB: Int? = nil,
    footprintMB: Int? = nil,
    statusCode: Int? = nil,
    osStatus: Int32? = nil
  ) {
    self.durationMs = durationMs
    self.bytes = bytes
    self.freeMB = freeMB
    self.footprintMB = footprintMB
    self.statusCode = statusCode
    self.osStatus = osStatus
  }

  public var isEmpty: Bool {
    durationMs == nil && bytes == nil && freeMB == nil && footprintMB == nil
      && statusCode == nil && osStatus == nil
  }
}

/// Privacy-safe local diagnostic entry containing only closed enums, numbers, and a timestamp.
public struct DiagnosticLogEntry: Codable, Equatable, Hashable, Sendable {
  public let ts: Date
  public let process: DiagnosticProcess
  public let subsystem: DiagnosticSubsystem
  public let event: DiagnosticEvent
  public let problem: DiagnosticProblemCode?
  public let metrics: DiagnosticMetrics

  public init(
    ts: Date = Date(),
    process: DiagnosticProcess,
    subsystem: DiagnosticSubsystem,
    event: DiagnosticEvent,
    problem: DiagnosticProblemCode? = nil,
    metrics: DiagnosticMetrics = DiagnosticMetrics()
  ) {
    self.ts = ts
    self.process = process
    self.subsystem = subsystem
    self.event = event
    self.problem = problem
    self.metrics = metrics
  }

  private enum CodingKeys: String, CodingKey {
    case ts
    case process
    case subsystem
    case event
    case problem
    case metrics
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let rawTS = try container.decode(String.self, forKey: .ts)
    guard let parsedTS = Self.decodeISO8601(rawTS) else {
      throw DecodingError.dataCorruptedError(
        forKey: .ts,
        in: container,
        debugDescription: "Invalid ISO-8601 timestamp"
      )
    }
    ts = parsedTS
    process = try container.decode(DiagnosticProcess.self, forKey: .process)
    subsystem = try container.decode(DiagnosticSubsystem.self, forKey: .subsystem)
    event = try container.decode(DiagnosticEvent.self, forKey: .event)
    problem = try container.decodeIfPresent(DiagnosticProblemCode.self, forKey: .problem)
    metrics =
      try container.decodeIfPresent(DiagnosticMetrics.self, forKey: .metrics)
      ?? DiagnosticMetrics()
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(Self.encodeISO8601(ts), forKey: .ts)
    try container.encode(process, forKey: .process)
    try container.encode(subsystem, forKey: .subsystem)
    try container.encode(event, forKey: .event)
    try container.encodeIfPresent(problem, forKey: .problem)
    if !metrics.isEmpty {
      try container.encode(metrics, forKey: .metrics)
    }
  }

  private static func encodeISO8601(_ date: Date) -> String {
    date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
  }

  private static func decodeISO8601(_ raw: String) -> Date? {
    if let parsed = try? Date(
      raw,
      strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    ) {
      return parsed
    }
    return try? Date(
      raw,
      strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: false)
    )
  }
}

/// Opt-in preference store in App Group `UserDefaults` (off by default).
public struct DiagnosticLogSettingsStore: Sendable {
  public static let enabledKey = "diagnosticLog.enabled"

  // `UserDefaults` is documented thread-safe by Apple across threads and queues.
  nonisolated(unsafe) private let defaults: UserDefaults?
  private let directoryURL: URL?

  public init(defaults: UserDefaults?, directoryURL: URL? = nil) {
    self.defaults = defaults
    self.directoryURL = directoryURL
  }

  public init?(appGroup: String) {
    let trimmed = appGroup.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      let defaults = UserDefaults(suiteName: trimmed)
    else {
      return nil
    }
    self.init(
      defaults: defaults,
      directoryURL: DiagnosticLogStore.defaultDirectoryURL(appGroup: trimmed)
    )
  }

  /// Fast-path gate for extensions: returns `false` immediately when `!hasFullAccess`
  /// without touching `UserDefaults` or App Group containers.
  public static func isEnabled(appGroup: String, hasFullAccess: Bool = true) -> Bool {
    guard hasFullAccess else { return false }
    let trimmed = appGroup.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      let defaults = UserDefaults(suiteName: trimmed)
    else {
      return false
    }
    return defaults.bool(forKey: enabledKey)
  }

  public var isEnabled: Bool {
    defaults?.bool(forKey: Self.enabledKey) ?? false
  }

  /// Persists the setting and immediately purges all per-process files under cross-process lock
  /// when turned off.
  public func setEnabled(_ enabled: Bool) throws {
    guard let defaults else {
      throw CocoaError(.fileNoSuchFile)
    }
    defaults.set(enabled, forKey: Self.enabledKey)
    if !enabled {
      DiagnosticLog.flush()
      if let directoryURL {
        try DiagnosticLogStore(directoryURL: directoryURL).purgeAll()
      }
    }
  }
}

/// Manages per-process rotating NDJSON log files inside `Library/Caches/EnviousWispr/DiagnosticLogs/`
/// serialized across processes with a sibling `flock` lock file.
public struct DiagnosticLogStore: Sendable {
  public static let maxFileBytes = 128 * 1024
  public static let maxTotalBytes = 640 * 1024

  private static let lockActivityReason = "EnviousWisprCore.DiagnosticLogStore.lock"

  public enum FileSlot: String, CaseIterable, Sendable {
    case current
    case prev
  }

  public static var allFileNames: [String] {
    DiagnosticProcess.allCases.flatMap { process in
      FileSlot.allCases.map { slot in "\(process.filePrefix)-\(slot.rawValue).ndjson" }
    }
  }

  public static func defaultDirectoryURL(in containerURL: URL) -> URL {
    containerURL
      .appendingPathComponent("Library", isDirectory: true)
      .appendingPathComponent("Caches", isDirectory: true)
      .appendingPathComponent("EnviousWispr", isDirectory: true)
      .appendingPathComponent("DiagnosticLogs", isDirectory: true)
  }

  public static func defaultDirectoryURL(appGroup: String) -> URL? {
    let trimmed = appGroup.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: trimmed
      )
    else {
      return nil
    }
    return defaultDirectoryURL(in: container)
  }

  public let directoryURL: URL

  public init(directoryURL: URL) {
    self.directoryURL = directoryURL
  }

  public init?(appGroup: String) {
    guard let dir = Self.defaultDirectoryURL(appGroup: appGroup) else {
      return nil
    }
    self.init(directoryURL: dir)
  }

  public var lockURL: URL {
    directoryURL.deletingLastPathComponent().appendingPathComponent(".diagnostic-log.lock")
  }

  public func fileURL(for process: DiagnosticProcess, slot: FileSlot) -> URL {
    directoryURL.appendingPathComponent("\(process.filePrefix)-\(slot.rawValue).ndjson")
  }

  private var hasStateOrLock: Bool {
    let fm = FileManager.default
    return fm.fileExists(atPath: directoryURL.path) || fm.fileExists(atPath: lockURL.path)
  }

  /// Appends an entry under cross-process `flock`, re-checking `isEnabled` inside the lock
  /// before creating `DiagnosticLogs/` or opening any log file.
  public func append(
    _ entry: DiagnosticLogEntry,
    isEnabled: @escaping @Sendable () -> Bool = { true }
  ) throws {
    guard isEnabled() else { return }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    var encoded = try encoder.encode(entry)
    encoded.append(0x0A)
    let lineData = encoded
    guard lineData.count <= Self.maxFileBytes else { return }

    try DurableFileIO.prepareDirectory(at: lockURL.deletingLastPathComponent())

    try DurableFileIO.withExclusiveLock(
      lockURL: lockURL,
      activityReason: Self.lockActivityReason
    ) {
      guard isEnabled() else { return }
      try DurableFileIO.prepareDirectory(at: directoryURL, excludeFromBackup: true)

      let currentURL = fileURL(for: entry.process, slot: .current)
      let prevURL = fileURL(for: entry.process, slot: .prev)
      let currentSize = Self.fileSize(at: currentURL)

      if currentSize > 0 && currentSize + lineData.count > Self.maxFileBytes {
        if Foundation.rename(currentURL.path, prevURL.path) != 0 {
          throw DurableFileIO.posixError(path: prevURL.path)
        }
      }

      enforceTotalCapBeforeWrite(
        addingBytes: lineData.count,
        preferredKeepPrev: prevURL
      )
      guard currentTotalBytes() + lineData.count <= Self.maxTotalBytes else {
        return
      }

      let fd = currentURL.path.withCString { path in
        Foundation.open(path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o600)
      }
      guard fd >= 0 else {
        throw DurableFileIO.posixError(path: currentURL.path)
      }
      do {
        try Self.writeAll(fd: fd, data: lineData, path: currentURL.path)
      } catch {
        close(fd)
        throw error
      }
      close(fd)
      DurableFileIO.applyFileProtectionBestEffort(at: currentURL)
    }
  }

  /// Reads all per-process files under cross-process `flock`, ignoring corrupt/truncated lines,
  /// and sorts chronologically.
  public func readEntries() -> [DiagnosticLogEntry] {
    guard hasStateOrLock else { return [] }
    return
      (try? DurableFileIO.withExclusiveLock(
        lockURL: lockURL,
        activityReason: Self.lockActivityReason
      ) {
        readEntriesUnlocked()
      }) ?? []
  }

  public func totalBytes() -> Int {
    guard hasStateOrLock else { return 0 }
    return
      (try? DurableFileIO.withExclusiveLock(
        lockURL: lockURL,
        activityReason: Self.lockActivityReason
      ) {
        currentTotalBytes()
      }) ?? 0
  }

  public func purgeAll() throws {
    guard hasStateOrLock else { return }
    try DurableFileIO.prepareDirectory(at: lockURL.deletingLastPathComponent())
    try DurableFileIO.withExclusiveLock(
      lockURL: lockURL,
      activityReason: Self.lockActivityReason
    ) {
      let fileManager = FileManager.default
      for name in Self.allFileNames {
        let url = directoryURL.appendingPathComponent(name)
        do {
          try fileManager.removeItem(at: url)
        } catch let error as NSError
          where error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError
        {
          continue
        }
      }
      if let remaining = try? fileManager.contentsOfDirectory(atPath: directoryURL.path),
        remaining.isEmpty
      {
        try? fileManager.removeItem(at: directoryURL)
      }
    }
  }

  public static func formatNDJSON(_ entries: [DiagnosticLogEntry]) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let lines = entries.compactMap { entry -> String? in
      guard let data = try? encoder.encode(entry) else { return nil }
      return String(data: data, encoding: .utf8)
    }
    return lines.joined(separator: "\n")
  }

  public static func formatSummaryLine(_ entry: DiagnosticLogEntry) -> String {
    let time = entry.ts.formatted(
      .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)
        .secondFraction(.fractional(3))
    )
    var parts = [
      time,
      entry.process.rawValue,
      "\(entry.subsystem.rawValue).\(entry.event.rawValue)",
    ]
    if let problem = entry.problem {
      parts.append("problem=\(problem.rawValue)")
    }
    if let durationMs = entry.metrics.durationMs {
      parts.append("\(durationMs)ms")
    }
    if let bytes = entry.metrics.bytes {
      parts.append("\(bytes)B")
    }
    if let freeMB = entry.metrics.freeMB {
      parts.append("free=\(freeMB)MB")
    }
    if let footprintMB = entry.metrics.footprintMB {
      parts.append("mem=\(footprintMB)MB")
    }
    if let statusCode = entry.metrics.statusCode {
      parts.append("http=\(statusCode)")
    }
    if let osStatus = entry.metrics.osStatus {
      parts.append("os=\(osStatus)")
    }
    return parts.joined(separator: " ")
  }

  private func readEntriesUnlocked() -> [DiagnosticLogEntry] {
    guard FileManager.default.fileExists(atPath: directoryURL.path) else {
      return []
    }

    let decoder = JSONDecoder()
    var indexed: [(order: Int, entry: DiagnosticLogEntry)] = []
    var order = 0

    for process in DiagnosticProcess.allCases {
      for slot in [FileSlot.prev, FileSlot.current] {
        let url = fileURL(for: process, slot: slot)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { continue }
        for lineSlice in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
          if let decoded = try? decoder.decode(DiagnosticLogEntry.self, from: Data(lineSlice)) {
            indexed.append((order: order, entry: decoded))
            order += 1
          }
        }
      }
    }

    indexed.sort { lhs, rhs in
      if lhs.entry.ts != rhs.entry.ts {
        return lhs.entry.ts < rhs.entry.ts
      }
      return lhs.order < rhs.order
    }
    return indexed.map(\.entry)
  }

  private func currentTotalBytes() -> Int {
    Self.allFileNames.reduce(0) { sum, name in
      sum + Self.fileSize(at: directoryURL.appendingPathComponent(name))
    }
  }

  private func enforceTotalCapBeforeWrite(addingBytes: Int, preferredKeepPrev: URL) {
    var total = currentTotalBytes()
    guard total + addingBytes > Self.maxTotalBytes else { return }

    let prevFiles = DiagnosticProcess.allCases
      .map { fileURL(for: $0, slot: .prev) }
      .sorted { lhs, rhs in
        if lhs == preferredKeepPrev { return false }
        if rhs == preferredKeepPrev { return true }
        return lhs.lastPathComponent < rhs.lastPathComponent
      }

    for url in prevFiles {
      let size = Self.fileSize(at: url)
      guard size > 0 else { continue }
      _ = url.path.withCString { Foundation.unlink($0) }
      total = currentTotalBytes()
      if total + addingBytes <= Self.maxTotalBytes {
        break
      }
    }
  }

  private static func fileSize(at url: URL) -> Int {
    let fd = url.path.withCString { path in
      Foundation.open(path, O_RDONLY | O_CLOEXEC)
    }
    guard fd >= 0 else { return 0 }
    defer { close(fd) }
    let endOffset = lseek(fd, 0, SEEK_END)
    guard endOffset > 0 else { return 0 }
    return Int(min(endOffset, off_t(Int.max)))
  }

  private static func writeAll(fd: Int32, data: Data, path: String) throws {
    try data.withUnsafeBytes { rawBuffer in
      guard let base = rawBuffer.baseAddress else { return }
      var writtenTotal = 0
      while writtenTotal < rawBuffer.count {
        let written = Foundation.write(
          fd,
          base.advanced(by: writtenTotal),
          rawBuffer.count - writtenTotal
        )
        if written > 0 {
          writtenTotal += written
        } else if written == -1 && errno == EINTR {
          continue
        } else {
          throw DurableFileIO.posixError(path: path)
        }
      }
    }
  }
}

/// Zero-allocation fast-path logger gated on `hasFullAccess` and `DiagnosticLogSettingsStore`.
public enum DiagnosticLog: Sendable {
  private static let queue = DispatchQueue(
    label: "com.enviouswispr.ios.diagnostic-log",
    qos: .utility
  )

  public static func recordIfEnabled(
    appGroup: String,
    hasFullAccess: Bool = true,
    process: DiagnosticProcess,
    subsystem: DiagnosticSubsystem,
    event: DiagnosticEvent,
    problem: DiagnosticProblemCode? = nil,
    metrics: DiagnosticMetrics = DiagnosticMetrics()
  ) {
    guard hasFullAccess else { return }
    let trimmed = appGroup.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    recordIfEnabled(
      hasFullAccess: true,
      isEnabled: {
        DiagnosticLogSettingsStore.isEnabled(appGroup: trimmed, hasFullAccess: true)
      },
      directoryURL: {
        DiagnosticLogStore.defaultDirectoryURL(appGroup: trimmed)
      },
      process: process,
      subsystem: subsystem,
      event: event,
      problem: problem,
      metrics: metrics
    )
  }

  package static func recordIfEnabled(
    hasFullAccess: Bool = true,
    isEnabled: @escaping @Sendable () -> Bool,
    directoryURL: @escaping @Sendable () -> URL?,
    process: DiagnosticProcess,
    subsystem: DiagnosticSubsystem,
    event: DiagnosticEvent,
    problem: DiagnosticProblemCode? = nil,
    metrics: DiagnosticMetrics = DiagnosticMetrics()
  ) {
    guard hasFullAccess, isEnabled() else { return }
    let entry = DiagnosticLogEntry(
      ts: Date(),
      process: process,
      subsystem: subsystem,
      event: event,
      problem: problem,
      metrics: metrics
    )
    queue.async {
      guard isEnabled(), let dir = directoryURL() else { return }
      try? DiagnosticLogStore(directoryURL: dir).append(entry, isEnabled: isEnabled)
    }
  }

  public static func flush() {
    queue.sync {}
  }
}
