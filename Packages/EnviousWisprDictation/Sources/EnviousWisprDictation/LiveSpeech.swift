import AVFAudio
import Foundation
import Speech

/// Words while the person still speaks, for show only. What a dictation becomes is written by
/// `SpeechTranscribing` from the whole recording, so these may be wrong, late or missing.
public protocol LiveTranscribing: Sendable {
  /// Reports everything heard so far each time it changes, until `audio` ends or the task is
  /// cancelled. Says nothing when it cannot hear. `audio` is in the shape of `SpeechAudio`.
  func listen(
    to audio: AsyncStream<Data>, locale: Locale, heard: @escaping @Sendable (String) async -> Void
  ) async
}

extension AppleSpeech: LiveTranscribing {
  public func listen(
    to audio: AsyncStream<Data>, locale: Locale, heard: @escaping @Sendable (String) async -> Void
  ) async {
    guard let engine = await Engine.ready(among: Engine.all(for: locale, isLive: true)),
      let source = SpeechAudio.format(sampleRate: SpeechAudio.sampleRate),
      let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [engine.module])
    else { return }
    let converter = source == format ? nil : PCMConverter(from: source, to: format)
    guard source == format || converter != nil, !Task.isCancelled else { return }

    let analyzer = SpeechAnalyzer(modules: [engine.module])
    await hint(analyzer, for: engine)
    let words = Task { try? await engine.liveText(heard) }
    let (inputs, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
    await withTaskCancellationHandler {
      do {
        // Told to stop before it starts, the engine would never answer.
        try Task.checkCancellation()
        try await analyzer.start(inputSequence: inputs)
        for await piece in audio {
          guard let buffer = SpeechAudio.buffer(from: piece, format: source) else { continue }
          guard let converter else {
            feed.yield(AnalyzerInput(buffer: buffer))
            continue
          }
          if let converted = try converter.convert(buffer) {
            feed.yield(AnalyzerInput(buffer: converted))
          }
        }
      } catch {}
    } onCancel: {
      // The engine takes no notice of a cancelled task.
      Task { await analyzer.cancelAndFinishNow() }
    }
    feed.finish()
    // Nobody waits for the last guess: the whole recording is about to be written.
    await analyzer.cancelAndFinishNow()
    words.cancel()
    _ = await words.value
  }
}

extension AppleSpeech.Engine {
  /// What is certain, followed by the guess for what came last.
  fileprivate func liveText(_ heard: @Sendable (String) async -> Void) async throws {
    var certain = ""
    func take(_ text: AttributedString, isFinal: Bool) async {
      let text = String(text.characters)
      if isFinal { certain += text }
      let all = isFinal ? certain : certain + text
      await heard(all.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    switch self {
    case .speech(let transcriber):
      for try await result in transcriber.results {
        await take(result.text, isFinal: result.isFinal)
      }
    case .dictation(let transcriber):
      for try await result in transcriber.results {
        await take(result.text, isFinal: result.isFinal)
      }
    }
  }
}
