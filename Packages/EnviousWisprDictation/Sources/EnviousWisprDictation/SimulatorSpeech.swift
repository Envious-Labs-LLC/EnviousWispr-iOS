#if DEBUG
  import Foundation
  import Synchronization

  /// Queued utterances for UI tests and automated App Store captures in the Simulator. Compiled
  /// only in Debug builds so production Release builds never contain test speech overrides.
  public enum SimulatorSpeechScript {
    public static let argument = "simulatorSpeech"
    public static let environmentKey = "ENVIOUSWISPR_SIMULATOR_SPEECH"
    public static let separator = "|||"
    private static let queueKey = "debug.simulatorSpeech.queue"
    private static let lock = Mutex(())

    /// Reads `-simulatorSpeech` (preferred) or `ENVIOUSWISPR_SIMULATOR_SPEECH` into `defaults`.
    /// Passing an empty string clears any remaining utterances; omitting both leaves the queue
    /// untouched so follow-up launches can continue draining an existing script.
    public static func loadFromProcess(
      into defaults: UserDefaults,
      arguments: [String] = ProcessInfo.processInfo.arguments,
      environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
      let raw: String? =
        if let index = arguments.firstIndex(of: "-\(argument)"), index + 1 < arguments.count {
          arguments[index + 1]
        } else {
          environment[environmentKey]
        }
      guard let raw else { return }
      let phrases =
        raw
        .components(separatedBy: separator)
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      lock.withLock { _ in
        if phrases.isEmpty {
          defaults.removeObject(forKey: queueKey)
        } else {
          defaults.set(phrases, forKey: queueKey)
        }
      }
    }

    /// Pops and returns the next scripted utterance from `defaults`, or `nil` when empty.
    public static func next(from defaults: UserDefaults) -> String? {
      lock.withLock { _ in
        guard var queue = defaults.stringArray(forKey: queueKey), !queue.isEmpty else {
          return nil
        }
        let first = queue.removeFirst()
        if queue.isEmpty {
          defaults.removeObject(forKey: queueKey)
        } else {
          defaults.set(queue, forKey: queueKey)
        }
        return first
      }
    }

    /// The utterance that comes next, left where it is: what is being said at this moment.
    static func upcoming(inSuite suiteName: String?) -> String? {
      let defaults = suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
      return lock.withLock { _ in defaults.stringArray(forKey: queueKey)?.first }
    }

    /// Pops and returns the next scripted utterance from the App Group suite (or `.standard`).
    public static func next(inSuite suiteName: String?) -> String? {
      let defaults = suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
      return next(from: defaults)
    }
  }
#endif

#if targetEnvironment(simulator)
  import Foundation

  /// The Simulator has no speech engine and a synthetic microphone. This states how much
  /// audio arrived, so the path around the engine can be exercised without pretending to
  /// recognise anything. Its "Um" is there to be tidied away. It is not compiled for a real
  /// iPhone.
  public struct SimulatorSpeech: SpeechTranscribing {
    #if DEBUG
      private let appGroup: String?

      public init(appGroup: String? = nil) {
        self.appGroup = appGroup
      }
    #else
      public init() {}
    #endif

    public func transcribe(_ audio: Data, locale: Locale) async throws -> String {
      guard !audio.isEmpty else { return "" }
      #if DEBUG
        // As Apple does, where the language is said to be missing.
        if UserDefaults.standard.bool(forKey: "simulatorNoLanguage"), let appGroup,
          await SimulatorLanguages(appGroup: appGroup).readiness(of: locale) != .ready
        {
          throw SpeechFailure.languageNotInstalled
        }
        if let scripted = SimulatorSpeechScript.next(inSuite: appGroup) {
          return scripted
        }
      #endif
      let seconds = SpeechAudio.duration(ofBytes: audio.count)
        .formatted(.number.precision(.fractionLength(1)))
      let code = locale.language.languageCode?.identifier ?? "en"
      guard code != "en" else { return "Um, simulator recording, \(seconds) seconds." }
      // Which language it was asked for, so that the choice can be checked.
      let name = Locale(identifier: "en_US").localizedString(forLanguageCode: code) ?? code
      return "Simulator recording in \(name), \(seconds) seconds."
    }
  }

  extension SimulatorSpeech: LiveTranscribing {
    /// What `listen` reads out.
    private var phrase: String {
      #if DEBUG
        if let scripted = SimulatorSpeechScript.upcoming(inSuite: appGroup) { return scripted }
      #endif
      return "Um, simulator recording"
    }

    /// Whether `listen` has read out everything.
    public func isAllSaid(_ heard: String) -> Bool { heard == phrase }

    /// Reads out what `transcribe` will say, as fast as people talk.
    public func listen(
      to audio: AsyncStream<Data>, locale: Locale,
      heard: @escaping @Sendable (String) async -> Void
    ) async {
      let words = phrase.split(separator: " ")
      var bytes = 0
      var count = 0
      for await piece in audio {
        bytes += piece.count
        let now = min(words.count, Int(SpeechAudio.duration(ofBytes: bytes) * 2.6))
        guard now > count, !Task.isCancelled else { continue }
        count = now
        await heard(words.prefix(count).joined(separator: " "))
      }
    }
  }

  /// Apple's real list of languages, with a pretend download: the Simulator cannot fetch speech
  /// files. The iPhone's own language counts as there already, as it is on most iPhones, unless
  /// the launch argument `-simulatorNoLanguage YES` says it is missing. `-simulatorDownload`
  /// makes the next downloads `slow`, stop halfway as `stalled`, or fail as `offline`, `space` or
  /// `failed`. `-simulatorAnswerAfter <s>` is an Apple that takes so long to say what is there.
  public struct SimulatorLanguages: SpeechLanguageSource {
    private static let key = "simulator.downloaded"

    private let appGroup: String

    public init(appGroup: String) {
      self.appGroup = appGroup
    }

    public func supported() async -> [Locale] {
      let wait = UserDefaults.standard.double(forKey: "simulatorAnswerAfter")
      if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
      return await AppleLanguages().supported()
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
        if done == 4 { try await fail(wanted) }
      }
      let downloaded = Set(defaults.stringArray(forKey: Self.key) ?? []).union([locale.bcp47])
      defaults.set(downloaded.sorted(), forKey: Self.key)
    }

    private var defaults: UserDefaults { UserDefaults(suiteName: appGroup) ?? .standard }

    private func fail(_ wanted: String?) async throws {
      switch wanted {
      case "stalled":
        try await Task.sleep(for: .seconds(600))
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
      let silentBlock = Data(count: SpeechAudio.bytesPerSecond / 10)
      #if DEBUG
        let synthesizeVoice = UserDefaults.standard.bool(forKey: "simulatorVoice")
      #endif
      recording = Task { [weak self] in
        var count = 0
        while !Task.isCancelled {
          try? await Task.sleep(for: block)
          guard !Task.isCancelled else { return }
          // A sleep can take longer than asked, but a recording is as long as it took.
          let new = Int((ContinuousClock.now - start) / block) - count
          guard new > 0 else { continue }
          #if DEBUG
            if synthesizeVoice {
              var chunk = Data(capacity: silentBlock.count * new)
              for _ in 0..<new {
                let blockIndex = count
                count += 1
                chunk.append(Self.syntheticVoiceBlock(index: blockIndex))
              }
              self?.onEvent?(.audio(chunk))
              continue
            }
          #endif
          count += new
          let chunk: Data
          if new == 1 {
            chunk = silentBlock
          } else {
            var repeated = Data(capacity: silentBlock.count * new)
            for _ in 0..<new { repeated.append(silentBlock) }
            chunk = repeated
          }
          self?.onEvent?(.audio(chunk))
        }
      }
    }

    #if DEBUG
      /// Synthesizes 100 ms of 16 kHz mono Int16 PCM: periodic quiet room tone keeps `VoiceMeter`'s
      /// room floor anchored while 220 Hz voice blocks drive active lip movement.
      private static func syntheticVoiceBlock(index: Int) -> Data {
        let sampleCount = SpeechAudio.bytesPerSecond / 20
        let isQuietRoom = (index % 14) < 2
        // Louder and softer, as talking is.
        let amplitude = isQuietRoom ? 30 : 5_000 + 9_000 * abs(sin(Double(index) * 0.9))
        let frequency = 220.0
        var data = Data(capacity: sampleCount * 2)
        for sampleIndex in 0..<sampleCount {
          let phase =
            2.0 * Double.pi * frequency * (Double(index * sampleCount + sampleIndex) / 16_000.0)
          let clamped = Int16(max(-32_767, min(32_767, Int((sin(phase) * amplitude).rounded()))))
          var le = clamped.littleEndian
          withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        return data
      }
    #endif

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
