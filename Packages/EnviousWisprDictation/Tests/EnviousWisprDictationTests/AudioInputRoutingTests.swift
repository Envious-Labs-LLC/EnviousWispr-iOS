import AVFAudio
import EnviousWisprCore
import Foundation
import Synchronization
import Testing

@testable import EnviousWisprDictation

@MainActor @Observable private final class ObservedMicEvents {
  var list: [MicrophoneEvent] = []
}

@Suite("AudioInputRouting")
struct AudioInputRoutingTests {
  private final class FakeDriver: AudioInputPortDriver {
    struct State {
      var configuration: AudioSessionConfigurationSnapshot
      var setConfigurations: [AudioSessionConfigurationSnapshot] = []
      var inputs: [AudioInputDescriptor]
      var appliedUIDs: [String?] = []
      var failPinnedUID: String?
    }

    let state: Mutex<State>

    init(
      configuration: AudioSessionConfigurationSnapshot = AudioSessionConfigurationSnapshot(
        categoryIdentifier: "AVAudioSessionCategorySoloAmbient",
        modeIdentifier: "AVAudioSessionModeDefault",
        optionsRawValue: 0
      ),
      inputs: [AudioInputDescriptor] = []
    ) {
      self.state = Mutex(State(configuration: configuration, inputs: inputs))
    }

    func currentConfiguration() -> AudioSessionConfigurationSnapshot {
      state.withLock { $0.configuration }
    }

    func setConfiguration(_ configuration: AudioSessionConfigurationSnapshot) throws {
      state.withLock {
        $0.configuration = configuration
        $0.setConfigurations.append(configuration)
      }
    }

    func availableInputs() -> [AudioInputDescriptor] {
      state.withLock { $0.inputs }
    }

    func applyPreferredInput(uid: String?) throws {
      try state.withLock {
        $0.appliedUIDs.append(uid)
        if let failUID = $0.failPinnedUID, uid == failUID {
          throw NSError(domain: NSOSStatusErrorDomain, code: -50)
        }
      }
    }
  }

  private final class RecordingOrderSession: AudioSession {
    private struct Waiter {
      let id: UUID
      let predicate: @Sendable ([String]) -> Bool
      let continuation: CheckedContinuation<Bool, Never>
    }

    private struct State {
      var events: [String] = []
      var waiters: [Waiter] = []
      var lost: (@Sendable () -> Void)?
    }

    private let state = Mutex(State())

    var currentEvents: [String] { state.withLock { $0.events } }

    func record(_ event: String) {
      let satisfied = state.withLock { state -> [CheckedContinuation<Bool, Never>] in
        state.events.append(event)
        var resumed: [CheckedContinuation<Bool, Never>] = []
        state.waiters.removeAll { waiter in
          if waiter.predicate(state.events) {
            resumed.append(waiter.continuation)
            return true
          }
          return false
        }
        return resumed
      }
      for continuation in satisfied {
        continuation.resume(returning: true)
      }
    }

    func open(lost: @escaping @Sendable () -> Void) throws {
      state.withLock { $0.lost = lost }
      record("open")
    }

    func close() {
      record("close")
    }

    func reapplyPreferredInput() {
      record("reapply")
    }

    func wait(until predicate: @escaping @Sendable ([String]) -> Bool) async -> Bool {
      if predicate(currentEvents) { return true }
      let id = UUID()
      let timeout = Task {
        // deadline-fallback: bounds the waiter list wait
        try? await Task.sleep(for: .seconds(10))
        self.cancelWaiter(id: id, result: false)
      }
      defer { timeout.cancel() }

      return await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
          let alreadyMet = state.withLock { state -> Bool in
            if predicate(state.events) { return true }
            state.waiters.append(
              Waiter(id: id, predicate: predicate, continuation: continuation))
            return false
          }
          if alreadyMet {
            continuation.resume(returning: true)
          }
        }
      } onCancel: {
        self.cancelWaiter(id: id, result: false)
      }
    }

    private func cancelWaiter(id: UUID, result: Bool) {
      let removed = state.withLock { state -> CheckedContinuation<Bool, Never>? in
        guard let index = state.waiters.firstIndex(where: { $0.id == id }) else { return nil }
        return state.waiters.remove(at: index).continuation
      }
      removed?.resume(returning: result)
    }
  }

  @Test("automatic preference clears preferred input to nil")
  func automaticPreferenceClearsPreferredInput() {
    let inputs = [
      AudioInputDescriptor(uid: "built-in", displayName: "iPhone Mic", portKind: .builtIn),
      AudioInputDescriptor(uid: "bt-1", displayName: "AirPods Pro", portKind: .bluetooth),
    ]
    let driver = FakeDriver(inputs: inputs)
    #expect(AudioInputRouting.resolveTargetUID(for: .automatic, availableInputs: inputs) == nil)

    AudioInputRouting.apply(preference: .automatic, using: driver)
    #expect(driver.state.withLock { $0.appliedUIDs } == [nil])
  }

  @Test("pinned preference selects matching UID and preserves choice across disconnects")
  func pinnedPreferenceSelectsAndPreservesAcrossDisconnects() throws {
    let suiteName = "AudioInputRoutingTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

    let store = MicrophonePreferenceStore(defaults: defaults)
    let airpods = AudioInputPreference.pinned(
      uid: "bt-airpods", displayName: "AirPods Pro", portKind: .bluetooth)
    try store.write(airpods)

    let connected = [
      AudioInputDescriptor(uid: "built-in", displayName: "iPhone Mic", portKind: .builtIn),
      AudioInputDescriptor(uid: "bt-airpods", displayName: "AirPods Pro", portKind: .bluetooth),
    ]
    let disconnected = [
      AudioInputDescriptor(
        uid: "built-in", displayName: "iPhone Mic", portKind: .builtIn, isActiveRoute: true)
    ]

    let driver = FakeDriver(inputs: connected)
    let initialPref = try store.read()
    #expect(
      AudioInputRouting.resolveTargetUID(for: airpods, availableInputs: connected) == "bt-airpods")
    AudioInputRouting.apply(preference: initialPref, using: driver)

    // Simulate disconnect: falls back to nil, but store still keeps the pinned choice.
    driver.state.withLock { $0.inputs = disconnected }
    #expect(AudioInputRouting.resolveTargetUID(for: airpods, availableInputs: disconnected) == nil)
    AudioInputRouting.apply(preference: try store.read(), using: driver)
    let afterDisconnect = try store.read()
    #expect(afterDisconnect == airpods)

    // Reconnect: resolves pinned UID again automatically.
    driver.state.withLock { $0.inputs = connected }
    let afterReconnect = try store.read()
    #expect(
      AudioInputRouting.resolveTargetUID(for: afterReconnect, availableInputs: connected)
        == "bt-airpods")
    AudioInputRouting.apply(preference: afterReconnect, using: driver)
    #expect(driver.state.withLock { $0.appliedUIDs } == ["bt-airpods", nil, "bt-airpods"])
  }

  @Test("error applying pinned input falls back cleanly to nil")
  func errorApplyingPinnedInputFallsBackToNil() {
    let connected = [
      AudioInputDescriptor(uid: "usb-mic", displayName: "USB Mic", portKind: .usb)
    ]
    let driver = FakeDriver(inputs: connected)
    driver.state.withLock { $0.failPinnedUID = "usb-mic" }

    AudioInputRouting.apply(
      preference: .pinned(uid: "usb-mic", displayName: "USB Mic", portKind: .usb),
      using: driver
    )
    #expect(driver.state.withLock { $0.appliedUIDs } == ["usb-mic", nil])
  }

  @Test("discovery switches from soloAmbient to playAndRecord mix/HFP when idle and restores")
  @MainActor
  func discoveryConfiguresAndRestoresWhenIdle() {
    let soloAmbient = AudioSessionConfigurationSnapshot(
      categoryIdentifier: "AVAudioSessionCategorySoloAmbient",
      modeIdentifier: "AVAudioSessionModeDefault",
      optionsRawValue: 0
    )
    let expectedInputs = [
      AudioInputDescriptor(uid: "bt-1", displayName: "AirPods", portKind: .bluetooth)
    ]
    let driver = FakeDriver(configuration: soloAmbient, inputs: expectedInputs)
    let discovery = AudioInputDiscovery(
      driver: driver,
      isRecordingActive: { false },
      simulatorInputsProvider: { nil }
    )

    discovery.beginDiscovery()
    #expect(discovery.availableInputs == expectedInputs)
    #expect(driver.currentConfiguration() == AudioInputRouting.discoveryConfiguration)

    discovery.endDiscovery()
    #expect(driver.currentConfiguration() == soloAmbient)
    #expect(
      driver.state.withLock { $0.setConfigurations } == [
        AudioInputRouting.discoveryConfiguration, soloAmbient,
      ])
  }

  @Test("discovery skips category changes when recording is active")
  @MainActor
  func discoverySkipsChangesWhenRecordingActive() {
    let recordingConfig = AudioSessionConfigurationSnapshot(
      categoryIdentifier: "AVAudioSessionCategoryRecord",
      modeIdentifier: "AVAudioSessionModeDefault",
      optionsRawValue: 32
    )
    let driver = FakeDriver(configuration: recordingConfig, inputs: [])
    let isRecording = Mutex(true)
    let discovery = AudioInputDiscovery(
      driver: driver,
      isRecordingActive: { isRecording.withLock { $0 } },
      simulatorInputsProvider: { nil }
    )

    discovery.beginDiscovery()
    #expect(driver.state.withLock { $0.setConfigurations }.isEmpty)
    discovery.endDiscovery()
    #expect(driver.state.withLock { $0.setConfigurations }.isEmpty)

    // Recording starts while discovery is open: endDiscovery must not clobber active recording.
    isRecording.withLock { $0 = false }
    discovery.beginDiscovery()
    #expect(driver.state.withLock { $0.setConfigurations }.count == 1)
    isRecording.withLock { $0 = true }
    discovery.endDiscovery()
    #expect(driver.state.withLock { $0.setConfigurations }.count == 1)
    #expect(driver.currentConfiguration() == AudioInputRouting.discoveryConfiguration)
  }

  @Test("simulator input parser handles JSON, delimited entries, and none")
  func parsesSimulatedInputDescriptors() {
    #expect(AudioInputRouting.parseInputDescriptors("").isEmpty)
    #expect(AudioInputRouting.parseInputDescriptors("none").isEmpty)

    let delimited = AudioInputRouting.parseInputDescriptors(
      "built-in|iPhone Microphone|builtIn|1;bt-1|AirPods Pro|bluetooth|0;usb-1|Shure MV7|usb"
    )
    #expect(
      delimited == [
        AudioInputDescriptor(
          uid: "built-in", displayName: "iPhone Microphone", portKind: .builtIn, isActiveRoute: true
        ),
        AudioInputDescriptor(
          uid: "bt-1", displayName: "AirPods Pro", portKind: .bluetooth, isActiveRoute: false),
        AudioInputDescriptor(
          uid: "usb-1", displayName: "Shure MV7", portKind: .usb, isActiveRoute: false),
      ])

    let json = """
      [
        {"uid":"wired-1","displayName":"EarPods","portKind":"wired","isActiveRoute":true},
        {"uid":"other-1","displayName":"Line Mic"}
      ]
      """
    #expect(
      AudioInputRouting.parseInputDescriptors(json) == [
        AudioInputDescriptor(
          uid: "wired-1", displayName: "EarPods", portKind: .wired, isActiveRoute: true),
        AudioInputDescriptor(
          uid: "other-1", displayName: "Line Mic", portKind: .other, isActiveRoute: false),
      ])
  }

  @Test("EngineRecorder.microphoneChanged reapplies preferred input before restarting engine")
  @MainActor
  func engineRecorderReappliesPreferredInputOnRouteChange() async throws {
    let first = try FedEngine(rate: 48_000)
    let second = try FedEngine(rate: 24_000)
    let session = RecordingOrderSession()
    let engines = Mutex([first, second])
    let microphone = EngineMicrophone(
      EngineRecorder(session: session, patience: .seconds(20)) {
        session.record("makeEngine")
        return engines.withLock { $0.removeFirst() }.engine
      })

    let events = ObservedMicEvents()
    microphone.onEvent = { events.list.append($0) }
    microphone.start()
    let feeder = first.play()
    defer { feeder.cancel() }

    #expect(
      await eventually {
        events.list.contains {
          if case .audio = $0 { return true }
          return false
        }
      })

    feeder.cancel()
    await feeder.value
    first.engine.stop()
    NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: first.engine)

    #expect(
      await session.wait {
        $0 == ["open", "makeEngine", "reapply", "makeEngine"]
      })

    microphone.cancel()
    #expect(
      await session.wait {
        $0.last == "close"
      })
  }
}
