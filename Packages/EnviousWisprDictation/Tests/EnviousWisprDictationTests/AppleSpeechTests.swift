#if os(macOS)
  import Foundation
  import Speech
  import Synchronization
  import Testing

  @testable import EnviousWisprDictation

  /// Runs Apple's real engine on the Mac, which has the same speech framework as the
  /// iPhone. The iOS Simulator has no speech engine, so this cannot run there. Skipped
  /// where the Mac has no English speech files (for example on hosted CI). One at a time, because
  /// they share what this program has reserved.
  @Suite(.serialized) struct AppleSpeechTests {
    static let english = Locale(identifier: "en_US")

    static func isReady() async -> Bool {
      await SpeechLanguage.readiness(of: english) == .ready
    }

    /// A language only the other engine writes, so that the choice reaches both.
    static let dutch = Locale(identifier: "nl-NL")

    static func hasDutch() async -> Bool {
      await AppleLanguages().complete().contains(dutch.bcp47)
    }

    @Test(.enabled("needs Apple's English speech files", isReady), .timeLimit(.minutes(1)))
    func transcribesSpeechThroughTheLastWord() async throws {
      let audio = try spokenAudio("Please move the meeting to Thursday and bring the blue folder.")
      let text = try await AppleSpeech().transcribe(audio, locale: Self.english).lowercased()
      #expect(text.contains("meeting"))
      #expect(text.contains("thursday"))
      #expect(text.contains("blue folder"))
    }

    @Test(.enabled("needs Apple's English speech files", isReady), .timeLimit(.minutes(1)))
    func silenceGivesNoText() async throws {
      let silence = Data(count: SpeechAudio.bytesPerSecond * 2)
      #expect(try await AppleSpeech().transcribe(silence, locale: Self.english).isEmpty)
    }

    /// Apple's real engine, given the audio as a microphone gives it: piece by piece.
    @Test(
      .enabled("needs Apple's English speech files", isReady),
      .timeLimit(.minutes(1)))
    func appleHearsTheWordsBeforeTheRecordingEnds() async throws {
      let audio = try spokenAudio("Please bring the blue folder to the meeting on Thursday.")
      let (pieces, feed) = AsyncStream.makeStream(of: Data.self)
      let heard = Mutex("")
      let (found, find) = AsyncStream.makeStream(of: Void.self)
      let listening = Task {
        await AppleSpeech().listen(to: pieces, locale: Self.english) { words in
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

    /// The keyboard finds itself in this place: the app downloaded the language, not the keyboard.
    @Test(.enabled("needs Apple's English speech files", isReady), .timeLimit(.minutes(1)))
    func usesALanguageThatAnotherProgramDownloaded() async {
      for locale in await AssetInventory.reservedLocales where locale.language.languageCode == "en"
      {
        #expect(await AssetInventory.release(reservedLocale: locale))
      }
      #expect(await SpeechLanguage.readiness(of: Self.english) == .ready)
    }

    @Test(.enabled("needs Apple's English speech files", isReady), .timeLimit(.minutes(1)))
    func aCancelledTryEndsWithoutWords() async throws {
      let audio = try spokenAudio("Please bring the blue folder.")
      let writing = Task { @Sendable in
        try await AppleSpeech().transcribe(audio, locale: Self.english)
      }
      writing.cancel()
      await #expect(throws: CancellationError.self) { try await writing.value }
    }

    /// As in a keyboard that iOS lets reserve nothing.
    @Test(.enabled("needs Apple's English speech files", isReady), .timeLimit(.minutes(1)))
    func writesWithoutAReservation() async throws {
      for locale in await AssetInventory.reservedLocales where locale.language.languageCode == "en"
      {
        await AssetInventory.release(reservedLocale: locale)
      }
      let engines = await AppleSpeech.Engine.all(for: Self.english)
      let engine = try #require(
        await AppleSpeech.Engine.ready(among: engines, isInstalled: { _ in false }))
      let audio = try spokenAudio("Please bring the blue folder.")
      let text = try await AppleSpeech().write(audio, with: engine).lowercased()
      #expect(text.contains("blue folder"))
      #expect(await AssetInventory.status(forModules: [engine.module]) == .supported)
    }

    private enum TestFailoverError: Error, Equatable {
      case primaryFailed
      case fallbackFailed
    }

    private static func testEngines() -> [AppleSpeech.Engine] {
      [
        .speech(SpeechTranscriber(locale: english, preset: .transcription)),
        .dictation(DictationTranscriber(locale: english, preset: .longDictation)),
      ]
    }

    private static func enginePlace(_ engine: AppleSpeech.Engine) -> Int {
      if case .speech = engine { 0 } else { 1 }
    }

    /// `installed`: Apple counts it as this program's. `here`: its files are on the device.
    @Test(
      arguments: [
        (installed: [0, 1], here: [0, 1], used: 0),
        (installed: [], here: [0], used: 0),
        (installed: [], here: [0, 1], used: 0),
        (installed: [1], here: [1], used: 1),
        (installed: [], here: [1], used: 1),
        (installed: [], here: [], used: nil),
      ] as [(installed: Set<Int>, here: Set<Int>, used: Int?)])
    func usesAnEngineThatHasTheLanguage(installed: Set<Int>, here: Set<Int>, used: Int?) async {
      let engines = Self.testEngines()
      let ready = await AppleSpeech.Engine.ready(
        among: engines, isInstalled: { installed.contains(Self.enginePlace($0)) },
        hasFiles: { here.contains(Self.enginePlace($0)) })
      #expect(ready.map(Self.enginePlace) == used)
    }

    @Test(
      arguments: [
        (installed: [0, 1], here: [0, 1], expected: [0, 1]),
        (installed: [1], here: [0, 1], expected: [0, 1]),
        (installed: [], here: [1], expected: [1]),
        (installed: [1], here: [1], expected: [1]),
        (installed: [], here: [], expected: []),
      ] as [(installed: Set<Int>, here: Set<Int>, expected: [Int])])
    func allReadyPreservesPriorityOrder(
      installed: Set<Int>, here: Set<Int>, expected: [Int]
    ) async {
      let engines = Self.testEngines()
      let ready = await AppleSpeech.Engine.allReady(
        among: engines,
        isInstalled: { installed.contains(Self.enginePlace($0)) },
        hasFiles: { here.contains(Self.enginePlace($0)) })
      #expect(ready.map(Self.enginePlace) == expected)
    }

    @Test func readyEnginesMapsEmptyAndUnreadyLocales() async throws {
      let speech = AppleSpeech()
      let engines = Self.testEngines()
      await #expect(throws: SpeechFailure.languageNotSupported) {
        try await speech.readyEngines(
          for: Self.english, allEngines: { _ in [] }, allReady: { $0 })
      }
      await #expect(throws: SpeechFailure.languageNotInstalled) {
        try await speech.readyEngines(
          for: Self.english, allEngines: { _ in engines }, allReady: { _ in [] })
      }
      let ready = try await speech.readyEngines(
        for: Self.english, allEngines: { _ in engines }, allReady: { $0 })
      #expect(ready.map(Self.enginePlace) == [0, 1])
    }

    @Test(arguments: ["hello world", ""])
    func failoverDoesNotInvokeFallbackWhenPrimarySucceeds(transcript: String) async throws {
      let speech = AppleSpeech()
      let engines = Self.testEngines()
      var attempts: [Int] = []
      var winners: [Int] = []

      let result = try await speech.transcribeWithFailover(
        engines: engines,
        run: { engine in
          attempts.append(Self.enginePlace(engine))
          return transcript
        },
        onSuccess: { engine in
          winners.append(Self.enginePlace(engine))
        })

      #expect(result == transcript)
      #expect(attempts == [0])
      #expect(winners == [0])
      #if TESTER
        #expect(speech.lastEngine == "SpeechTranscriber")
      #endif
    }

    @Test func failoverSwitchesToFallbackForTranscribeWhenPrimaryFails() async throws {
      let speech = AppleSpeech()
      let engines = Self.testEngines()
      var attempts: [Int] = []
      var winners: [Int] = []

      let result = try await speech.transcribeWithFailover(
        engines: engines,
        run: { engine in
          let place = Self.enginePlace(engine)
          attempts.append(place)
          if place == 0 { throw TestFailoverError.primaryFailed }
          return "fallback transcript"
        },
        onSuccess: { engine in
          winners.append(Self.enginePlace(engine))
        })

      #expect(result == "fallback transcript")
      #expect(attempts == [0, 1])
      #expect(winners == [1])
      #if TESTER
        #expect(speech.lastEngine == "DictationTranscriber")
      #endif
    }

    @Test func failoverSwitchesToFallbackForTranscribeTimedWhenPrimaryFails() async throws {
      let speech = AppleSpeech()
      let engines = Self.testEngines()
      var attempts: [Int] = []
      var winners: [Int] = []
      let expected = TimedTranscription(
        text: "timed fallback",
        segments: [TimedSpeechSegment(startMs: 0, endMs: 1_000, text: "timed fallback")])

      let result = try await speech.transcribeWithFailover(
        engines: engines,
        run: { engine in
          let place = Self.enginePlace(engine)
          attempts.append(place)
          if place == 0 { throw TestFailoverError.primaryFailed }
          return expected
        },
        onSuccess: { engine in
          winners.append(Self.enginePlace(engine))
        })

      #expect(result == expected)
      #expect(attempts == [0, 1])
      #expect(winners == [1])
      #if TESTER
        #expect(speech.lastEngine == "DictationTranscriber")
      #endif
    }

    @Test func failoverDoesNotRunOnCancellationError() async {
      let speech = AppleSpeech()
      let engines = Self.testEngines()
      var attempts: [Int] = []
      var winners: [Int] = []

      await #expect(throws: CancellationError.self) {
        try await speech.transcribeWithFailover(
          engines: engines,
          run: { engine in
            attempts.append(Self.enginePlace(engine))
            throw CancellationError()
          },
          onSuccess: { engine in
            winners.append(Self.enginePlace(engine))
          })
      }

      #expect(attempts == [0])
      #expect(winners.isEmpty)
      #if TESTER
        #expect(speech.lastEngine == nil)
      #endif
    }

    @Test func taskCancellationWhilePrimaryRunsSkipsFailover() async {
      let speech = AppleSpeech()
      let engines = Self.testEngines()
      let attempts = Mutex<[Int]>([])
      let (started, markStarted) = AsyncStream.makeStream(of: Void.self)
      let (release, markReleased) = AsyncStream.makeStream(of: Void.self)

      let task = Task { @Sendable in
        try await speech.transcribeWithFailover(engines: engines) { engine in
          attempts.withLock { $0.append(Self.enginePlace(engine)) }
          markStarted.yield()
          var it = release.makeAsyncIterator()
          _ = await it.next()
          throw TestFailoverError.primaryFailed
        }
      }

      var startedIt = started.makeAsyncIterator()
      _ = await startedIt.next()
      task.cancel()
      markReleased.finish()

      await #expect(throws: CancellationError.self) {
        try await task.value
      }
      #expect(attempts.withLock { $0 } == [0])
      #if TESTER
        #expect(speech.lastEngine == nil)
      #endif
    }

    @Test func alreadyCancelledTaskSkipsAllEngines() async {
      let speech = AppleSpeech()
      let engines = Self.testEngines()
      let attempts = Mutex<[Int]>([])

      let task = Task { @Sendable in
        withUnsafeCurrentTask { $0?.cancel() }
        return try await speech.transcribeWithFailover(engines: engines) { engine in
          attempts.withLock { $0.append(Self.enginePlace(engine)) }
          return "unreachable"
        }
      }

      await #expect(throws: CancellationError.self) {
        try await task.value
      }
      #expect(attempts.withLock { $0 }.isEmpty)
      #if TESTER
        #expect(speech.lastEngine == nil)
      #endif
    }

    @Test func failoverPropagatesErrorWhenAllEnginesFail() async {
      let speech = AppleSpeech()
      let engines = Self.testEngines()
      var attempts: [Int] = []
      var winners: [Int] = []

      await #expect(throws: TestFailoverError.fallbackFailed) {
        try await speech.transcribeWithFailover(
          engines: engines,
          run: { engine in
            let place = Self.enginePlace(engine)
            attempts.append(place)
            throw place == 0 ? TestFailoverError.primaryFailed : TestFailoverError.fallbackFailed
          },
          onSuccess: { engine in
            winners.append(Self.enginePlace(engine))
          })
      }

      #expect(attempts == [0, 1])
      #expect(winners.isEmpty)
      #if TESTER
        #expect(speech.lastEngine == nil)
      #endif

      await #expect(throws: SpeechFailure.languageNotInstalled) {
        try await speech.transcribeWithFailover(engines: []) { _ in "unreachable" }
      }
    }

    @Test(.enabled("needs Apple's Dutch speech files", hasDutch), .timeLimit(.minutes(1)))
    func transcribesTheChosenLanguage() async throws {
      let audio = try spokenAudio(
        "Morgen gaan we met de trein naar Amsterdam.", voice: "Xander")
      #expect(await SpeechLanguage.readiness(of: Self.dutch) == .ready)
      let text = try await AppleSpeech().transcribe(audio, locale: Self.dutch).lowercased()
      #expect(text.contains("trein"))
      #expect(text.contains("amsterdam"))
    }

    /// The list, the download and the transcription must all mean the same language. Which
    /// languages there are differs by system version, so none is named here.
    @Test func hearsEachListedLanguageAsItself() async {
      let apple = AppleLanguages()
      let listed = await apple.supported()
      #expect(!listed.isEmpty)
      for locale in listed {
        #expect(await apple.heard(as: locale)?.bcp47 == locale.bcp47)
      }
    }

    @Test func refusesALanguageNobodySupports() async {
      let klingon = Locale(identifier: "tlh")
      #expect(await SpeechLanguage.readiness(of: klingon) == .unsupported)
      await #expect(throws: SpeechFailure.languageNotSupported) {
        try await AppleSpeech().transcribe(Data(count: 3_200), locale: klingon)
      }
      await #expect(throws: SpeechFailure.languageNotSupported) {
        try await AppleSpeech().transcribeTimed(Data(count: 3_200), locale: klingon)
      }
    }
  }
#endif
