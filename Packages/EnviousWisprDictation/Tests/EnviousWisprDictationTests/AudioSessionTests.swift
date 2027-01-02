#if os(iOS)
  import AVFAudio
  import EnviousWisprCore
  import Foundation
  import Synchronization
  import Testing

  @testable import EnviousWisprDictation

  @Suite("SystemAudioSession")
  struct AudioSessionTests {
    @Test("configuration(for:) maps each OtherAudioMode to the expected AVAudioSession settings")
    func configurationMapsEachMode() {
      let pause = SystemAudioSession.configuration(for: .pause)
      #expect(pause.category == .record)
      #expect(pause.options == [.allowBluetoothHFP])

      let duck = SystemAudioSession.configuration(for: .duck)
      #expect(duck.category == .playAndRecord)
      #expect(
        duck.options == [.mixWithOthers, .duckOthers, .allowBluetoothHFP, .defaultToSpeaker])

      let mix = SystemAudioSession.configuration(for: .mix)
      #expect(mix.category == .playAndRecord)
      #expect(mix.options == [.mixWithOthers, .allowBluetoothHFP, .defaultToSpeaker])
    }

    @Test("isForAppsOnScreen refusal falls back to mix for both pause and duck")
    func onScreenRefusalFallsBackToMixForPauseAndDuck() throws {
      let onScreenCodes: [AVAudioSession.ErrorCode] = [
        .cannotInterruptOthers,
        .cannotStartPlaying,
        .cannotStartRecording,
      ]
      let expectedMix = SystemAudioSession.configuration(for: .mix)

      for mode in [OtherAudioMode.pause, .duck] {
        for code in onScreenCodes {
          let error = NSError(domain: NSOSStatusErrorDomain, code: code.rawValue)
          #expect(SystemAudioSession.fallbackConfiguration(after: error, for: mode) == expectedMix)

          let recorded = Mutex<[SystemAudioSession.Configuration]>([])
          let session = SystemAudioSession(
            mode: { mode },
            hasRecordPermission: { true },
            activator: { config in
              let isFirst = recorded.withLock { list in
                list.append(config)
                return list.count == 1
              }
              if isFirst { throw error }
            },
            deactivator: {}
          )
          try session.open {}
          session.close()

          let attempts = recorded.withLock { $0 }
          #expect(attempts == [SystemAudioSession.configuration(for: mode), expectedMix])
        }
      }
    }

    @Test("mix mode and unrelated errors do not fall back again")
    func mixAndUnrelatedErrorsDoNotFallBack() {
      let onScreenError = NSError(
        domain: NSOSStatusErrorDomain,
        code: AVAudioSession.ErrorCode.cannotInterruptOthers.rawValue)
      #expect(SystemAudioSession.fallbackConfiguration(after: onScreenError, for: .mix) == nil)

      let unrelated = NSError(
        domain: NSOSStatusErrorDomain, code: AVAudioSession.ErrorCode.isBusy.rawValue)
      #expect(SystemAudioSession.fallbackConfiguration(after: unrelated, for: .pause) == nil)
      #expect(SystemAudioSession.fallbackConfiguration(after: unrelated, for: .duck) == nil)
      #expect(SystemAudioSession.fallbackConfiguration(after: unrelated, for: .mix) == nil)

      let attempts = Mutex<[SystemAudioSession.Configuration]>([])
      let session = SystemAudioSession(
        mode: { .mix },
        hasRecordPermission: { true },
        activator: { config in
          attempts.withLock { $0.append(config) }
          throw onScreenError
        },
        deactivator: {}
      )
      #expect(throws: NSError.self) {
        try session.open {}
      }
      #expect(attempts.withLock { $0 } == [SystemAudioSession.configuration(for: .mix)])
    }

    @Test("preferredInput is applied on primary path and re-applied on mix fallback path")
    func preferredInputAppliedOnPrimaryAndFallback() throws {
      let airpods = AudioInputPreference.pinned(
        uid: "bt-airpods", displayName: "AirPods Pro", portKind: .bluetooth)
      let events = Mutex<[String]>([])

      // 1. Primary path succeeds.
      let primarySession = SystemAudioSession(
        mode: { .pause },
        hasRecordPermission: { true },
        preferredInput: { airpods },
        inputApplier: { pref in events.withLock { $0.append("apply:\(pref.pinnedUID ?? "nil")") } },
        configurator: { config, applyInput in
          events.withLock { $0.append("category:\(config.category.rawValue)") }
          applyInput()
          events.withLock { $0.append("active") }
        },
        deactivator: {}
      )
      try primarySession.open {}
      primarySession.reapplyPreferredInput()
      primarySession.close()
      #expect(
        events.withLock { $0 } == [
          "category:\(AVAudioSession.Category.record.rawValue)",
          "apply:bt-airpods",
          "active",
          "apply:bt-airpods",
        ])

      // 2. Primary throws after setCategory (e.g. setActive refuses interruption); fallback re-applies.
      events.withLock { $0.removeAll() }
      let onScreenError = NSError(
        domain: NSOSStatusErrorDomain,
        code: AVAudioSession.ErrorCode.cannotInterruptOthers.rawValue)
      let attemptCount = Mutex(0)
      let fallbackSession = SystemAudioSession(
        mode: { .pause },
        hasRecordPermission: { true },
        preferredInput: { airpods },
        inputApplier: { pref in events.withLock { $0.append("apply:\(pref.pinnedUID ?? "nil")") } },
        configurator: { config, applyInput in
          let attempt = attemptCount.withLock { count -> Int in
            count += 1
            return count
          }
          events.withLock { $0.append("category:\(config.category.rawValue)") }
          applyInput()
          if attempt == 1 {
            throw onScreenError
          }
          events.withLock { $0.append("active") }
        },
        deactivator: {}
      )
      try fallbackSession.open {}
      fallbackSession.close()
      #expect(
        events.withLock { $0 } == [
          "category:\(AVAudioSession.Category.record.rawValue)",
          "apply:bt-airpods",
          "category:\(AVAudioSession.Category.playAndRecord.rawValue)",
          "apply:bt-airpods",
          "active",
        ])
    }
  }
#endif
