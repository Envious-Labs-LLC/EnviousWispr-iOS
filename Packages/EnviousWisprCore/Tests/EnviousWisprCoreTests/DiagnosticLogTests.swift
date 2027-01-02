import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("DiagnosticLog")
struct DiagnosticLogTests {
  private func withWorkspace(_ body: (URL, UserDefaults, String) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("diag-log-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let suiteName = "com.enviouswispr.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: root)
    }
    try body(root, defaults, suiteName)
  }

  @Test("schema contains zero arbitrary String fields and round-trips closed enums and metrics")
  func schemaHasNoArbitraryStringsAndRoundTrips() throws {
    let metrics = DiagnosticMetrics(
      durationMs: 420,
      bytes: 16_384,
      freeMB: 140,
      footprintMB: 33,
      statusCode: 200,
      osStatus: -25300
    )
    let timestamp = Date(timeIntervalSince1970: 1_767_336_094.125)
    let entry = DiagnosticLogEntry(
      ts: timestamp,
      process: .keyboard,
      subsystem: .eg1,
      event: .eg1Loaded,
      problem: .notEnoughMemory,
      metrics: metrics
    )

    for child in Mirror(reflecting: entry).children {
      #expect(!(child.value is String), "Unexpected String property: \(child.label ?? "")")
    }
    for child in Mirror(reflecting: entry.metrics).children {
      #expect(!(child.value is String), "Unexpected String metric: \(child.label ?? "")")
    }

    let encoded = DiagnosticLogStore.formatNDJSON([entry])
    let data = try #require(encoded.data(using: .utf8))
    let decoded = try JSONDecoder().decode(DiagnosticLogEntry.self, from: data)
    #expect(decoded.process == .keyboard)
    #expect(decoded.subsystem == .eg1)
    #expect(decoded.event == .eg1Loaded)
    #expect(decoded.problem == .notEnoughMemory)
    #expect(decoded.metrics == metrics)
    #expect(abs(decoded.ts.timeIntervalSince1970 - timestamp.timeIntervalSince1970) < 0.002)

    // Verify all CloudPolishFallbackReason and KeychainError cases map cleanly.
    let reasons: [CloudPolishFallbackReason] = [
      .emptyInput, .invalidConfiguration, .apiKeyMissing, .apiKeyUnreadable, .apiKeyRejected,
      .accessDenied, .modelUnavailable, .rateLimited, .outOfCredits, .inputTooLong,
      .contentBlocked, .outputTruncated, .emptyResponse, .badRequest, .redirectBlocked,
      .providerServerError, .timedOut, .cancelled, .networkError, .invalidResponse,
      .outputRejected,
    ]
    for reason in reasons {
      let mapped = DiagnosticProblemCode(fallbackReason: reason)
      #expect(mapped.rawValue == reason.rawValue)
    }

    let keychainErrors: [KeychainError] = [
      .invalidConfiguration, .emptyKey, .interactionNotAllowed, .missingEntitlement,
      .corruptData, .operationFailed(-25300),
    ]
    #expect(Set(keychainErrors.map(DiagnosticProblemCode.init(keychainError:))).count == 6)
  }

  @Test("off by default and Full Access gate create zero files when disabled or denied")
  func offByDefaultAndFullAccessGate() throws {
    try withWorkspace { root, defaults, _ in
      let logsDir = DiagnosticLogStore.defaultDirectoryURL(in: root)
      let settings = DiagnosticLogSettingsStore(defaults: defaults, directoryURL: logsDir)
      #expect(settings.isEnabled == false)

      // Disabled: creates zero directory or files.
      DiagnosticLog.recordIfEnabled(
        defaults: defaults,
        directoryURL: logsDir,
        hasFullAccess: true,
        process: .app,
        subsystem: .audio,
        event: .sessionStart
      )
      DiagnosticLog.flush()
      #expect(!FileManager.default.fileExists(atPath: logsDir.path))

      // Enabled, but Full Access OFF in keyboard: still creates zero directory or files.
      try settings.setEnabled(true)
      #expect(settings.isEnabled == true)
      DiagnosticLog.recordIfEnabled(
        defaults: defaults,
        directoryURL: logsDir,
        hasFullAccess: false,
        process: .keyboard,
        subsystem: .keyboard,
        event: .keyboardOpen
      )
      DiagnosticLog.flush()
      #expect(!FileManager.default.fileExists(atPath: logsDir.path))
      #expect(DiagnosticLogSettingsStore.isEnabled(appGroup: "", hasFullAccess: false) == false)

      // Enabled and Full Access ON: writes entry cleanly.
      DiagnosticLog.recordIfEnabled(
        defaults: defaults,
        directoryURL: logsDir,
        hasFullAccess: true,
        process: .keyboard,
        subsystem: .keyboard,
        event: .keyboardOpen,
        metrics: DiagnosticMetrics(freeMB: 130, footprintMB: 22)
      )
      DiagnosticLog.flush()
      let store = DiagnosticLogStore(directoryURL: logsDir)
      let entries = store.readEntries()
      #expect(entries.count == 1)
      #expect(entries.first?.process == .keyboard)
      #expect(entries.first?.metrics.freeMB == 130)
    }
  }

  @Test("log directory is marked excluded from iPhone backups")
  func directoryIsExcludedFromBackup() throws {
    try withWorkspace { root, _, _ in
      let logsDir = DiagnosticLogStore.defaultDirectoryURL(in: root)
      let store = DiagnosticLogStore(directoryURL: logsDir)
      try store.append(
        DiagnosticLogEntry(
          process: .app,
          subsystem: .speech,
          event: .asrFinished,
          metrics: DiagnosticMetrics(durationMs: 850)
        )
      )

      let values = try URL(fileURLWithPath: logsDir.path)
        .resourceValues(forKeys: [.isExcludedFromBackupKey])
      #expect(values.isExcludedFromBackup == true)
    }
  }

  @Test("per-process 128 KB rotation and 640 KB total cap across all processes")
  func perProcessRotationAndTotalCap() throws {
    try withWorkspace { root, _, _ in
      let logsDir = DiagnosticLogStore.defaultDirectoryURL(in: root)
      let store = DiagnosticLogStore(directoryURL: logsDir)
      let baseTime = Date(timeIntervalSince1970: 1_767_336_000)

      // Write ~180 KB into .app so it rotates app-current -> app-prev cleanly.
      for index in 0..<1_400 {
        try store.append(
          DiagnosticLogEntry(
            ts: baseTime.addingTimeInterval(Double(index) * 0.001),
            process: .app,
            subsystem: .polish,
            event: .polishFinished,
            problem: .timedOut,
            metrics: DiagnosticMetrics(durationMs: index, bytes: 4096, statusCode: 200)
          )
        )
      }

      let appCurrent = store.fileURL(for: .app, slot: .current)
      let appPrev = store.fileURL(for: .app, slot: .prev)
      #expect(FileManager.default.fileExists(atPath: appCurrent.path))
      #expect(FileManager.default.fileExists(atPath: appPrev.path))

      let appCurrentSize = try Data(contentsOf: appCurrent).count
      let appPrevSize = try Data(contentsOf: appPrev).count
      #expect(appCurrentSize > 0 && appCurrentSize <= DiagnosticLogStore.maxFileBytes)
      #expect(appPrevSize > 0 && appPrevSize <= DiagnosticLogStore.maxFileBytes)

      // Fill keyboard and widgets past 640 KB aggregate demand.
      for process in [DiagnosticProcess.keyboard, .widgets] {
        for index in 0..<1_600 {
          try store.append(
            DiagnosticLogEntry(
              ts: baseTime.addingTimeInterval(10.0 + Double(index) * 0.001),
              process: process,
              subsystem: process == .keyboard ? .eg1 : .widget,
              event: process == .keyboard ? .eg1Unloaded : .sessionStart,
              problem: .notEnoughMemory,
              metrics: DiagnosticMetrics(
                durationMs: index,
                bytes: 8192,
                freeMB: 96,
                footprintMB: 48
              )
            )
          )
        }
      }

      #expect(store.totalBytes() <= DiagnosticLogStore.maxTotalBytes)
      for name in DiagnosticLogStore.allFileNames {
        let url = logsDir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) {
          let size = try Data(contentsOf: url).count
          #expect(size <= DiagnosticLogStore.maxFileBytes, "\(name) exceeded 128 KB")
        }
      }
    }
  }

  @Test("turning off immediately purges all per-process files")
  func turningOffPurgesAllFiles() throws {
    try withWorkspace { root, defaults, _ in
      let logsDir = DiagnosticLogStore.defaultDirectoryURL(in: root)
      let settings = DiagnosticLogSettingsStore(defaults: defaults, directoryURL: logsDir)
      let store = DiagnosticLogStore(directoryURL: logsDir)
      try settings.setEnabled(true)

      for process in DiagnosticProcess.allCases {
        let currentURL = store.fileURL(for: process, slot: .current)
        let prevURL = store.fileURL(for: process, slot: .prev)
        try store.append(
          DiagnosticLogEntry(process: process, subsystem: .ipc, event: .sessionStart)
        )
        try Data("{\"ts\":\"2027-01-02T00:00:00.000Z\"}\n".utf8).write(to: prevURL)
        #expect(FileManager.default.fileExists(atPath: currentURL.path))
        #expect(FileManager.default.fileExists(atPath: prevURL.path))
      }

      try settings.setEnabled(false)
      #expect(settings.isEnabled == false)
      #expect(store.totalBytes() == 0)
      #expect(store.readEntries().isEmpty)
      for name in DiagnosticLogStore.allFileNames {
        #expect(!FileManager.default.fileExists(atPath: logsDir.appendingPathComponent(name).path))
      }
    }
  }

  @Test("merged reader sorts chronologically across processes and ignores truncated trailing lines")
  func mergedReaderSortsChronologicallyAndIgnoresCorruptLines() throws {
    try withWorkspace { root, _, _ in
      let logsDir = DiagnosticLogStore.defaultDirectoryURL(in: root)
      let store = DiagnosticLogStore(directoryURL: logsDir)
      let t0 = Date(timeIntervalSince1970: 1_767_336_000.000)

      try store.append(
        DiagnosticLogEntry(
          ts: t0.addingTimeInterval(0.300),
          process: .keyboard,
          subsystem: .eg1,
          event: .eg1Loaded
        )
      )
      try store.append(
        DiagnosticLogEntry(
          ts: t0.addingTimeInterval(0.100),
          process: .app,
          subsystem: .audio,
          event: .sessionStart
        )
      )
      try store.append(
        DiagnosticLogEntry(
          ts: t0.addingTimeInterval(0.200),
          process: .widgets,
          subsystem: .widget,
          event: .firstAudio
        )
      )
      try store.append(
        DiagnosticLogEntry(
          ts: t0.addingTimeInterval(0.400),
          process: .app,
          subsystem: .polish,
          event: .polishFallback,
          problem: .rateLimited,
          metrics: DiagnosticMetrics(statusCode: 429)
        )
      )

      // Simulate Jetsam kill mid-write leaving an incomplete trailing line + invalid UTF-8.
      let keyboardURL = store.fileURL(for: .keyboard, slot: .current)
      var raw = try Data(contentsOf: keyboardURL)
      raw.append(Data("{\"event\":\"eg1Unloaded\",\"pro".utf8))
      raw.append(contentsOf: [0xFF, 0xFE])
      try raw.write(to: keyboardURL)

      let merged = store.readEntries()
      #expect(merged.count == 4)
      #expect(merged.map(\.process) == [.app, .widgets, .keyboard, .app])
      #expect(merged.map(\.event) == [.sessionStart, .firstAudio, .eg1Loaded, .polishFallback])
      #expect(merged.last?.problem == .rateLimited)
      #expect(merged.last?.metrics.statusCode == 429)
    }
  }

  @Test("concurrent intra-process appends produce valid NDJSON without line tearing")
  func concurrentAppendsSerializeCleanly() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("diag-concurrent-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let store = DiagnosticLogStore(directoryURL: DiagnosticLogStore.defaultDirectoryURL(in: root))
    let baseTime = Date(timeIntervalSince1970: 1_767_336_100)

    try await withThrowingTaskGroup(of: Void.self) { group in
      for index in 0..<40 {
        group.addTask {
          try store.append(
            DiagnosticLogEntry(
              ts: baseTime.addingTimeInterval(Double(index) * 0.001),
              process: .app,
              subsystem: .memory,
              event: .memoryWarning,
              metrics: DiagnosticMetrics(footprintMB: 30 + index)
            )
          )
        }
      }
      try await group.waitForAll()
    }

    let entries = store.readEntries()
    #expect(entries.count == 40)
    let firstEntry = try #require(entries.first)
    #expect(firstEntry.metrics.footprintMB == 30)
  }
}
