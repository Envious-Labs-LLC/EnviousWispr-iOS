import AVFAudio
import EnviousWisprCore
import Foundation
import Speech
import Synchronization

/// Apple's on-device speech engine. Audio never leaves the device.
public struct AppleSpeech: SpeechTranscribing {
  /// Apple's advice is to name no more than this.
  private static let mostHints = 100

  private let ownWords: @Sendable () -> [CustomWordEntry]
  #if TESTER
    private final class Used: Sendable { let name = Mutex<String?>(nil) }
    private let used = Used()
    public var lastEngine: String? { used.name.withLock { $0 } }
  #endif

  public init(ownWords: @escaping @Sendable () -> [CustomWordEntry] = { [] }) {
    self.ownWords = ownWords
  }

  public func transcribe(_ audio: Data, locale: Locale) async throws -> String {
    #if TESTER
      used.name.withLock { $0 = nil }
    #endif
    let engines = await Engine.all(for: locale)
    guard !engines.isEmpty else { throw SpeechFailure.languageNotSupported }
    guard let engine = await Engine.ready(among: engines) else {
      throw SpeechFailure.languageNotInstalled
    }
    return try await write(audio, with: engine)
  }

  /// The person's own words. Only one of the two engines takes hints.
  func hint(_ analyzer: SpeechAnalyzer, for engine: Engine) async {
    guard case .dictation = engine else { return }
    let hints = AnalysisContext()
    hints.contextualStrings[.general] = ownWords().prefix(Self.mostHints).map(\.word)
    try? await analyzer.setContext(hints)
  }

  func write(_ audio: Data, with engine: Engine) async throws -> String {
    guard !audio.isEmpty else { return "" }
    #if TESTER
      used.name.withLock { $0 = engine.name }
    #endif

    let analyzer = SpeechAnalyzer(modules: [engine.module])
    await hint(analyzer, for: engine)
    guard
      let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [engine.module])
    else { throw SpeechFailure.unreadableAudio }

    let words = Task { try await engine.finalText() }
    let (inputs, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
    return try await withTaskCancellationHandler {
      do {
        // Told to stop before it starts, the engine would never answer.
        try Task.checkCancellation()
        try await analyzer.start(inputSequence: inputs)
        try Self.feed(audio, as: format) { feed.yield(AnalyzerInput(buffer: $0)) }
        feed.finish()
        // Without this the engine keeps its last guess to itself and the ending is lost.
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await words.value.trimmingCharacters(in: .whitespacesAndNewlines)
      } catch {
        feed.finish()
        words.cancel()
        await analyzer.cancelAndFinishNow()
        throw error
      }
    } onCancel: {
      // The engine takes no notice of a cancelled task: it goes on, beside the next try.
      Task { await analyzer.cancelAndFinishNow() }
    }
  }

  /// Hands the recording over one second at a time in the engine's own format.
  static func feed(
    _ audio: Data, as format: AVAudioFormat, to receive: (AVAudioPCMBuffer) -> Void
  ) throws {
    guard let source = SpeechAudio.format(sampleRate: SpeechAudio.sampleRate) else {
      throw SpeechFailure.unreadableAudio
    }
    let converter = source == format ? nil : PCMConverter(from: source, to: format)
    if source != format, converter == nil { throw SpeechFailure.unreadableAudio }

    var start = audio.startIndex
    while start < audio.endIndex {
      let end = min(start + SpeechAudio.bytesPerSecond, audio.endIndex)
      if let piece = SpeechAudio.buffer(from: audio[start..<end], format: source) {
        if let converter {
          if let converted = try converter.convert(piece) { receive(converted) }
        } else {
          receive(piece)
        }
      }
      start = end
    }
    if let rest = try converter?.convert(nil) { receive(rest) }
  }

  /// `SpeechTranscriber` where the device and language allow it, else `DictationTranscriber`.
  enum Engine: Sendable {
    case speech(SpeechTranscriber)
    case dictation(DictationTranscriber)

    /// The list of languages, the download and the transcription all ask here, so that they mean
    /// the same one.
    static func best(for locale: Locale) async -> Engine? { await all(for: locale).first }

    /// Those that write the language itself, else those that write the closest one. The better
    /// engine first. `isLive` for guesses while the person speaks.
    static func all(for locale: Locale, isLive: Bool = false) async -> [Engine] {
      let hasSpeech = SpeechTranscriber.isAvailable
      func isSame(_ other: Locale) -> Bool { other.bcp47 == locale.bcp47 }
      var speech = hasSpeech ? await SpeechTranscriber.supportedLocales.first(where: isSame) : nil
      var dictation = await DictationTranscriber.supportedLocales.first(where: isSame)
      if speech == nil, dictation == nil {
        speech = hasSpeech ? await SpeechTranscriber.supportedLocale(equivalentTo: locale) : nil
        dictation = await DictationTranscriber.supportedLocale(equivalentTo: locale)
      }
      return [
        speech.map { Self.speech($0, isLive: isLive) },
        dictation.map { Self.dictation($0, isLive: isLive) },
      ].compactMap(\.self)
    }

    /// The first that can write now. An engine whose files are here needs no reservation to write
    /// (measured on a Mac), so a keyboard that iOS lets reserve nothing still uses it.
    static func ready(
      among engines: [Engine],
      isInstalled: (Engine) async -> Bool = { await $0.status() == .installed },
      hasFiles: (Engine) async -> Bool = { await $0.hasFiles() }
    ) async -> Engine? {
      for engine in engines {
        if await isInstalled(engine) { return engine }
        if await hasFiles(engine) { return engine }
      }
      return nil
    }

    private static func speech(_ locale: Locale, isLive: Bool) -> Engine {
      guard isLive else {
        return .speech(SpeechTranscriber(locale: locale, preset: .transcription))
      }
      // The usual live preset takes about two seconds to show a word, this about half a second
      // (measured on a Mac).
      return .speech(
        SpeechTranscriber(
          locale: locale, transcriptionOptions: [],
          reportingOptions: [.volatileResults, .fastResults], attributeOptions: []))
    }

    private static func dictation(_ locale: Locale, isLive: Bool) -> Engine {
      .dictation(
        DictationTranscriber(
          locale: locale, preset: isLive ? .progressiveLongDictation : .longDictation))
    }

    /// Apple counts a language as installed only for a program that reserved it, and may drop a
    /// reservation that was not used for a while. So the keyboard reserves what the app
    /// downloaded, instead of counting on the app's reservation. Reserving downloads nothing.
    func status() async -> AssetInventory.Status {
      let status = await AssetInventory.status(forModules: [module])
      guard status == .supported, let locale = module.selectedLocales.first else { return status }
      let reserved = await AssetInventory.reservedLocales
      if !reserved.contains(locale), reserved.count >= AssetInventory.maximumReservedLocales,
        let other = reserved.first
      {
        await AssetInventory.release(reservedLocale: other)
      }
      _ = try? await AssetInventory.reserve(locale: locale)
      return await AssetInventory.status(forModules: [module])
    }

    /// Whether Apple's files are on the device, whoever downloaded them.
    private func hasFiles() async -> Bool {
      let installed =
        switch self {
        case .speech: await SpeechTranscriber.installedLocales
        case .dictation: await DictationTranscriber.installedLocales
        }
      return module.selectedLocales.contains { locale in
        installed.contains { $0.bcp47 == locale.bcp47 }
      }
    }

    #if TESTER
      fileprivate var name: String {
        switch self {
        case .speech: "SpeechTranscriber"
        case .dictation: "DictationTranscriber"
        }
      }
    #endif

    var module: any LocaleDependentSpeechModule {
      switch self {
      case .speech(let transcriber): transcriber
      case .dictation(let transcriber): transcriber
      }
    }

    func finalText() async throws -> String {
      var text = ""
      switch self {
      case .speech(let transcriber):
        for try await result in transcriber.results where result.isFinal {
          text += String(result.text.characters)
        }
      case .dictation(let transcriber):
        for try await result in transcriber.results where result.isFinal {
          text += String(result.text.characters)
        }
      }
      return text
    }
  }
}

/// Whether a language is ready to use.
public enum SpeechLanguage {
  public enum Readiness: Equatable, Sendable { case unsupported, needsDownload, downloading, ready }

  public static func readiness(of locale: Locale) async -> Readiness {
    guard let engine = await AppleSpeech.Engine.best(for: locale) else { return .unsupported }
    switch await engine.status() {
    case .installed: return .ready
    case .downloading: return .downloading
    case .supported: return .needsDownload
    case .unsupported: return .unsupported
    @unknown default: return .unsupported
    }
  }
}
