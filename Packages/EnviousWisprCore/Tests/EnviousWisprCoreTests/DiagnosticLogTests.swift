import Foundation
import Testing
import os

@testable import EnviousWisprCore

private struct TestDefaultsBox: @unchecked Sendable {
  let defaults: UserDefaults
}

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

  @Test("off by default and Full Access gate create zero files or directories")
  func offByDefaultAndFullAccessGate() throws {
    try withWorkspace { root, defaults, _ in
      let logsDir = DiagnosticLogStore.defaultDirectoryURL(in: root)
      let store = DiagnosticLogStore(directoryURL: logsDir)
      let settings = DiagnosticLogSettingsStore(defaults: defaults, directoryURL: logsDir)
      let box = TestDefaultsBox(defaults: defaults)
      let isEnabled: @Sendable () -> Bool = {
        box.defaults.bool(forKey: DiagnosticLogSettingsStore.enabledKey)
      }
      #expect(settings.isEnabled == false)

      // Disabled: creates zero directories or files anywhere in root.
      DiagnosticLog.recordIfEnabled(
        hasFullAccess: true,
        isEnabled: isEnabled,
        directoryURL: { logsDir },
        process: .app,
        subsystem: .audio,
        event: .sessionStart
      )
      DiagnosticLog.flush()
      #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)

      // Enabled, but Full Access OFF in keyboard: creates zero directories or files.
      try settings.setEnabled(true)
      #expect(settings.isEnabled == true)
      DiagnosticLog.recordIfEnabled(
        hasFullAccess: false,
        isEnabled: isEnabled,
        directoryURL: { logsDir },
        process: .keyboard,
        subsystem: .keyboard,
        event: .keyboardOpen
      )
      DiagnosticLog.flush()
      #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
      #expect(DiagnosticLogSettingsStore.isEnabled(appGroup: "", hasFullAccess: false) == false)

      // Enabled and Full Access ON: writes entry cleanly.
      DiagnosticLog.recordIfEnabled(
        hasFullAccess: true,
        isEnabled: isEnabled,
        directoryURL: { logsDir },
        process: .keyboard,
        subsystem: .keyboard,
        event: .keyboardOpen,
        metrics: DiagnosticMetrics(freeMB: 130, footprintMB: 22)
      )
      DiagnosticLog.flush()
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

  @Test("disabled re-check inside lock prevents resurrection after setEnabled(false)")
  func disabledReCheckInsideLockPreventsResurrection() throws {
    try withWorkspace { root, defaults, _ in
      let logsDir = DiagnosticLogStore.defaultDirectoryURL(in: root)
      let settings = DiagnosticLogSettingsStore(defaults: defaults, directoryURL: logsDir)
      let store = DiagnosticLogStore(directoryURL: logsDir)
      let box = TestDefaultsBox(defaults: defaults)
      let isEnabled: @Sendable () -> Bool = {
        box.defaults.bool(forKey: DiagnosticLogSettingsStore.enabledKey)
      }

      #expect(store.lockURL.deletingLastPathComponent() == logsDir.deletingLastPathComponent())

      try settings.setEnabled(true)
      try store.append(
        DiagnosticLogEntry(process: .app, subsystem: .audio, event: .sessionStart),
        isEnabled: isEnabled
      )

      // Simulate a second process (Keyboard) that already passed its outer enabled check
      // before the App toggled logging OFF and purged DiagnosticLogs/.
      let outerSawEnabled = isEnabled()
      #expect(outerSawEnabled == true)

      try settings.setEnabled(false)
      #expect(!FileManager.default.fileExists(atPath: logsDir.path))

      // Delayed append runs after purge; locked re-check must abort with zero resurrection.
      try store.append(
        DiagnosticLogEntry(process: .keyboard, subsystem: .keyboard, event: .keyboardOpen),
        isEnabled: isEnabled
      )

      #expect(store.readEntries().isEmpty)
      #expect(store.totalBytes() == 0)
      #expect(!FileManager.default.fileExists(atPath: logsDir.path))
    }
  }

  @Test("concurrent appends racing with setEnabled(false) never resurrect files")
  func concurrentAppendRacingSetEnabledFalseNeverResurrects() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("diag-race-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let suiteName = "com.enviouswispr.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: root)
    }

    let logsDir = DiagnosticLogStore.defaultDirectoryURL(in: root)
    let settings = DiagnosticLogSettingsStore(defaults: defaults, directoryURL: logsDir)
    let store = DiagnosticLogStore(directoryURL: logsDir)
    let box = TestDefaultsBox(defaults: defaults)
    let isEnabled: @Sendable () -> Bool = {
      box.defaults.bool(forKey: DiagnosticLogSettingsStore.enabledKey)
    }

    for round in 0..<20 {
      try settings.setEnabled(true)
      let outerPassed = OSAllocatedUnfairLock(initialState: 0)

      try await withThrowingTaskGroup(of: Void.self) { group in
        for worker in 0..<4 {
          group.addTask {
            let entry = DiagnosticLogEntry(
              process: worker.isMultiple(of: 2) ? .keyboard : .widgets,
              subsystem: .eg1,
              event: .eg1Loaded,
              metrics: DiagnosticMetrics(footprintMB: round + worker)
            )
            // First call simulates outer check passing while enabled; lock re-checks `isEnabled()`.
            try store.append(entry) {
              let count = outerPassed.withLock { state -> Int in
                state += 1
                return state
              }
              return count <= 4 ? true : isEnabled()
            }
          }
        }
        group.addTask {
          try settings.setEnabled(false)
        }
        try await group.waitForAll()
      }

      DiagnosticLog.flush()
      #expect(settings.isEnabled == false)
      #expect(store.readEntries().isEmpty)
      #expect(store.totalBytes() == 0)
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
