@preconcurrency import AVFAudio
import CoreMedia
import EnviousWisprCore
import Foundation
import Speech
import Synchronization

/// A single finalized speech span in milliseconds.
public struct TimedSpeechSegment: Equatable, Sendable {
  public let startMs: Int
  public let endMs: Int
  public let text: String

  public init(startMs: Int, endMs: Int, text: String) {
    self.startMs = startMs
    self.endMs = endMs
    self.text = text
  }
}

/// Full transcribed text paired with sanitized per-segment timing spans.
public struct TimedTranscription: Equatable, Sendable {
  public let text: String
  public let segments: [TimedSpeechSegment]

  public init(text: String, segments: [TimedSpeechSegment]) {
    self.text = text
    self.segments = segments
  }
}

extension SpeechTranscribing {
  /// Transcribes `audio` and returns timed segments, falling back proportionally across sentences
  /// when a mock or simulator provider supplies plain text only.
  public func transcribeTimed(_ audio: Data, locale: Locale) async throws -> TimedTranscription {
    if let apple = self as? AppleSpeech {
      return try await apple.transcribeTimed(audio, locale: locale)
    }
    let text = try await transcribe(audio, locale: locale)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return TimedTranscription(text: "", segments: []) }
    let mediaDurationMs = max(
      1, Int((SpeechAudio.duration(ofBytes: audio.count) * 1_000.0).rounded()))
    let segments = AppleSpeech.proportionalSegments(for: text, mediaDurationMs: mediaDurationMs)
    return TimedTranscription(text: text, segments: segments)
  }
}

/// Apple's on-device speech engine. Audio never leaves the device.
public struct AppleSpeech: SpeechTranscribing {
  /// Apple's advice is to name no more than this.
  private static let mostHints = 100
  /// 1 second of 16 kHz mono Int16 PCM streamed sequentially per step.
  public static let chunkSizeBytes = SpeechAudio.bytesPerSecond

  private let ownWords: @Sendable () -> [CustomWordEntry]
  #if TESTER
    private final class Used: Sendable { let name = Mutex<String?>(nil) }
    private let used = Used()
    public var lastEngine: String? { used.name.withLock { $0 } }
  #endif

  public init(ownWords: @escaping @Sendable () -> [CustomWordEntry] = { [] }) {
    self.ownWords = ownWords
  }

  private func readyEngines(for locale: Locale) async throws -> [Engine] {
    try await readyEngines(
      for: locale,
      allEngines: { await Engine.all(for: $0) },
      allReady: { await Engine.allReady(among: $0) }
    )
  }

  func readyEngines(
    for locale: Locale,
    allEngines: (Locale) async -> [Engine],
    allReady: ([Engine]) async -> [Engine]
  ) async throws -> [Engine] {
    #if TESTER
      used.name.withLock { $0 = nil }
    #endif
    let engines = await allEngines(locale)
    guard !engines.isEmpty else { throw SpeechFailure.languageNotSupported }
    let ready = await allReady(engines)
    guard !ready.isEmpty else { throw SpeechFailure.languageNotInstalled }
    return ready
  }

  func transcribeWithFailover<Result: Sendable>(
    engines: [Engine],
    run: (Engine) async throws -> Result,
    onSuccess: (Engine) -> Void = { _ in }
  ) async throws -> Result {
    #if TESTER
      used.name.withLock { $0 = nil }
    #endif
    guard !engines.isEmpty else { throw SpeechFailure.languageNotInstalled }
    var lastError: (any Error)?
    for engine in engines {
      try Task.checkCancellation()
      do {
        let result = try await run(engine)
        #if TESTER
          used.name.withLock { $0 = engine.name }
        #endif
        onSuccess(engine)
        return result
      } catch {
        if error is CancellationError { throw error }
        try Task.checkCancellation()
        lastError = error
      }
    }
    throw lastError ?? SpeechFailure.languageNotInstalled
  }

  public func transcribe(_ audio: Data, locale: Locale) async throws -> String {
    let engines = try await readyEngines(for: locale)
    return try await transcribeWithFailover(engines: engines) { engine in
      try await write(audio, with: engine)
    }
  }

  public func transcribeTimed(_ audio: Data, locale: Locale) async throws -> TimedTranscription {
    let engines = try await readyEngines(for: locale)
    return try await transcribeWithFailover(engines: engines) { engine in
      try await writeTimed(audio, with: engine)
    }
  }

  /// The person's own words. Only one of the two engines takes hints.
  func hint(_ analyzer: SpeechAnalyzer, for engine: Engine) async {
    guard case .dictation = engine else { return }
    let hints = AnalysisContext()
    hints.contextualStrings[.general] = ownWords().prefix(Self.mostHints).map(\.word)
    try? await analyzer.setContext(hints)
  }

  func write(_ audio: Data, with engine: Engine) async throws -> String {
    try await runAnalysis(audio, with: engine) { engine in
      try await engine.finalText().trimmingCharacters(in: .whitespacesAndNewlines)
    }
  }

  func writeTimed(_ audio: Data, with engine: Engine) async throws -> TimedTranscription {
    let mediaDurationMs = max(
      1, Int((SpeechAudio.duration(ofBytes: audio.count) * 1_000.0).rounded()))
    return try await runAnalysis(audio, with: engine) { engine in
      try await engine.finalTimedResults(mediaDurationMs: mediaDurationMs)
    }
  }

  private func runAnalysis<Result: Sendable>(
    _ audio: Data,
    with engine: Engine,
    collect: @escaping @Sendable (Engine) async throws -> Result
  ) async throws -> Result {
    if audio.isEmpty {
      return try await collectEmpty(Result.self)
    }

    let analyzer = SpeechAnalyzer(modules: [engine.module])
    await hint(analyzer, for: engine)
    guard
      let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [engine.module])
    else { throw SpeechFailure.unreadableAudio }
    guard let source = SpeechAudio.format(sampleRate: SpeechAudio.sampleRate) else {
      throw SpeechFailure.unreadableAudio
    }
    if source != format, PCMConverter(from: source, to: format) == nil {
      throw SpeechFailure.unreadableAudio
    }

    let output = Task { try await collect(engine) }
    let inputs = PCMChunkSequence(
      audio: audio, source: source, target: format, chunkSizeBytes: Self.chunkSizeBytes)
    return try await withTaskCancellationHandler {
      do {
        // Told to stop before it starts, the engine would never answer.
        try Task.checkCancellation()
        try await analyzer.start(inputSequence: inputs)
        // Without this the engine keeps its last guess to itself and the ending is lost.
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await output.value
      } catch {
        output.cancel()
        await analyzer.cancelAndFinishNow()
        throw error
      }
    } onCancel: {
      // The engine takes no notice of a cancelled task: it goes on, beside the next try.
      Task { await analyzer.cancelAndFinishNow() }
    }
  }

  private func collectEmpty<Result>(_ type: Result.Type) async throws -> Result {
    if type == String.self, let empty = "" as? Result { return empty }
    if type == TimedTranscription.self,
      let empty = TimedTranscription(text: "", segments: []) as? Result
    {
      return empty
    }
    throw SpeechFailure.unreadableAudio
  }

  /// Pull-based bounded chunk sequence: converts and yields one `chunkSizeBytes` slice per demand
  /// with cooperative yields between chunks so multi-minute files do not queue unbounded buffers.
  private struct PCMChunkSequence: AsyncSequence, Sendable {
    typealias Element = AnalyzerInput

    let audio: Data
    let source: AVAudioFormat
    let target: AVAudioFormat
    let chunkSizeBytes: Int

    struct AsyncIterator: AsyncIteratorProtocol {
      let audio: Data
      let source: AVAudioFormat
      let target: AVAudioFormat
      let chunkSizeBytes: Int
      var cursor: Data.Index
      var converter: PCMConverter?
      var flushedConverter = false
      var yieldedFirst = false

      init(audio: Data, source: AVAudioFormat, target: AVAudioFormat, chunkSizeBytes: Int) {
        self.audio = audio
        self.source = source
        self.target = target
        self.chunkSizeBytes = Swift.max(MemoryLayout<Int16>.size, chunkSizeBytes)
        self.cursor = audio.startIndex
        self.converter = source == target ? nil : PCMConverter(from: source, to: target)
      }

      mutating func next() async throws -> AnalyzerInput? {
        while cursor < audio.endIndex {
          try Task.checkCancellation()
          if yieldedFirst {
            await Task.yield()
          }
          yieldedFirst = true
          let end = Swift.min(cursor + chunkSizeBytes, audio.endIndex)
          let slice = audio[cursor..<end]
          cursor = end
          guard let piece = SpeechAudio.buffer(from: slice, format: source) else { continue }
          if let converter {
            if let converted = try converter.convert(piece) {
              return AnalyzerInput(buffer: converted)
            }
          } else {
            return AnalyzerInput(buffer: piece)
          }
        }
        if !flushedConverter {
          flushedConverter = true
          try Task.checkCancellation()
          if let converter, let rest = try converter.convert(nil) {
            return AnalyzerInput(buffer: rest)
          }
        }
        return nil
      }
    }

    func makeAsyncIterator() -> AsyncIterator {
      AsyncIterator(
        audio: audio, source: source, target: target, chunkSizeBytes: chunkSizeBytes)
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

  /// Sanitizes `CMTimeRange` spans from `SpeechAnalyzer` modules into valid, monotonic,
  /// non-overlapping millisecond segments clamped within `[0, mediaDurationMs]`.
  package static func sanitizeSegments(
    _ raw: [(range: CMTimeRange, text: String)],
    mediaDurationMs: Int?
  ) -> [TimedSpeechSegment] {
    var segments: [TimedSpeechSegment] = []
    var lastEndMs = 0

    for item in raw {
      let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty else { continue }

      let range = item.range
      guard range.isValid, !range.isIndefinite,
        range.start.isNumeric, range.duration.isNumeric
      else { continue }

      let startSec = range.start.seconds
      let endSec = range.end.seconds
      guard startSec.isFinite, endSec.isFinite else { continue }

      var startMs = max(0, Int((startSec * 1_000.0).rounded()))
      var endMs = max(0, Int((endSec * 1_000.0).rounded()))
      startMs = max(startMs, lastEndMs)

      if let mediaDurationMs, mediaDurationMs > 0 {
        if startMs >= mediaDurationMs {
          if let lastIdx = segments.indices.last {
            let prev = segments[lastIdx]
            segments[lastIdx] = TimedSpeechSegment(
              startMs: prev.startMs, endMs: prev.endMs, text: prev.text + " " + text)
          } else {
            let clampedStart = max(0, mediaDurationMs - 1)
            segments.append(
              TimedSpeechSegment(startMs: clampedStart, endMs: mediaDurationMs, text: text))
            lastEndMs = mediaDurationMs
          }
          continue
        }
        endMs = min(endMs, mediaDurationMs)
        endMs = max(endMs, startMs + 1)
      } else {
        endMs = max(endMs, startMs + 1)
      }

      segments.append(TimedSpeechSegment(startMs: startMs, endMs: endMs, text: text))
      lastEndMs = endMs
    }

    return segments
  }

  /// Splits plain text proportionally across sentences when an engine supplies text without timing.
  package static func proportionalSegments(
    for text: String,
    mediaDurationMs: Int
  ) -> [TimedSpeechSegment] {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    let totalMs = max(1, mediaDurationMs)

    var sentences: [String] = []
    trimmed.enumerateSubstrings(
      in: trimmed.startIndex..<trimmed.endIndex,
      options: .bySentences
    ) { substring, _, _, _ in
      if let piece = substring?.trimmingCharacters(in: .whitespacesAndNewlines), !piece.isEmpty {
        sentences.append(piece)
      }
    }
    if sentences.isEmpty {
      sentences = [trimmed]
    }
    if totalMs < sentences.count {
      return [TimedSpeechSegment(startMs: 0, endMs: totalMs, text: trimmed)]
    }

    let weights = sentences.map { max(1, $0.count) }
    let totalWeight = max(1, weights.reduce(0, +))
    var result: [TimedSpeechSegment] = []
    var cursor = 0
    var accumulatedWeight = 0
    for (idx, sentence) in sentences.enumerated() {
      let startMs = cursor
      let endMs: Int
      if idx == sentences.count - 1 {
        endMs = totalMs
      } else {
        accumulatedWeight += weights[idx]
        let remaining = sentences.count - 1 - idx
        let target = (totalMs * accumulatedWeight) / totalWeight
        endMs = max(startMs + 1, min(totalMs - remaining, target))
      }
      result.append(TimedSpeechSegment(startMs: startMs, endMs: endMs, text: sentence))
      cursor = endMs
    }
    return result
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

    /// All engines that can write now, preserving `engines` priority order. An engine whose files
    /// are here needs no reservation to write (measured on a Mac), so a keyboard that iOS lets
    /// reserve nothing still uses it.
    static func allReady(
      among engines: [Engine],
      isInstalled: (Engine) async -> Bool = { await $0.status() == .installed },
      hasFiles: (Engine) async -> Bool = { await $0.hasFiles() }
    ) async -> [Engine] {
      var ready: [Engine] = []
      ready.reserveCapacity(engines.count)
      for engine in engines {
        if await isInstalled(engine) {
          ready.append(engine)
        } else if await hasFiles(engine) {
          ready.append(engine)
        }
      }
      return ready
    }

    /// The first that can write now.
    static func ready(
      among engines: [Engine],
      isInstalled: (Engine) async -> Bool = { await $0.status() == .installed },
      hasFiles: (Engine) async -> Bool = { await $0.hasFiles() }
    ) async -> Engine? {
      await allReady(among: engines, isInstalled: isInstalled, hasFiles: hasFiles).first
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

    private func collectFinalResults() async throws -> (
      text: String, spans: [(range: CMTimeRange, text: String)]
    ) {
      var text = ""
      var spans: [(range: CMTimeRange, text: String)] = []
      switch self {
      case .speech(let transcriber):
        for try await result in transcriber.results where result.isFinal {
          let piece = String(result.text.characters)
          text += piece
          spans.append((result.range, piece))
        }
      case .dictation(let transcriber):
        for try await result in transcriber.results where result.isFinal {
          let piece = String(result.text.characters)
          text += piece
          spans.append((result.range, piece))
        }
      }
      return (text: text, spans: spans)
    }

    func finalText() async throws -> String {
      try await collectFinalResults().text
    }

    func finalTimedResults(mediaDurationMs: Int?) async throws -> TimedTranscription {
      let collected = try await collectFinalResults()
      let trimmedFull = collected.text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmedFull.isEmpty else { return TimedTranscription(text: "", segments: []) }
      var segments = AppleSpeech.sanitizeSegments(
        collected.spans, mediaDurationMs: mediaDurationMs)
      if segments.isEmpty {
        let fallbackEnd = max(1, mediaDurationMs ?? 1_000)
        segments = [TimedSpeechSegment(startMs: 0, endMs: fallbackEnd, text: trimmedFull)]
      }
      return TimedTranscription(text: trimmedFull, segments: segments)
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
