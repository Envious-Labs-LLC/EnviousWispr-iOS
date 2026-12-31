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
      let engines: [AppleSpeech.Engine] = [
        .speech(SpeechTranscriber(locale: Self.english, preset: .transcription)),
        .dictation(DictationTranscriber(locale: Self.english, preset: .longDictation)),
      ]
      func place(_ engine: AppleSpeech.Engine) -> Int {
        if case .speech = engine { 0 } else { 1 }
      }
      let ready = await AppleSpeech.Engine.ready(
        among: engines, isInstalled: { installed.contains(place($0)) },
        hasFiles: { here.contains(place($0)) })
      #expect(ready.map(place) == used)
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
    }
  }
#endif
