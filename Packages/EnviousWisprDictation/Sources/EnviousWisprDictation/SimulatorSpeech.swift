#if targetEnvironment(simulator)
  import Foundation

  /// The Simulator has no speech engine and a synthetic microphone. This states how much
  /// audio arrived, so the path around the engine can be exercised without pretending to
  /// recognise anything. Its "Um" is there to be tidied away. It is not compiled for a real
  /// iPhone.
  public struct SimulatorSpeech: SpeechTranscribing {
    public init() {}

    public func transcribe(_ audio: Data, locale: Locale) async throws -> String {
      guard !audio.isEmpty else { return "" }
      let seconds = SpeechAudio.duration(ofBytes: audio.count)
        .formatted(.number.precision(.fractionLength(1)))
      let code = locale.language.languageCode?.identifier ?? "en"
      guard code != "en" else { return "Um, simulator recording, \(seconds) seconds." }
      // Which language it was asked for, so that the choice can be checked.
      let name = Locale(identifier: "en_US").localizedString(forLanguageCode: code) ?? code
      return "Simulator recording in \(name), \(seconds) seconds."
    }
  }

  /// Apple's real list of languages, with a pretend download: the Simulator cannot fetch speech
  /// files. The iPhone's own language counts as there already, as it is on most iPhones, unless
  /// the launch argument `-simulatorNoLanguage YES` says it is missing. `-simulatorDownload`
  /// makes the next downloads `slow`, or fail as `offline`, `space` or `failed`.
  public struct SimulatorLanguages: SpeechLanguageSource {
    private static let key = "simulator.downloaded"

    private let appGroup: String

    public init(appGroup: String) {
      self.appGroup = appGroup
    }

    public func supported() async -> [Locale] {
      await AppleLanguages().supported()
    }

    public func heard(as locale: Locale) async -> Locale? {
      await AppleLanguages().heard(as: locale)
    }

    public func downloaded() async -> Set<String> {
      var downloaded = Set(defaults.stringArray(forKey: Self.key) ?? [])
      if !UserDefaults.standard.bool(forKey: "simulatorNoLanguage"),
        let iPhone = await heard(as: SpeechChoice(defaults: defaults).iPhoneLanguage)
      {
        downloaded.insert(iPhone.bcp47)
      }
      return downloaded
    }

    public func readiness(of locale: Locale) async -> SpeechLanguage.Readiness {
      guard let heard = await heard(as: locale) else { return .unsupported }
      return await downloaded().contains(heard.bcp47) ? .ready : .needsDownload
    }

    public func download(
      _ locale: Locale, keeping: [Locale], progress: @escaping @Sendable (Double) -> Void
    ) async throws {
      let wanted = UserDefaults.standard.string(forKey: "simulatorDownload")
      let step = Duration.milliseconds(wanted == "slow" ? 3_000 : 150)
      for done in 1...10 {
        try await Task.sleep(for: step)
        progress(Double(done) / 10)
        if done == 4 { try fail(wanted) }
      }
      let downloaded = Set(defaults.stringArray(forKey: Self.key) ?? []).union([locale.bcp47])
      defaults.set(downloaded.sorted(), forKey: Self.key)
    }

    private var defaults: UserDefaults { UserDefaults(suiteName: appGroup) ?? .standard }

    private func fail(_ wanted: String?) throws {
      switch wanted {
      case "offline":
        throw NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
      case "space":
        throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
      case "failed":
        throw NSError(domain: "SimulatorLanguages", code: 1)
      default:
        break
      }
    }
  }

  /// Silence at the pace of a microphone. The app in a Simulator would otherwise record the room
  /// around the Mac.
  @MainActor public final class SimulatorMicrophone: Microphone {
    public var onEvent: ((MicrophoneEvent) -> Void)?
    private var recording: Task<Void, Never>?

    public init() {}

    public func start() {
      let block = Duration.milliseconds(100)
      let start = ContinuousClock.now
      recording = Task { [weak self] in
        var count = 0
        while !Task.isCancelled {
          try? await Task.sleep(for: block)
          guard !Task.isCancelled else { return }
          // A sleep can take longer than asked, but a recording is as long as it took.
          let new = Int((ContinuousClock.now - start) / block) - count
          count += new
          self?.onEvent?(.audio(Data(count: new * SpeechAudio.bytesPerSecond / 10)))
        }
      }
    }

    public func stop() {
      cancel()
      onEvent?(.stopped)
    }

    public func cancel() {
      recording?.cancel()
      recording = nil
    }

    public func keepAlive() {}
  }
#endif
