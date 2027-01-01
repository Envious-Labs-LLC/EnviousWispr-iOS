import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("AudioRetentionSettingsStore and SavedAudioWAV")
struct AudioRetentionSettingsTests {
  private func withFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
  }

  private func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
    let b0 = UInt16(data[offset])
    let b1 = UInt16(data[offset + 1]) << 8
    return b0 | b1
  }

  private func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
    let b0 = UInt32(data[offset])
    let b1 = UInt32(data[offset + 1]) << 8
    let b2 = UInt32(data[offset + 2]) << 16
    let b3 = UInt32(data[offset + 3]) << 24
    return b0 | b1 | b2 | b3
  }

  @Test("retention defaults to seven days when missing or damaged")
  func missingOrDamagedFileReadsAsSevenDays() throws {
    let initial = AudioRetentionSettings()
    #expect(initial.retention == .sevenDays)
    try withFolder { folder in
      let store = AudioRetentionSettingsStore(rootURL: folder)
      #expect(store.read() == AudioRetentionSettings(retention: .sevenDays))
      try Data("{ not json".utf8)
        .write(to: folder.appendingPathComponent("audio-retention.json"))
      #expect(store.read() == AudioRetentionSettings(retention: .sevenDays))
    }
  }

  @Test("unknown, missing, or invalid retention values default to seven days")
  func unknownOrInvalidRetentionDefaultsToSevenDays() throws {
    try withFolder { folder in
      let file = folder.appendingPathComponent("audio-retention.json")
      let store = AudioRetentionSettingsStore(rootURL: folder)

      try Data(#"{}"#.utf8).write(to: file)
      #expect(store.read().retention == .sevenDays)

      try Data(#"{"retention":90}"#.utf8).write(to: file)
      #expect(store.read().retention == .sevenDays)

      try Data(#"{"retention":"sevenDays"}"#.utf8).write(to: file)
      #expect(store.read().retention == .sevenDays)
    }
  }

  @Test("each written retention policy is read back from audio-retention.json")
  func writtenRetentionPoliciesRoundTrip() throws {
    try withFolder { folder in
      let store = AudioRetentionSettingsStore(rootURL: folder)
      for retention in AudioRetention.allCases {
        try store.write(AudioRetentionSettings(retention: retention))
        #expect(store.read() == AudioRetentionSettings(retention: retention))
        #expect(store.retentionInterval == retention.interval)
      }
      let fileURL = folder.appendingPathComponent("audio-retention.json")
      #expect(FileManager.default.fileExists(atPath: fileURL.path))
    }
  }

  @Test("retention intervals and nil store helper match day counts")
  func retentionIntervalsAndHelper() throws {
    #expect(AudioRetention.oneDay.rawValue == 1)
    #expect(AudioRetention.oneDay.interval == 86_400)
    #expect(AudioRetention.sevenDays.rawValue == 7)
    #expect(AudioRetention.sevenDays.interval == 7 * 86_400)
    #expect(AudioRetention.thirtyDays.rawValue == 30)
    #expect(AudioRetention.thirtyDays.interval == 30 * 86_400)

    #expect(AudioRetentionSettingsStore.retentionInterval(from: nil) == 7 * 86_400)
    #expect(AudioRetentionSettingsStore(appGroup: "   ") == nil)

    try withFolder { folder in
      let nested = folder.appendingPathComponent("sub/dir", isDirectory: true)
      let store = AudioRetentionSettingsStore(rootURL: nested)
      #expect(AudioRetentionSettingsStore.retentionInterval(from: store) == 7 * 86_400)
      try store.write(AudioRetentionSettings(retention: .thirtyDays))
      #expect(AudioRetentionSettingsStore.retentionInterval(from: store) == 30 * 86_400)
    }
  }

  @Test("WAV builder rejects empty or single-byte PCM")
  func wavBuilderRejectsShortPCM() {
    #expect(SavedAudioWAV.wavData(from: Data()) == nil)
    #expect(SavedAudioWAV.wavData(from: Data([0x7F])) == nil)
  }

  @Test("WAV builder writes valid 44-byte 16 kHz mono 16-bit RIFF header")
  func wavBuilderWritesValidHeader() throws {
    let pcm = Data((0..<320).map { UInt8($0 & 0xFF) })
    let wav = try #require(SavedAudioWAV.wavData(from: pcm))

    #expect(wav.count == 44 + pcm.count)
    #expect(String(decoding: wav[0..<4], as: UTF8.self) == "RIFF")
    #expect(readUInt32LE(wav, at: 4) == UInt32(36 + pcm.count))
    #expect(String(decoding: wav[8..<12], as: UTF8.self) == "WAVE")
    #expect(String(decoding: wav[12..<16], as: UTF8.self) == "fmt ")
    #expect(readUInt32LE(wav, at: 16) == 16)
    #expect(readUInt16LE(wav, at: 20) == 1)
    #expect(readUInt16LE(wav, at: 22) == 1)
    #expect(readUInt32LE(wav, at: 24) == 16_000)
    #expect(readUInt32LE(wav, at: 28) == 32_000)
    #expect(readUInt16LE(wav, at: 32) == 2)
    #expect(readUInt16LE(wav, at: 34) == 16)
    #expect(String(decoding: wav[36..<40], as: UTF8.self) == "data")
    #expect(readUInt32LE(wav, at: 40) == UInt32(pcm.count))
    #expect(Data(wav.dropFirst(44)) == pcm)
  }

  @Test("WAV builder truncates odd trailing byte cleanly to keep 16-bit frames aligned")
  func wavBuilderTruncatesOddTrailingByte() throws {
    let oddPCM = Data([0x11, 0x22, 0x33, 0x44, 0xFF])
    let wav = try #require(SavedAudioWAV.wavData(from: oddPCM))

    #expect(wav.count == 44 + 4)
    #expect(readUInt32LE(wav, at: 4) == 40)
    #expect(readUInt32LE(wav, at: 40) == 4)
    #expect(Data(wav.dropFirst(44)) == Data([0x11, 0x22, 0x33, 0x44]))
  }

  @Test("DictationStore purgeExpired evaluates dynamic retentionIntervalProvider")
  func dictationStoreUsesDynamicRetentionProvider() throws {
    try withFolder { folder in
      let settingsStore = AudioRetentionSettingsStore(rootURL: folder)
      let storeRoot = folder.appendingPathComponent("Dictations", isDirectory: true)
      let clock = TestClock()
      let store = DictationStore(
        rootURL: storeRoot,
        retentionIntervalProvider: { settingsStore.retentionInterval },
        now: { clock.now }
      )
      let owner = DictationOwner(kind: .app, instanceID: "app-test")

      // Record A fails at t=0, Record B fails at t=8 days.
      let recordA = try store.begin(owner: owner, language: "en-US")
      try store.appendAudio(Data([0x01, 0x02, 0x03, 0x04]), claim: recordA)
      try store.fail(reason: "network", claim: recordA)

      clock.advance(by: 8 * 86_400)
      let recordB = try store.begin(owner: owner, language: "en-US")
      try store.appendAudio(Data([0x05, 0x06, 0x07, 0x08]), claim: recordB)
      try store.fail(reason: "network", claim: recordB)

      // At t=10 days under 30-day retention, both remain (A is 10d old, B is 2d old).
      clock.advance(by: 2 * 86_400)
      try settingsStore.write(AudioRetentionSettings(retention: .thirtyDays))
      #expect(store.retentionInterval == 30 * 86_400)
      #expect(try store.purgeExpired() == 0)
      #expect(try store.record(id: recordA.recordID) != nil)
      #expect(try store.record(id: recordB.recordID) != nil)

      // Switching to 7 days without recreating `store` purges A (10d >= 7d) and keeps B (2d < 7d).
      try settingsStore.write(AudioRetentionSettings(retention: .sevenDays))
      #expect(store.retentionInterval == 7 * 86_400)
      #expect(try store.purgeExpired() == 1)
      #expect(try store.record(id: recordA.recordID) == nil)
      #expect(try store.record(id: recordB.recordID) != nil)

      // Switching to 1 day without recreating `store` purges B (2d >= 1d).
      try settingsStore.write(AudioRetentionSettings(retention: .oneDay))
      #expect(store.retentionInterval == 86_400)
      #expect(try store.purgeExpired() == 1)
      #expect(try store.record(id: recordB.recordID) == nil)
    }
  }

  @Test(
    "abandoned recording and captured records expire under retentionInterval and expose audioExpiresAt"
  )
  func abandonedRecordingAndCapturedExpireUnderRetention() throws {
    try withFolder { folder in
      let settingsStore = AudioRetentionSettingsStore(rootURL: folder)
      try settingsStore.write(AudioRetentionSettings(retention: .oneDay))
      let storeRoot = folder.appendingPathComponent("Dictations", isDirectory: true)
      let clock = TestClock()
      let store = DictationStore(
        rootURL: storeRoot,
        staleAfter: 10,
        retentionIntervalProvider: { settingsStore.retentionInterval },
        now: { clock.now }
      )
      let history = DictationHistory(store: store, owner: DictationOwner(kind: .app))
      let owner = DictationOwner(kind: .keyboard, instanceID: "kb-abandoned")

      // Abandoned .recording at t=0
      let abandonedRecording = try store.begin(owner: owner, language: "en-US")
      try store.appendAudio(Data([0x01, 0x02, 0x03, 0x04]), claim: abandonedRecording)
      let recordingUpdatedAt = clock.now

      // Abandoned .captured at t=0
      let abandonedCaptured = try store.begin(owner: owner, language: "en-US")
      try store.appendAudio(Data([0x05, 0x06, 0x07, 0x08]), claim: abandonedCaptured)
      try store.finishCapture(claim: abandonedCaptured)
      let capturedUpdatedAt = clock.now

      // Advance past staleAfter (10s) but before 1 day retention.
      clock.advance(by: 60)
      let itemsBeforeExpiry = try history.items(now: clock.now)
      let recItem = try #require(itemsBeforeExpiry.first { $0.id == abandonedRecording.recordID })
      let capItem = try #require(itemsBeforeExpiry.first { $0.id == abandonedCaptured.recordID })
      #expect(recItem.status == .interrupted)
      #expect(recItem.audioExpiresAt == recordingUpdatedAt.addingTimeInterval(86_400))
      #expect(capItem.status == .interrupted)
      #expect(capItem.audioExpiresAt == capturedUpdatedAt.addingTimeInterval(86_400))
      #expect(try store.purgeExpired() == 0)

      // Advance to t = 1 day while creating a fresh active .recording right before purging.
      clock.advance(by: 86_400 - 60)
      let activeRecording = try store.begin(owner: owner, language: "en-US")
      try store.appendAudio(Data([0x09, 0x0A, 0x0B, 0x0C]), claim: activeRecording)
      let activeRecord = try #require(try store.record(id: activeRecording.recordID))
      #expect(store.expirationDate(for: activeRecord, at: clock.now) == nil)
      #expect(!store.isExpired(activeRecord, at: clock.now))

      #expect(try store.purgeExpired() == 2)
      #expect(try store.record(id: abandonedRecording.recordID) == nil)
      #expect(try store.record(id: abandonedCaptured.recordID) == nil)
      #expect(try store.record(id: activeRecording.recordID) != nil)
    }
  }
}
