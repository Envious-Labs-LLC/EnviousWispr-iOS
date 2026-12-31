import AVFAudio
import Foundation
import Observation
import Synchronization
import Testing

@testable import EnviousWisprDictation

@MainActor @Observable final class FakeMicrophone: Microphone {
  enum Call: Equatable { case start, stop, cancel }
  var onEvent: ((MicrophoneEvent) -> Void)?
  private(set) var calls: [Call] = []
  private(set) var signs = 0
  /// Says that it has stopped before `stop` returns, as the Simulator's microphone does.
  @ObservationIgnored var answersAtOnce = false

  func start() { calls.append(.start) }
  func stop() {
    calls.append(.stop)
    if answersAtOnce { send(.stopped) }
  }
  func cancel() { calls.append(.cancel) }
  func keepAlive() { signs += 1 }

  func send(_ event: MicrophoneEvent) { onEvent?(event) }
  func speak(seconds: Double = 1) {
    send(.audio(Data(count: Int(seconds * Double(SpeechAudio.bytesPerSecond)))))
  }
}

final class FakeSpeech: SpeechTranscribing {
  private let answers: Mutex<[Result<String, SpeechFailure>]>
  private let heard = Mutex<[Int]>([])
  private let languages = Mutex<[String]>([])
  private let asked = AsyncStream.makeStream(of: Void.self)
  var heardByteCounts: [Int] { heard.withLock { $0 } }
  var heardLanguages: [String] { languages.withLock { $0 } }

  init(_ answers: [Result<String, SpeechFailure>]) { self.answers = Mutex(answers) }
  convenience init(_ answers: Result<String, SpeechFailure>...) { self.init(answers) }

  func transcribe(_ audio: Data, locale: Locale) async throws -> String {
    heard.withLock { $0.append(audio.count) }
    languages.withLock { $0.append(locale.identifier) }
    asked.continuation.yield()
    return try answers.withLock { $0.removeFirst() }.get()
  }

  /// Waits until it has been asked this often. For one waiter, once.
  func hasHeard(_ times: Int) async -> Bool {
    var left = times
    for await _ in asked.stream {
      left -= 1
      if left == 0 { return true }
    }
    return false
  }
}

#if os(macOS)
  /// Speaks `sentence` with the Mac's own voice into the app's audio shape.
  func spokenAudio(_ sentence: String, voice: String? = nil) throws -> Data {
    let file = FileManager.default.temporaryDirectory
      .appending(path: "ew-speech-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: file) }
    let say = Process()
    say.executableURL = URL(filePath: "/usr/bin/say")
    say.arguments =
      (voice.map { ["-v", $0] } ?? []) + ["-o", file.path, "--data-format=LEI16@16000", sentence]
    try say.run()
    say.waitUntilExit()
    try #require(say.terminationStatus == 0)
    let recording = try AVAudioFile(
      forReading: file, commonFormat: .pcmFormatInt16, interleaved: true)
    let buffer = try #require(
      AVAudioPCMBuffer(
        pcmFormat: recording.processingFormat, frameCapacity: AVAudioFrameCount(recording.length))
    )
    try recording.read(into: buffer)
    return SpeechAudio.data(from: buffer)
  }
#endif

/// What a tone in `SpeechAudio` sounds like: how many times a second it swings, and how far.
func tone(in audio: Data) -> (frequency: Double, amplitude: Double) {
  let samples = audio.withUnsafeBytes { bytes in
    (0..<bytes.count / 2).map {
      Double(bytes.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) / 32_768
    }
  }
  let rises = zip(samples, samples.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
  let power = samples.reduce(0) { $0 + $1 * $1 } / Double(samples.count)
  return (Double(rises) / SpeechAudio.duration(ofBytes: audio.count), (2 * power).squareRoot())
}

/// Never answers until it is told to stop, and then only `late`.
final class HangingSpeech: SpeechTranscribing {
  private let late: String
  private let tries = Mutex(0)
  private let silence = AsyncStream.makeStream(of: Void.self)

  init(late: String) { self.late = late }

  /// Only the first try hangs.
  func transcribe(_ audio: Data, locale: Locale) async throws -> String {
    let isFirst = tries.withLock { tries in
      tries += 1
      return tries == 1
    }
    guard isFirst else { return "Second time lucky." }
    // Ends only when this try is cancelled.
    for await _ in silence.stream {}
    return late
  }
}

extension DictationJournal {
  /// Returns once everything asked of the journal before is done.
  func settled() {}
}

/// Stands in for elapsed time: a pause ends only when the test says so.
final class ManualPause: Sendable {
  private struct State {
    var waiting: [(id: UUID, length: Duration, resume: CheckedContinuation<Void, any Error>)] = []
    var passes: [Duration] = []
    var cancelled: Set<UUID> = []
  }
  private let state = Mutex(State())

  func callAsFunction(_ length: Duration) async throws {
    let id = UUID()
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (resume: CheckedContinuation<Void, any Error>) in
        let answer: Result<Void, any Error>? = state.withLock { state in
          if state.cancelled.contains(id) { return .failure(CancellationError()) }
          if let pass = state.passes.firstIndex(of: length) {
            state.passes.remove(at: pass)
            return .success(())
          }
          state.waiting.append((id, length, resume))
          return nil
        }
        if let answer { resume.resume(with: answer) }
      }
    } onCancel: {
      let resume = state.withLock { state -> CheckedContinuation<Void, any Error>? in
        state.cancelled.insert(id)
        guard let index = state.waiting.firstIndex(where: { $0.id == id }) else { return nil }
        return state.waiting.remove(at: index).resume
      }
      resume?.resume(throwing: CancellationError())
    }
  }

  /// Lets one pause of this length end, whether it has begun yet or not.
  func elapse(_ length: Duration) {
    let resume = state.withLock { state -> CheckedContinuation<Void, any Error>? in
      guard let index = state.waiting.firstIndex(where: { $0.length == length }) else {
        state.passes.append(length)
        return nil
      }
      return state.waiting.remove(at: index).resume
    }
    resume?.resume()
  }
}

/// A clock that only the test moves, for what happens when time has passed since something else.
@MainActor @Observable final class ManualClock {
  /// How many pauses of each length have begun. One that has not begun does not notice the clock
  /// being moved, so a test waits for it here.
  private(set) var begun: [Duration: Int] = [:]
  /// How many pauses the clock has ended, those given up before not counted.
  private(set) var ranOut = 0
  @ObservationIgnored private var now = Duration.zero
  @ObservationIgnored private var waiting:
    [UUID: (until: Duration, resume: CheckedContinuation<Void, Never>)] = [:]

  func pause(for length: Duration) async throws {
    let id = UUID()
    await withTaskCancellationHandler {
      await withCheckedContinuation { resume in
        waiting[id] = (now + length, resume)
        begun[length, default: 0] += 1
      }
    } onCancel: {
      Task { @MainActor in end(id) }
    }
    try Task.checkCancellation()
  }

  func advance(by length: Duration) {
    now += length
    for id in waiting.filter({ $0.value.until <= now }).keys {
      ranOut += 1
      end(id)
    }
  }

  private func end(_ id: UUID) { waiting.removeValue(forKey: id)?.resume.resume() }
}

/// Waits for an observable change. Returns false if it never comes.
@MainActor func eventually(
  within deadline: Duration = .seconds(10), _ condition: @escaping @MainActor () -> Bool
) async -> Bool {
  let (changes, changed) = AsyncStream.makeStream(of: Void.self)
  let giveUp = Task {
    try? await Task.sleep(for: deadline)  // deadline-fallback: bounds the signal wait below
    changed.finish()
  }
  defer { giveUp.cancel() }
  var iterator = changes.makeAsyncIterator()
  while true {
    let isMet = withObservationTracking(condition) { changed.yield() }
    if isMet { return true }
    if await iterator.next() == nil { return false }
  }
}
