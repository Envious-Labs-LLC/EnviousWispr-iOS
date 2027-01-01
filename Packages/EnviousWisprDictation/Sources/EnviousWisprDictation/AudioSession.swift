import AVFAudio
import EnviousWisprCore
import Synchronization

/// The app's claim on the microphone. Other sound follows the chosen mode while it lasts, where
/// iOS allows that.
protocol AudioSession: Sendable {
  /// `lost` is called when iOS takes the microphone away, for a phone call for example.
  func open(lost: @escaping @Sendable () -> Void) throws
  func close()
}

struct MicrophoneRefused: Error {}

#if os(iOS)
  final class SystemAudioSession: AudioSession {
    struct Configuration: Equatable, Sendable {
      let category: AVAudioSession.Category
      let options: AVAudioSession.CategoryOptions
    }

    typealias Activator = @Sendable (Configuration) throws -> Void
    typealias Deactivator = @Sendable () -> Void

    /// Only ever handed back to the notification center.
    private struct Observer: @unchecked Sendable { let token: any NSObjectProtocol }

    private let mode: @Sendable () -> OtherAudioMode
    private let hasRecordPermission: @Sendable () -> Bool
    private let activator: Activator
    private let deactivator: Deactivator
    private let observers = Mutex<[Observer]>([])

    init(
      mode: @escaping @Sendable () -> OtherAudioMode = { .pause },
      hasRecordPermission: @escaping @Sendable () -> Bool = {
        AVAudioApplication.shared.recordPermission == .granted
      },
      activator: @escaping Activator = SystemAudioSession.activateSharedSession,
      deactivator: @escaping Deactivator = SystemAudioSession.deactivateSharedSession
    ) {
      self.mode = mode
      self.hasRecordPermission = hasRecordPermission
      self.activator = activator
      self.deactivator = deactivator
    }

    static func configuration(for mode: OtherAudioMode) -> Configuration {
      switch mode {
      case .pause:
        Configuration(category: .record, options: [.allowBluetoothHFP])
      case .duck:
        Configuration(
          category: .playAndRecord,
          options: [.mixWithOthers, .duckOthers, .allowBluetoothHFP, .defaultToSpeaker])
      case .mix:
        Configuration(
          category: .playAndRecord,
          options: [.mixWithOthers, .allowBluetoothHFP, .defaultToSpeaker])
      }
    }

    /// An app that is not on screen may not stop or duck other sound, but it may record beside it.
    static func fallbackConfiguration(
      after refusal: NSError, for mode: OtherAudioMode
    ) -> Configuration? {
      guard mode != .mix, isForAppsOnScreen(refusal) else { return nil }
      // Without the speaker, music that goes on would move to the earpiece.
      return configuration(for: .mix)
    }

    func open(lost: @escaping @Sendable () -> Void) throws {
      guard hasRecordPermission() else {
        throw MicrophoneRefused()
      }
      let currentMode = mode()
      let primary = Self.configuration(for: currentMode)
      do {
        try activator(primary)
      } catch let refusal as NSError {
        guard let fallback = Self.fallbackConfiguration(after: refusal, for: currentMode) else {
          throw refusal
        }
        try activator(fallback)
      }
      listen(to: AVAudioSession.interruptionNotification) { notification in
        let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        if type == AVAudioSession.InterruptionType.began.rawValue { lost() }
      }
      listen(to: AVAudioSession.mediaServicesWereResetNotification) { _ in lost() }
    }

    /// An app that is not on screen may not stop or duck other sound, but it may record beside it.
    static func isForAppsOnScreen(_ refusal: NSError) -> Bool {
      let codes: [AVAudioSession.ErrorCode] = [
        .cannotInterruptOthers, .cannotStartPlaying, .cannotStartRecording,
      ]
      return codes.contains { $0.rawValue == refusal.code }
    }

    private static func activateSharedSession(_ config: Configuration) throws {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(config.category, mode: .default, options: config.options)
      try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
      try session.setActive(true)
    }

    private static func deactivateSharedSession() {
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Music that stopped or ducked for the dictation goes on.
    func close() {
      observers.withLock { observers in
        for observer in observers { NotificationCenter.default.removeObserver(observer.token) }
        observers = []
      }
      deactivator()
    }

    private func listen(
      to name: Notification.Name, _ act: @escaping @Sendable (Notification) -> Void
    ) {
      let observer = Observer(
        token: NotificationCenter.default.addObserver(
          forName: name, object: nil, queue: nil, using: act))
      observers.withLock { $0.append(observer) }
    }
  }
#endif
