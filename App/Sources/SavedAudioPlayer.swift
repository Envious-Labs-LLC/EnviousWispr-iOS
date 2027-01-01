import AVFAudio
import EnviousWisprCore
import Foundation
import Observation

/// Plays back an unsent 16 kHz mono 16-bit PCM recording from `DictationStore` in memory and
/// releases the `.playback` audio session as soon as playback ends or is interrupted.
@MainActor @Observable final class SavedAudioPlayer {
  private(set) var isPlaying = false
  private(set) var isLoading = false
  private(set) var duration: TimeInterval = 0
  private(set) var currentTime: TimeInterval = 0
  private(set) var errorMessage: String?

  var progress: Double {
    duration > 0 ? min(max(currentTime / duration, 0), 1) : 0
  }

  @ObservationIgnored private var audioPlayer: AVAudioPlayer?
  @ObservationIgnored private var delegateProxy: DelegateProxy?
  @ObservationIgnored private var isSessionActive = false
  @ObservationIgnored private var playGeneration: UInt64 = 0
  @ObservationIgnored private var loadTask: Task<Void, Never>?
  @ObservationIgnored private var progressTask: Task<Void, Never>?
  @ObservationIgnored private var interruptionTask: Task<Void, Never>?
  @ObservationIgnored private var mediaResetTask: Task<Void, Never>?

  /// Validates `pcm` (>= 2 bytes, truncating any trailing odd byte) and prepends a 44-byte
  /// RIFF/WAVE header (16 kHz, mono, 16-bit PCM).
  static func wavData(from pcm: Data) -> Data? {
    SavedAudioWAV.wavData(from: pcm)
  }

  func togglePlay(id: UUID) {
    if isPlaying || isLoading {
      stop()
      return
    }
    guard AppDictation.shared.session.phase == .idle else { return }

    errorMessage = nil
    playGeneration &+= 1
    let generation = playGeneration
    isLoading = true

    loadTask = Task { [weak self] in
      let loaded: Data
      do {
        loaded = try await Self.loadPCM(id: id, in: appGroup)
      } catch {
        guard let self, self.playGeneration == generation, !Task.isCancelled else { return }
        self.isLoading = false
        self.errorMessage = String(localized: "This recording could not be played.")
        return
      }
      guard let self, self.playGeneration == generation, !Task.isCancelled else { return }
      self.isLoading = false
      guard AppDictation.shared.session.phase == .idle else { return }
      self.startPlayback(pcm: loaded, generation: generation)
    }
  }

  func stop() {
    playGeneration &+= 1
    loadTask?.cancel()
    loadTask = nil
    progressTask?.cancel()
    progressTask = nil
    interruptionTask?.cancel()
    interruptionTask = nil
    mediaResetTask?.cancel()
    mediaResetTask = nil

    audioPlayer?.stop()
    audioPlayer = nil
    delegateProxy = nil

    isLoading = false
    isPlaying = false
    currentTime = 0

    if isSessionActive {
      isSessionActive = false
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
  }

  private func startPlayback(pcm: Data, generation: UInt64) {
    guard let wav = Self.wavData(from: pcm) else {
      errorMessage = String(localized: "This recording could not be played.")
      return
    }

    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .default)
      try session.setActive(true)
      isSessionActive = true

      let player = try AVAudioPlayer(data: wav)
      #if targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "simulatorMutePlayback")
          || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        {
          player.volume = 0
        }
      #endif
      let proxy = DelegateProxy { [weak self] in
        Task { @MainActor [weak self] in
          guard let self, self.playGeneration == generation else { return }
          self.stop()
        }
      }
      player.delegate = proxy
      guard player.prepareToPlay(), player.play() else {
        stop()
        errorMessage = String(localized: "This recording could not be played.")
        return
      }

      audioPlayer = player
      delegateProxy = proxy
      duration = player.duration
      currentTime = 0
      isPlaying = true

      watchSessionInterruptions(generation: generation)
      watchProgress(generation: generation)
    } catch {
      stop()
      errorMessage = String(localized: "This recording could not be played.")
    }
  }

  private func watchSessionInterruptions(generation: UInt64) {
    interruptionTask = Task { [weak self] in
      let types = NotificationCenter.default.notifications(
        named: AVAudioSession.interruptionNotification
      ).map { $0.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt }
      for await rawType in types {
        guard let self, !Task.isCancelled, self.playGeneration == generation else { break }
        if rawType == AVAudioSession.InterruptionType.began.rawValue {
          self.stop()
          break
        }
      }
    }

    mediaResetTask = Task { [weak self] in
      let resets = NotificationCenter.default.notifications(
        named: AVAudioSession.mediaServicesWereResetNotification
      ).map { _ in () }
      for await _ in resets {
        guard let self, !Task.isCancelled, self.playGeneration == generation else { break }
        self.stop()
        break
      }
    }
  }

  private func watchProgress(generation: UInt64) {
    progressTask = Task { [weak self] in
      while let self, !Task.isCancelled, self.playGeneration == generation, self.isPlaying {
        if let player = self.audioPlayer {
          self.currentTime = player.currentTime
          if !player.isPlaying {
            self.stop()
            break
          }
        }
        try? await Task.sleep(for: .milliseconds(100))
      }
    }
  }

  @concurrent private static func loadPCM(id: UUID, in appGroup: String) async throws -> Data {
    guard
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup)
    else {
      throw CocoaError(.fileNoSuchFile)
    }
    let store = DictationStore(
      rootURL: container.appendingPathComponent("Dictations", isDirectory: true))
    return try store.audio(id: id)
  }

  private final class DelegateProxy: NSObject, AVAudioPlayerDelegate, Sendable {
    private let onEnd: @Sendable () -> Void

    init(onEnd: @escaping @Sendable () -> Void) {
      self.onEnd = onEnd
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
      onEnd()
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
      onEnd()
    }
  }
}
