import AVFAudio
import Synchronization

/// The app's claim on the microphone. Other sound stops while it lasts, where iOS allows that.
protocol AudioSession: Sendable {
  /// `lost` is called when iOS takes the microphone away, for a phone call for example.
  func open(lost: @escaping @Sendable () -> Void) throws
  func close()
}

struct MicrophoneRefused: Error {}

#if os(iOS)
  final class SystemAudioSession: AudioSession {
    /// Only ever handed back to the notification center.
    private struct Observer: @unchecked Sendable { let token: any NSObjectProtocol }

    private let observers = Mutex<[Observer]>([])

    func open(lost: @escaping @Sendable () -> Void) throws {
      guard AVAudioApplication.shared.recordPermission == .granted else {
        throw MicrophoneRefused()
      }
      do {
        try activate(.record, .allowBluetoothHFP)
      } catch let refusal as NSError where Self.isForAppsOnScreen(refusal) {
        // Without the speaker, music that goes on would move to the earpiece.
        try activate(.playAndRecord, [.mixWithOthers, .allowBluetoothHFP, .defaultToSpeaker])
      }
      listen(to: AVAudioSession.interruptionNotification) { notification in
        let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        if type == AVAudioSession.InterruptionType.began.rawValue { lost() }
      }
      listen(to: AVAudioSession.mediaServicesWereResetNotification) { _ in lost() }
    }

    /// An app that is not on screen may not stop other sound, but it may record beside it.
    static func isForAppsOnScreen(_ refusal: NSError) -> Bool {
      let codes: [AVAudioSession.ErrorCode] = [
        .cannotInterruptOthers, .cannotStartPlaying, .cannotStartRecording,
      ]
      return codes.contains { $0.rawValue == refusal.code }
    }

    private func activate(
      _ category: AVAudioSession.Category, _ options: AVAudioSession.CategoryOptions
    ) throws {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(category, mode: .default, options: options)
      try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
      try session.setActive(true)
    }

    /// Music that stopped for the dictation goes on.
    func close() {
      observers.withLock { observers in
        for observer in observers { NotificationCenter.default.removeObserver(observer.token) }
        observers = []
      }
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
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
