import EnviousWisprCore
import Foundation
import Observation

#if os(iOS)
  import AVFAudio
#endif

/// Snapshot of an audio session's category, mode, and options.
public struct AudioSessionConfigurationSnapshot: Equatable, Sendable {
  public let categoryIdentifier: String
  public let modeIdentifier: String
  public let optionsRawValue: UInt

  public init(categoryIdentifier: String, modeIdentifier: String, optionsRawValue: UInt) {
    self.categoryIdentifier = categoryIdentifier
    self.modeIdentifier = modeIdentifier
    self.optionsRawValue = optionsRawValue
  }
}

/// Abstracts `AVAudioSession` input discovery and preferred-input selection for testing.
public protocol AudioInputPortDriver: Sendable {
  func currentConfiguration() -> AudioSessionConfigurationSnapshot
  func setConfiguration(_ configuration: AudioSessionConfigurationSnapshot) throws
  func availableInputs() -> [AudioInputDescriptor]
  func applyPreferredInput(uid: String?) throws
}

/// Resolves, applies, and parses audio input routes.
public enum AudioInputRouting: Sendable {
  #if os(iOS)
    /// `.playAndRecord` with `.mixWithOthers` and `.allowBluetoothHFP` so Bluetooth HFP ports
    /// appear in `availableInputs` without pausing background audio.
    public static let discoveryConfiguration = AudioSessionConfigurationSnapshot(
      categoryIdentifier: AVAudioSession.Category.playAndRecord.rawValue,
      modeIdentifier: AVAudioSession.Mode.default.rawValue,
      optionsRawValue: AVAudioSession.CategoryOptions.mixWithOthers
        .union(.allowBluetoothHFP)
        .rawValue
    )
  #else
    public static let discoveryConfiguration = AudioSessionConfigurationSnapshot(
      categoryIdentifier: "AVAudioSessionCategoryPlayAndRecord",
      modeIdentifier: "AVAudioSessionModeDefault",
      optionsRawValue: 0x20 | 0x01
    )
  #endif

  /// Returns the UID to pass to `setPreferredInput`, or `nil` for `.automatic` or when the saved
  /// pinned microphone is currently disconnected.
  public static func resolveTargetUID(
    for preference: AudioInputPreference,
    availableInputs: [AudioInputDescriptor]
  ) -> String? {
    guard case .pinned(let uid, _, _) = preference else { return nil }
    return availableInputs.contains { $0.uid == uid } ? uid : nil
  }

  /// True when the user pinned a microphone that is not currently connected.
  public static func isPinnedInputMissing(
    for preference: AudioInputPreference,
    availableInputs: [AudioInputDescriptor]
  ) -> Bool {
    guard case .pinned(let uid, _, _) = preference else { return false }
    return !availableInputs.contains { $0.uid == uid }
  }

  /// Applies `preference` to `driver`. Falls back to system default (`nil`) when automatic,
  /// disconnected, or when setting the preferred port fails, without modifying the stored choice.
  public static func apply(
    preference: AudioInputPreference,
    using driver: any AudioInputPortDriver
  ) {
    let targetUID = resolveTargetUID(for: preference, availableInputs: driver.availableInputs())
    do {
      try driver.applyPreferredInput(uid: targetUID)
    } catch {
      if targetUID != nil {
        try? driver.applyPreferredInput(uid: nil)
      }
    }
  }

  /// Parses mocked input descriptors from JSON array or `uid|displayName|portKind|active` items
  /// separated by `;`.
  public static func parseInputDescriptors(_ raw: String) -> [AudioInputDescriptor] {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty || trimmed.caseInsensitiveCompare("none") == .orderedSame {
      return []
    }
    if trimmed.hasPrefix("[") {
      struct JSONDescriptor: Decodable {
        let uid: String
        let displayName: String
        let portKind: AudioInputPortKind?
        let isActiveRoute: Bool?
      }
      if let data = trimmed.data(using: .utf8),
        let decoded = try? JSONDecoder().decode([JSONDescriptor].self, from: data)
      {
        return decoded.compactMap { item in
          let uid = item.uid.trimmingCharacters(in: .whitespacesAndNewlines)
          let name = item.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !uid.isEmpty, !name.isEmpty else { return nil }
          return AudioInputDescriptor(
            uid: uid,
            displayName: name,
            portKind: item.portKind ?? .other,
            isActiveRoute: item.isActiveRoute ?? false
          )
        }
      }
    }

    return
      trimmed
      .components(separatedBy: ";")
      .compactMap { entry -> AudioInputDescriptor? in
        let parts = entry.split(separator: "|", omittingEmptySubsequences: false).map {
          String($0).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard parts.count >= 2 else { return nil }
        let uid = parts[0]
        let name = parts[1]
        guard !uid.isEmpty, !name.isEmpty else { return nil }
        let portKind =
          parts.count >= 3 ? (AudioInputPortKind(rawValue: parts[2]) ?? .other) : .other
        let isActive =
          parts.count >= 4
          ? (parts[3] == "1" || parts[3].caseInsensitiveCompare("true") == .orderedSame)
          : false
        return AudioInputDescriptor(
          uid: uid,
          displayName: name,
          portKind: portKind,
          isActiveRoute: isActive
        )
      }
  }

  #if os(iOS)
    public static func portKind(for portType: AVAudioSession.Port) -> AudioInputPortKind {
      switch portType {
      case .builtInMic: .builtIn
      case .bluetoothHFP, .bluetoothA2DP, .bluetoothLE: .bluetooth
      case .headsetMic, .lineIn: .wired
      case .usbAudio: .usb
      default: .other
      }
    }

    public static func applyPreferredInput(preference: AudioInputPreference) {
      apply(preference: preference, using: SystemAudioInputDriver())
    }
  #endif
}

#if os(iOS)
  /// Live `AVAudioSession` driver for enumerating inputs and setting `preferredInput`.
  public struct SystemAudioInputDriver: AudioInputPortDriver {
    public init() {}

    public func currentConfiguration() -> AudioSessionConfigurationSnapshot {
      let session = AVAudioSession.sharedInstance()
      return AudioSessionConfigurationSnapshot(
        categoryIdentifier: session.category.rawValue,
        modeIdentifier: session.mode.rawValue,
        optionsRawValue: session.categoryOptions.rawValue
      )
    }

    public func setConfiguration(_ configuration: AudioSessionConfigurationSnapshot) throws {
      let session = AVAudioSession.sharedInstance()
      let category = AVAudioSession.Category(rawValue: configuration.categoryIdentifier)
      let mode = AVAudioSession.Mode(rawValue: configuration.modeIdentifier)
      let options = AVAudioSession.CategoryOptions(rawValue: configuration.optionsRawValue)
      try session.setCategory(category, mode: mode, options: options)
    }

    public func availableInputs() -> [AudioInputDescriptor] {
      let session = AVAudioSession.sharedInstance()
      let activeUID = session.currentRoute.inputs.first?.uid
      return (session.availableInputs ?? []).map { port in
        AudioInputDescriptor(
          uid: port.uid,
          displayName: port.portName,
          portKind: AudioInputRouting.portKind(for: port.portType),
          isActiveRoute: port.uid == activeUID
        )
      }
    }

    public func applyPreferredInput(uid: String?) throws {
      let session = AVAudioSession.sharedInstance()
      guard let uid else {
        try session.setPreferredInput(nil)
        return
      }
      let port = session.availableInputs?.first { $0.uid == uid }
      try session.setPreferredInput(port)
    }
  }
#endif

/// Discovers available microphones while `MicrophoneView` is open, temporarily enabling
/// `.playAndRecord` (`.mixWithOthers`, `.allowBluetoothHFP`) when idle so Bluetooth headsets
/// appear without pausing background audio, and restoring the prior category on exit.
@MainActor @Observable public final class AudioInputDiscovery {
  public private(set) var availableInputs: [AudioInputDescriptor] = []

  @ObservationIgnored private let driver: any AudioInputPortDriver
  @ObservationIgnored private let isRecordingActive: @MainActor () -> Bool
  @ObservationIgnored private let simulatorInputsProvider: @MainActor () -> [AudioInputDescriptor]?
  @ObservationIgnored private var savedConfiguration: AudioSessionConfigurationSnapshot?
  #if os(iOS)
    @ObservationIgnored private var routeObserver: (any NSObjectProtocol)?
  #endif

  public init(
    driver: any AudioInputPortDriver,
    isRecordingActive: @escaping @MainActor () -> Bool = { false },
    simulatorInputsProvider: (@MainActor () -> [AudioInputDescriptor]?)? = nil
  ) {
    self.driver = driver
    self.isRecordingActive = isRecordingActive
    self.simulatorInputsProvider = simulatorInputsProvider ?? { Self.defaultSimulatorInputs() }
  }

  #if os(iOS)
    public convenience init(isRecordingActive: @escaping @MainActor () -> Bool = { false }) {
      self.init(driver: SystemAudioInputDriver(), isRecordingActive: isRecordingActive)
    }
  #endif

  public func beginDiscovery() {
    if !isRecordingActive(), savedConfiguration == nil {
      let current = driver.currentConfiguration()
      if current != AudioInputRouting.discoveryConfiguration {
        do {
          try driver.setConfiguration(AudioInputRouting.discoveryConfiguration)
          savedConfiguration = current
        } catch {
          savedConfiguration = nil
        }
      }
    }
    #if os(iOS)
      if routeObserver == nil {
        routeObserver = NotificationCenter.default.addObserver(
          forName: AVAudioSession.routeChangeNotification,
          object: nil,
          queue: .main
        ) { [weak self] _ in
          MainActor.assumeIsolated { self?.refresh() }
        }
      }
    #endif
    refresh()
  }

  public func refresh() {
    if let simulated = simulatorInputsProvider() {
      availableInputs = simulated
    } else {
      availableInputs = driver.availableInputs()
    }
  }

  public func endDiscovery() {
    #if os(iOS)
      if let routeObserver {
        NotificationCenter.default.removeObserver(routeObserver)
        self.routeObserver = nil
      }
    #endif
    guard let saved = savedConfiguration else { return }
    savedConfiguration = nil
    if !isRecordingActive() {
      try? driver.setConfiguration(saved)
    }
  }

  private static func defaultSimulatorInputs() -> [AudioInputDescriptor]? {
    #if targetEnvironment(simulator)
      guard let raw = UserDefaults.standard.string(forKey: "simulatorAudioInputs") else {
        return nil
      }
      return AudioInputRouting.parseInputDescriptors(raw)
    #else
      return nil
    #endif
  }
}
