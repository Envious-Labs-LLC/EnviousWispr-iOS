#if os(macOS)
  import AVFAudio
  import Foundation
  import Speech
  import Testing

  @testable import EnviousWisprDictation

  /// Runs Apple's real engine on the Mac, which has the same speech framework as the
  /// iPhone. The iOS Simulator has no speech engine, so this cannot run there. Skipped
  /// where the Mac has no English speech files (for example on hosted CI).
  @Suite(.serialized) struct AppleSpeechTests {
    static let english = Locale(identifier: "en_US")

    static func isReady() async -> Bool {
      await SpeechLanguage.readiness(of: english) == .ready
    }

    /// A language only the other engine writes, so that the choice reaches both.
    static let dutch = Locale(identifier: "nl-NL")

    static func hasDutch() async -> Bool {
      await AppleLanguages().downloaded().contains(dutch.bcp47)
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

    /// The keyboard finds itself in this place: the app downloaded the language, not the keyboard.
    @Test(.enabled("needs Apple's English speech files", isReady), .timeLimit(.minutes(1)))
    func usesALanguageThatAnotherProgramDownloaded() async {
      for locale in await AssetInventory.reservedLocales where locale.language.languageCode == "en"
      {
        #expect(await AssetInventory.release(reservedLocale: locale))
      }
      #expect(await SpeechLanguage.readiness(of: Self.english) == .ready)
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

    /// Speaks `sentence` with the Mac's own voice into the app's audio shape.
    private func spokenAudio(_ sentence: String, voice: String? = nil) throws -> Data {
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
  }
#endif
