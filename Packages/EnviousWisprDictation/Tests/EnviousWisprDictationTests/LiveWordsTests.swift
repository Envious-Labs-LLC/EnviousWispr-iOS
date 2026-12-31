import Foundation
import Synchronization
import Testing

@testable import EnviousWisprDictation

/// Says what the test tells it to.
private final class FakeLive: LiveTranscribing {
  struct Listener {
    let language: String
    var bytes = 0
    var hasEnded = false
    let heard: @Sendable (String) async -> Void
  }
  private let state = Mutex<[Listener]>([])
  /// Keeps Apple's engine, whatever it is told, until `letGo`.
  private let hangs: Bool
  private let hold = AsyncStream.makeStream(of: Void.self)

  func letGo() { hold.continuation.finish() }

  init(hangs: Bool = false) { self.hangs = hangs }

  var listeners: [Listener] { state.withLock { $0 } }

  func listen(
    to audio: AsyncStream<Data>, locale: Locale, heard: @escaping @Sendable (String) async -> Void
  ) async {
    let place = state.withLock { state in
      state.append(Listener(language: locale.identifier, heard: heard))
      return state.count - 1
    }
    for await piece in audio {
      state.withLock { $0[place].bytes += piece.count }
      await heard("\(state.withLock { $0[place].bytes } / SpeechAudio.bytesPerSecond) s")
    }
    if hangs {
      let stuck = Task.detached { [hold] in for await _ in hold.stream {} }
      await stuck.value
    }
    state.withLock { $0[place].hasEnded = true }
  }
}

@MainActor struct LiveWordsTests {
  let microphone = FakeMicrophone()
  let pause = ManualPause()
  let english = Locale(identifier: "en_US")

  private func session(_ speech: FakeSpeech, live: FakeLive?) -> DictationSession {
    DictationSession(
      microphone: microphone, speech: speech, live: live,
      pause: { [pause] in try await pause($0) })
  }

  @Test func wordsShowWhileThePersonSpeaksAndStayForTheWriting() async {
    let live = FakeLive()
    let session = session(FakeSpeech(.success("Two seconds.")), live: live)
    session.start(locale: english)
    #expect(session.liveWords.isEmpty)
    microphone.speak()
    #expect(await eventually { session.liveWords == "1 s" })
    microphone.speak()
    #expect(await eventually { session.liveWords == "2 s" })
    session.finish()
    microphone.send(.stopped)
    #expect(session.liveWords == "2 s", "they stand until the text is there")
    #expect(await eventually { session.phase == .idle })
    #expect(live.listeners.map(\.hasEnded) == [true])

    session.start(locale: english)
    #expect(session.liveWords.isEmpty, "a new dictation starts without the old words")
  }

  @Test func theTextComesFromTheWholeRecordingAndNotFromTheLiveWords() async {
    let speech = FakeSpeech(.success("The real words."))
    let session = session(speech, live: FakeLive())
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }
    session.start(locale: english)
    microphone.speak()
    #expect(await eventually { session.liveWords == "1 s" })
    session.finish()
    microphone.speak()
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["The real words."])
    #expect(speech.heardByteCounts == [2 * SpeechAudio.bytesPerSecond])
  }

  @Test func liveWordsThatNeverEndDoNotHoldTheTextBack() async {
    let session = session(FakeSpeech(.success("Here.")), live: FakeLive(hangs: true))
    session.start(locale: english)
    microphone.speak()
    #expect(await eventually { session.liveWords == "1 s" })
    session.finish()
    microphone.send(.stopped)
    #expect(session.phase == .transcribing)
    pause.elapse(DictationSession.Limits().liveRest)
    #expect(await eventually { session.phase == .idle })
  }

  @Test func aTextThatFoundNoFreeEngineIsWrittenOnceTheLiveWordsHaveEnded() async {
    let live = FakeLive(hangs: true)
    let speech = FakeSpeech(.failure(.languageNotInstalled), .success("Here after all."))
    let session = session(speech, live: live)
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }
    session.start(locale: english)
    microphone.speak()
    #expect(await eventually { session.liveWords == "1 s" })
    session.finish()
    microphone.send(.stopped)
    pause.elapse(DictationSession.Limits().liveRest)
    #expect(await speech.hasHeard(1))
    #expect(session.phase == .transcribing)
    live.letGo()
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["Here after all."])
    let whole = SpeechAudio.bytesPerSecond
    #expect(speech.heardByteCounts == [whole, whole], "each time from the whole recording")
  }

  @Test func anotherLanguageHearsTheRecordingFromItsBeginning() async throws {
    let live = FakeLive()
    let session = session(FakeSpeech(), live: live)
    session.start(locale: english)
    microphone.speak()
    #expect(await eventually { session.liveWords == "1 s" })
    session.use(Locale(identifier: "de_DE"))
    microphone.speak()
    #expect(await eventually { session.liveWords == "2 s" })
    #expect(live.listeners.map(\.language) == ["en_US", "de_DE"])
    #expect(live.listeners.map(\.hasEnded) == [true, false])
  }

  @Test func aCancelledDictationLeavesNoWords() async {
    let live = FakeLive()
    let session = session(FakeSpeech(), live: live)
    session.start(locale: english)
    microphone.speak()
    #expect(await eventually { session.liveWords == "1 s" })
    session.cancel()
    #expect(session.liveWords.isEmpty)
    session.start(locale: english)
    microphone.speak(seconds: 3)
    #expect(await eventually { session.liveWords == "3 s" }, "the next one hears only itself")
  }

  @Test func nothingListensWithoutBeingAskedTo() async {
    let session = session(FakeSpeech(.success("Hello.")), live: nil)
    session.start(locale: english)
    microphone.speak()
    session.finish()
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(session.liveWords.isEmpty)
  }

  #if os(macOS)
    /// Apple's real engine, given the audio as a microphone gives it: piece by piece.
    @Test(
      .enabled("needs Apple's English speech files", AppleSpeechTests.isReady),
      .timeLimit(.minutes(1)))
    func appleHearsTheWordsBeforeTheRecordingEnds() async throws {
      let audio = try spokenAudio("Please bring the blue folder to the meeting on Thursday.")
      let (pieces, feed) = AsyncStream.makeStream(of: Data.self)
      let heard = Mutex("")
      let (found, find) = AsyncStream.makeStream(of: Void.self)
      let listening = Task {
        await AppleSpeech().listen(to: pieces, locale: Locale(identifier: "en_US")) { words in
          heard.withLock { $0 = words.lowercased() }
          if words.lowercased().contains("blue folder") { find.yield() }
        }
        find.finish()
      }
      let step = SpeechAudio.bytesPerSecond / 10
      for start in stride(from: 0, to: audio.count, by: step) {
        feed.yield(audio.subdata(in: start..<min(start + step, audio.count)))
      }
      // The recording has not ended here: the stream is still open.
      var words = found.makeAsyncIterator()
      #expect(await words.next() != nil)
      feed.finish()
      await listening.value
      #expect(heard.withLock { $0 }.contains("blue folder"))
    }
  #endif
}
