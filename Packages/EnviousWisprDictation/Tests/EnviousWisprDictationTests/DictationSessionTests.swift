import Foundation
import Testing

@testable import EnviousWisprDictation

@MainActor struct DictationSessionTests {
  let microphone = FakeMicrophone()
  let pause = ManualPause()
  let english = Locale(identifier: "en_US")

  func session(_ speech: FakeSpeech, longest: Int = 300, warning: Int = 60) -> DictationSession {
    var limits = DictationSession.Limits()
    limits.longestSeconds = longest
    limits.warningSeconds = warning
    return DictationSession(
      microphone: microphone, speech: speech, limits: limits,
      pause: { [pause] in try await pause($0) })
  }

  @Test func speechBecomesText() async {
    let speech = FakeSpeech(.success("Hello there."))
    let session = session(speech)
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }

    session.start(locale: english)
    #expect(session.phase == .starting)
    microphone.speak()
    #expect(session.phase == .listening)
    session.finish()
    #expect(session.phase == .transcribing)
    microphone.speak(seconds: 0.5)
    microphone.send(.stopped)

    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["Hello there."])
    #expect(speech.heardByteCounts == [48_000], "audio that arrives while stopping is kept")
  }

  @Test func isNotListeningUntilAudioArrives() {
    let session = session(FakeSpeech())
    session.start(locale: english)
    microphone.send(.available(true))
    #expect(session.phase == .starting)
  }

  @Test func theMicrophoneStaysOnForTheLastWord() async {
    let speech = FakeSpeech(.success("See you tomorrow."))
    let session = session(speech)
    session.start(locale: english)
    microphone.speak()
    session.finish()
    session.finish()
    #expect(microphone.calls == [.start], "a second tap changes nothing")
    #expect(session.isMicrophoneOn, "nothing may speak yet")
    microphone.speak(seconds: 0.25)
    pause.elapse(.milliseconds(300))
    #expect(await eventually { microphone.calls == [.start, .stop] })
    #expect(session.isMicrophoneOn)
    microphone.send(.stopped)
    #expect(!session.isMicrophoneOn)
    #expect(await eventually { session.phase == .idle })
    #expect(speech.heardByteCounts == [40_000])
  }

  @Test(arguments: [false, true])
  func aRecordingNobodyCanSeeStopsAtOnce(afterTheTap: Bool) async {
    let speech = FakeSpeech(.success("On my way."))
    let session = session(speech)
    session.start(locale: english)
    microphone.speak()
    if afterTheTap { session.finish() }
    session.finish(atOnce: true)
    #expect(microphone.calls == [.start, .stop])
    session.finish(atOnce: true)
    pause.elapse(.milliseconds(300))
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(microphone.calls == [.start, .stop], "it is told once")
    #expect(speech.heardByteCounts == [32_000])
  }

  @Test func aMicrophoneRefusedRightAfterFinishStillSaysSo() {
    let session = session(FakeSpeech())
    session.start(locale: english)
    session.finish()
    microphone.send(.failed("NotAllowedError"))
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(session.phase == .failed(.microphoneRefused))
    #expect(microphone.calls == [.start])
  }

  @Test func cancellingRightAfterFinishKeepsNothing() {
    let speech = FakeSpeech()
    let session = session(speech)
    session.start(locale: english)
    microphone.speak()
    session.finish()
    session.cancel()
    session.finish(atOnce: true)
    microphone.speak()
    #expect(session.phase == .idle)
    #expect(microphone.calls == [.start, .cancel])
    #expect(speech.heardByteCounts.isEmpty)
  }

  @Test func finishingBeforeAnyAudioSaysThatNothingWasHeard() async {
    let session = session(FakeSpeech())
    session.start(locale: english)
    session.finish()
    pause.elapse(.milliseconds(300))
    #expect(await eventually { microphone.calls == [.start, .stop] })
    microphone.send(.stopped)
    #expect(session.phase == .failed(.nothingHeard))
    microphone.speak()
    #expect(session.phase == .failed(.nothingHeard), "late audio does not revive it")
  }

  @Test func aWordSaidBeforeTheFirstAudioArrivesIsKept() async {
    let speech = FakeSpeech(.success("Yes."))
    let session = session(speech)
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }
    session.start(locale: english)
    session.finish()
    microphone.speak(seconds: 0.5)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["Yes."])
    #expect(speech.heardByteCounts == [16_000])
  }

  @Test func aMicrophoneThatNeverAnswersAShortHoldIsLetGo() async {
    let session = session(FakeSpeech())
    session.start(locale: english)
    session.finish()
    pause.elapse(.milliseconds(300))
    pause.elapse(.seconds(2))
    #expect(await eventually { session.phase == .failed(.nothingHeard) })
    #expect(microphone.calls == [.start, .stop, .cancel])
  }

  @Test func cancelDiscardsTheWords() {
    let speech = FakeSpeech()
    let session = session(speech)
    session.start(locale: english)
    microphone.speak()
    session.cancel()
    microphone.send(.stopped)
    #expect(session.phase == .idle)
    #expect(speech.heardByteCounts.isEmpty)
  }

  @Test func cancelDuringTranscriptionInsertsNothing() async {
    let speech = FakeSpeech(.success("Too late."), .success("Second."))
    let session = session(speech)
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }
    session.start(locale: english)
    microphone.speak()
    session.finish()
    microphone.send(.stopped)
    session.cancel()

    session.start(locale: english)
    microphone.speak()
    session.finish()
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(texts.count == 1)
  }

  @Test func anInterruptionStillTurnsWordsIntoText() async {
    let session = session(FakeSpeech(.success("Half a thought")))
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }
    session.start(locale: english)
    microphone.speak()
    microphone.send(.interrupted)
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["Half a thought"])
  }

  @Test func aRecorderThatHangsOnStopIsSwitchedOffAndNothingIsLost() async {
    let session = session(FakeSpeech(.success("Kept.")))
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }
    session.start(locale: english)
    microphone.speak()
    session.finish()
    pause.elapse(.milliseconds(300))
    pause.elapse(.seconds(2))
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["Kept."])
    #expect(microphone.calls == [.start, .stop, .cancel])
  }

  @Test func saysOnceForEachRecordingThatItListens() async {
    let session = session(FakeSpeech(.success("Hello.")))
    session.deliver = { _, _ in true }
    var times = 0
    session.startedListening = { times += 1 }

    session.start(locale: english)
    microphone.send(.available(true))
    #expect(times == 0, "not on the tap, and not before any audio")
    microphone.speak()
    #expect(times == 1)
    microphone.speak()
    session.finish()
    microphone.speak(seconds: 0.5)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(times == 1, "once for a recording, its last audio included")

    session.start(locale: english)
    microphone.speak()
    #expect(times == 2)
  }

  @Test(arguments: [MicrophoneEvent.failed("NotAllowedError"), .failed("broken"), .interrupted])
  func neverSaysItListensWhenTheMicrophoneFails(_ event: MicrophoneEvent) {
    let session = session(FakeSpeech())
    var times = 0
    session.startedListening = { times += 1 }
    session.start(locale: english)
    microphone.send(event)
    microphone.speak()
    #expect(times == 0, "audio that comes late says nothing either")
  }

  @Test func neverSaysItListensWhenTheMicrophoneStaysSilent() async {
    let session = session(FakeSpeech())
    var times = 0
    session.startedListening = { times += 1 }
    session.start(locale: english)
    pause.elapse(.seconds(8))
    #expect(await eventually { session.phase == .failed(.microphoneSilent) })
    microphone.speak()
    #expect(times == 0)
  }

  @Test func neverSaysItListensOnceThePersonHasEndedTheRecording() async {
    let speech = FakeSpeech(.failure(.unreadableAudio), .success("Kept."))
    let session = session(speech)
    session.deliver = { _, _ in true }
    var times = 0
    session.startedListening = { times += 1 }
    session.start(locale: english)
    session.finish()
    microphone.speak()
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.transcriptionFailed) })
    session.retry()
    #expect(await eventually { session.phase == .idle })
    #expect(times == 0, "the screen never said Listening, and a second try records nothing")
  }

  @Test func aSilentMicrophoneIsReportedNotShownAsListening() async {
    let session = session(FakeSpeech())
    session.start(locale: english)
    pause.elapse(.seconds(8))
    #expect(await eventually { session.phase == .failed(.microphoneSilent) })
    #expect(microphone.calls == [.start, .cancel])
  }

  @Test func theLanguageCannotChangeOnceTheRecordingEnded() async {
    let speech = FakeSpeech(.success("Hello there."))
    let session = session(speech)
    session.start(locale: english)
    microphone.speak()
    session.finish()
    session.use(Locale(identifier: "es_ES"))
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(speech.heardLanguages == ["en_US"])
  }

  /// The button can offer a language before Apple has said that its files are gone.
  @Test func switchingToALanguageThatIsGoneLosesNothingSaid() async {
    let speech = FakeSpeech(.failure(.languageNotInstalled), .success("All of it."))
    let session = session(speech)
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }
    session.start(locale: english)
    microphone.speak()
    session.use(Locale(identifier: "es_ES"))
    #expect(session.phase == .listening)
    microphone.speak()
    session.finish()
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.languageNotReady) })
    #expect(session.unfinishedAudio?.count == 64_000, "before the switch and after it")

    // Once the files have come.
    session.retry()
    #expect(await eventually { session.phase == .idle })
    #expect(speech.heardLanguages == ["es_ES", "es_ES"])
    #expect(speech.heardByteCounts == [64_000, 64_000])
    #expect(texts == ["All of it."])
  }

  @Test func failedTranscriptionKeepsTheAudioForRetry() async {
    let speech = FakeSpeech(.failure(.unreadableAudio), .success("Second time lucky."))
    let session = session(speech)
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }
    session.start(locale: english)
    microphone.speak()
    session.finish()
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.transcriptionFailed) })

    session.retry()
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["Second time lucky."])
    #expect(speech.heardByteCounts == [32_000, 32_000])
  }

  @Test func writingThatHangsEndsAndKeepsTheRecording() async {
    var limits = DictationSession.Limits()
    limits.writingSeconds = 1
    let session = DictationSession(
      microphone: microphone, speech: HangingSpeech(late: "Too late."), limits: limits,
      pause: { [pause] in try await pause($0) })
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }
    session.start(locale: english)
    microphone.speak(seconds: 2)
    session.finish()
    microphone.send(.stopped)
    #expect(session.phase == .transcribing)
    // As long as the recording, and the second for the engine.
    for _ in 1...3 { pause.elapse(.seconds(1)) }
    #expect(await eventually { session.phase == .failed(.transcriptionFailed) })
    #expect(session.unfinishedAudio?.count == 64_000)

    session.retry()
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["Second time lucky."])
  }

  @Test(arguments: [true, false])
  func nothingChangesHoweverLongAgoTheWordsCame(answersAtOnce: Bool) async {
    microphone.answersAtOnce = answersAtOnce
    var limits = DictationSession.Limits()
    limits.writingSeconds = 1
    let session = DictationSession(
      microphone: microphone, speech: FakeSpeech(.success("All done.")), limits: limits,
      pause: { [pause] in try await pause($0) })
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }
    session.start(locale: english)
    microphone.speak(seconds: 2)
    session.finish(atOnce: true)
    if !answersAtOnce { microphone.send(.stopped) }
    #expect(await eventually { session.phase == .idle })

    // Past the length of the recording and the second for the engine.
    for _ in 1...5 { pause.elapse(.seconds(1)) }
    #expect(await !eventually(within: .milliseconds(200)) { session.phase != .idle })
    #expect(session.unfinishedAudio == nil)
    #expect(texts == ["All done."])
  }

  @Test(arguments: [MicrophoneEvent.audio(Data(count: 3_200)), .failed("broken")])
  func whoeverStartedItWaitsUntilTheMicrophoneIsOnOrFailed(_ event: MicrophoneEvent) async {
    let session = session(FakeSpeech())
    session.start(locale: english)
    var isTold = false
    let caller = Task {
      await session.hasStarted()
      isTold = true
      #expect(session.phase != .starting)
    }
    #expect(await eventually { microphone.signs == 1 })
    #expect(!isTold)
    microphone.send(event)
    await caller.value
    #expect(isTold)
  }

  @Test func cancellingAFailureLetsTheNextRecordingStart() async {
    let session = session(FakeSpeech(.failure(.unreadableAudio)))
    session.start(locale: english)
    microphone.speak()
    session.finish()
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.transcriptionFailed) })

    session.cancel()
    #expect(session.phase == .idle)
    #expect(session.unfinishedAudio == nil, "nothing is left to try again")
    session.start(locale: english)
    #expect(session.phase == .starting)
  }

  @Test(arguments: [
    (SpeechFailure.languageNotInstalled, DictationSession.Problem.languageNotReady, true),
    (.languageNotSupported, .languageNotSupported, false),
    (.unreadableAudio, .transcriptionFailed, true),
  ])
  func keepsTheRecordingOnlyWhenTryingAgainCanHelp(
    failure: SpeechFailure, problem: DictationSession.Problem, keeps: Bool
  ) async {
    let microphone = FakeMicrophone()
    let session = DictationSession(microphone: microphone, speech: FakeSpeech(.failure(failure)))
    session.start(locale: .current)
    microphone.speak()
    session.finish()
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(problem) })
    #expect((session.unfinishedAudio != nil) == keeps)
  }

  @Test func aMicrophoneThatGoesQuietIsNotShownAsListening() async {
    let speech = FakeSpeech(.success("Said before."))
    let session = session(speech)
    session.start(locale: english)
    #expect(await eventually { microphone.signs == 1 })
    microphone.speak()
    for signs in 2...6 {
      pause.elapse(.seconds(1))
      #expect(await eventually { microphone.signs == signs })
    }
    microphone.speak()
    for signs in 7...11 {
      pause.elapse(.seconds(1))
      #expect(await eventually { microphone.signs == signs })
    }
    #expect(session.phase == .listening, "it was heard in between")
    pause.elapse(.seconds(1))
    #expect(await eventually { session.phase == .transcribing })
    // It may not hear the stop either.
    pause.elapse(.seconds(2))
    #expect(await eventually { session.waitingText == "Said before." })
    #expect(microphone.calls == [.start, .stop, .cancel])
    #expect(speech.heardByteCounts == [64_000])
  }

  @Test func theLongestRecordingEndsByItself() async {
    let session = session(FakeSpeech(.success("Long.")), longest: 2)
    session.start(locale: english)
    microphone.speak()
    #expect(session.phase == .listening)
    microphone.speak()
    #expect(session.phase == .transcribing)
    pause.elapse(.milliseconds(300))
    #expect(await eventually { microphone.calls == [.start, .stop] })
  }

  @Test func theEndIsAnnouncedAheadAndTheLimitOnlyOnceTheMicrophoneIsOff() async {
    let session = session(FakeSpeech(.success("Long.")), longest: 5, warning: 2)
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }
    session.start(locale: english)
    microphone.speak(seconds: 2.5)
    #expect(session.timeLimit == nil)
    microphone.speak(seconds: 0.5)
    #expect(session.timeLimit == .near)
    session.forgetTimeLimit()
    #expect(session.timeLimit == .near, "typing does not put the warning away")
    microphone.speak(seconds: 2)
    #expect(session.phase == .transcribing)
    #expect(session.timeLimit != .reached, "the microphone is still on for the last word")
    pause.elapse(.milliseconds(300))
    #expect(await eventually { microphone.calls == [.start, .stop] })
    microphone.send(.stopped)
    #expect(session.timeLimit == .reached)
    session.forgetTimeLimit()
    #expect(session.timeLimit == .reached, "not while it is being written")
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["Long."], "what was said up to the limit arrives")
    #expect(session.timeLimit == .reached)
    session.forgetTimeLimit()
    #expect(session.timeLimit == nil)
  }

  @Test(arguments: [false, true])
  func stoppingBeforeTheLimitSaysNothingAboutIt(cancelled: Bool) async {
    let session = session(FakeSpeech(.success("Done.")), longest: 5, warning: 2)
    session.deliver = { _, _ in true }
    session.start(locale: english)
    microphone.speak(seconds: 4)
    #expect(session.timeLimit == .near)
    if cancelled {
      session.cancel()
    } else {
      session.finish(atOnce: true)
      microphone.send(.stopped)
      #expect(await eventually { session.phase == .idle })
    }
    #expect(session.timeLimit == nil)
  }

  @Test func theLimitStaysWithItsRecordingUntilTheNextOne() async {
    let speech = FakeSpeech(.failure(.unreadableAudio), .success("Long."))
    let session = session(speech, longest: 1)
    session.deliver = { _, _ in true }
    session.start(locale: english)
    microphone.speak()
    pause.elapse(.milliseconds(300))
    #expect(await eventually { microphone.calls == [.start, .stop] })
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.transcriptionFailed) })
    #expect(session.timeLimit == .reached)
    session.retry()
    #expect(session.timeLimit == .reached)
    #expect(await eventually { session.phase == .idle })
    session.start(locale: english)
    #expect(session.timeLimit == nil)
  }

  @Test func aRefusedMicrophoneSaysSo() {
    let session = session(FakeSpeech())
    session.start(locale: english)
    microphone.send(.failed("NotAllowedError"))
    #expect(session.phase == .failed(.microphoneRefused))
  }

  /// iOS can keep the microphone from a keyboard whose app may use it.
  @Test(arguments: [
    ("NotAllowedError", false, DictationSession.Problem.microphoneRefused),
    ("NotAllowedError", true, .cannotRecord),
    ("NotReadableError", false, .cannotRecord),
  ])
  func asksForThePermissionOnlyWhenItIsMissing(
    reason: String, isAllowed: Bool, problem: DictationSession.Problem
  ) {
    let session = session(FakeSpeech())
    session.isMicrophoneAllowed = { isAllowed }
    session.start(locale: english)
    microphone.send(.failed(reason))
    #expect(session.phase == .failed(problem))
  }

  /// A keyboard at rest takes 33 MB, and iOS may allow it no more than 50.
  @Test(arguments: [(0, true), (17, true), (5, true), (4, false)])
  func refusesOnlyWhenADictationCannotFit(megabytesLeft: Int, fits: Bool) {
    #expect(DictationSession.fits(inBytesLeft: megabytesLeft << 20) == fits)
  }

  @Test func withoutEnoughMemoryTheMicrophoneStaysOffUntilThereIsRoom() {
    let session = session(FakeSpeech())
    var hasRoom = false
    session.hasRoomToRecord = { hasRoom }
    session.start(locale: english)
    #expect(session.phase == .failed(.notEnoughMemory))
    #expect(microphone.calls.isEmpty)
    hasRoom = true
    session.start(locale: english)
    #expect(session.phase == .starting)
    #expect(microphone.calls == [.start])
  }

  @Test func aKeyboardThatCannotRecordNeverOpensTheMicrophone() {
    let session = session(FakeSpeech())
    microphone.send(.available(false))
    session.start(locale: english)
    #expect(session.phase == .failed(.cannotRecord))
    #expect(microphone.calls.isEmpty)
  }

  @Test func waitingGivesUp() async {
    #expect(await eventually(within: .milliseconds(20)) { false } == false)
  }

  @Test(arguments: ["", "   \n"])
  func sustainedZeroPcmWithEmptyAsrReportsSilentMicrophone(asrText: String) async {
    let session = session(FakeSpeech(.success(asrText)))
    session.start(locale: english)
    microphone.speak(seconds: 0.5)
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.microphoneSilent) })
  }

  @Test func subFloorDeadPcmWithEmptyAsrReportsSilentMicrophone() async {
    let session = session(FakeSpeech(.success("")))
    session.start(locale: english)
    let sampleCount = SpeechAudio.bytesPerSecond / 4
    var pcm = Data(capacity: sampleCount * 2)
    for index in 0..<sampleCount {
      let value: Int16 = (index % 2 == 0) ? 2 : -2
      var le = value.littleEndian
      withUnsafeBytes(of: &le) { pcm.append(contentsOf: $0) }
    }
    microphone.send(.audio(pcm))
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.microphoneSilent) })
  }

  @Test func shortZeroPcmBelowMinimumReportsNothingHeard() async {
    let session = session(FakeSpeech(.success("")))
    session.start(locale: english)
    microphone.send(.audio(Data(count: session.limits.minZeroAudioBytes - 2)))
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.nothingHeard) })
  }

  @Test(arguments: [Int16(30), Int16(3), Int16.min])
  func nonSilentRoomToneOrExtremeSampleWithEmptyAsrReportsNothingHeard(peak: Int16) async {
    let session = session(FakeSpeech(.success("")))
    session.start(locale: english)
    var pcm = Data(count: SpeechAudio.bytesPerSecond / 2)
    var le = peak.littleEndian
    withUnsafeBytes(of: &le) { bytes in
      pcm.replaceSubrange(100..<102, with: bytes)
    }
    microphone.send(.audio(pcm))
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.nothingHeard) })
  }

  @Test func audibleToneWithEmptyAsrReportsNothingHeard() async {
    let session = session(FakeSpeech(.success("")))
    session.start(locale: english)
    let sampleCount = SpeechAudio.bytesPerSecond / 2
    var pcm = Data(capacity: sampleCount * 2)
    for index in 0..<sampleCount {
      let phase = 2.0 * Double.pi * 440.0 * Double(index) / SpeechAudio.sampleRate
      let value = Int16((sin(phase) * 20_000).rounded())
      var le = value.littleEndian
      withUnsafeBytes(of: &le) { pcm.append(contentsOf: $0) }
    }
    microphone.send(.audio(pcm))
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.nothingHeard) })
  }

  @Test func nonEmptyAsrOnZeroPcmNeverTriggersSilentMicrophone() async {
    let session = session(FakeSpeech(.success("Hello world.")))
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }
    session.start(locale: english)
    microphone.speak(seconds: 0.5)
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["Hello world."])
  }

  @Test func oddByteChunkLengthsStaySafeAndDetectBoundarySamples() async {
    let session = session(FakeSpeech(.success(""), .success("")))
    // First take: odd chunks of all-zero PCM reaching threshold -> .microphoneSilent.
    session.start(locale: english)
    microphone.send(.audio(Data(count: 15_999)))
    microphone.send(.audio(Data(count: 3)))
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.microphoneSilent) })

    // Second take: odd chunks where non-zero high byte spans the boundary -> .nothingHeard.
    session.start(locale: english)
    microphone.send(.audio(Data(count: 15_999)))
    microphone.send(.audio(Data([5, 0, 0])))
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.nothingHeard) })
  }

  @Test func silentTakeFollowedByRetryAndFreshTakeResetsCleanly() async {
    let speech = FakeSpeech(.failure(.unreadableAudio), .success(""), .success("Fresh words."))
    let session = session(speech)
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }

    session.start(locale: english)
    microphone.speak(seconds: 0.5)
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.transcriptionFailed) })

    session.retry()
    #expect(await eventually { session.phase == .failed(.microphoneSilent) })

    session.start(locale: english)
    microphone.speak(seconds: 0.5)
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["Fresh words."])
  }

  @Test func skipPolishOnStartBypassesCloudPolishAndRestoresOnNextStart() async {
    let speech = FakeSpeech(
      .success("We all met on Tuesday morning."),
      .success("Let us meet again tomorrow afternoon."))
    let polisher = FakePolisher()
    let session = DictationSession(microphone: microphone, speech: speech, polisher: polisher)
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }

    session.start(locale: english, skipPolish: true)
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["We all met on Tuesday morning."])
    #expect(polisher.texts.isEmpty)
    #expect(session.polishProblem == nil)

    polisher.succeed("Let's meet again tomorrow afternoon.")
    session.start(locale: english)
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["We all met on Tuesday morning.", "Let's meet again tomorrow afternoon."])
    #expect(polisher.texts == ["Let us meet again tomorrow afternoon."])
  }

  @Test func skipPolishOnStartBypassesOnDevicePolishAndRestoresOnNextStart() async {
    let speech = FakeSpeech(
      .success("We all met on Tuesday morning."),
      .success("Let us meet again tomorrow afternoon."))
    let onDevice = FakeOnDevice(isChosen: true, answer: "Polished on device.")
    let session = DictationSession(microphone: microphone, speech: speech, onDevice: onDevice)
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }

    session.start(locale: english, skipPolish: true)
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["We all met on Tuesday morning."])
    #expect(session.polishProblem == nil)

    session.start(locale: english)
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["We all met on Tuesday morning.", "Polished on device."])
  }

  @Test func retryWithSkipPolishSkipsPolishAndRestoresOnNextStart() async {
    let speech = FakeSpeech(
      .failure(.unreadableAudio),
      .success("We all met on Tuesday morning."),
      .success("Let us meet again tomorrow afternoon."))
    let polisher = FakePolisher()
    let session = DictationSession(microphone: microphone, speech: speech, polisher: polisher)
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }

    session.start(locale: english)
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.transcriptionFailed) })

    session.retry(skipPolish: true)
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["We all met on Tuesday morning."])
    #expect(polisher.texts.isEmpty)

    polisher.succeed("Let's meet again tomorrow afternoon.")
    session.start(locale: english)
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["We all met on Tuesday morning.", "Let's meet again tomorrow afternoon."])
    #expect(polisher.texts == ["Let us meet again tomorrow afternoon."])
  }

  @Test func pendingSkipPolishSurvivesFailedRetryAndResetsOnCancel() async {
    let speech = FakeSpeech(
      .failure(.unreadableAudio),
      .success("We all met on Tuesday morning."),
      .failure(.unreadableAudio),
      .success("Let us meet again tomorrow afternoon."))
    let polisher = FakePolisher()
    let session = DictationSession(microphone: microphone, speech: speech, polisher: polisher)
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }

    session.start(locale: english, skipPolish: true)
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.transcriptionFailed) })

    // Default retry() inherits pendingSkipPolish = true from the failed raw take.
    session.retry()
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["We all met on Tuesday morning."])
    #expect(polisher.texts.isEmpty)

    // Another failed raw take followed by cancel() clears pendingSkipPolish.
    session.start(locale: english, skipPolish: true)
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.transcriptionFailed) })
    session.cancel()
    #expect(session.phase == .idle)

    polisher.succeed("Let's meet again tomorrow afternoon.")
    session.start(locale: english)
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["We all met on Tuesday morning.", "Let's meet again tomorrow afternoon."])
    #expect(polisher.texts == ["Let us meet again tomorrow afternoon."])
  }

  @Test func pendingSkipPolishPreservedOnTryAgainAfterEarlyAndNothingHeardFailures() async {
    let speech = FakeSpeech(
      .success("Um."),
      .success("We all met on Tuesday morning."),
      .success("Let us meet again tomorrow afternoon."))
    let polisher = FakePolisher()
    let session = DictationSession(microphone: microphone, speech: speech, polisher: polisher)
    var hasRoom = false
    session.hasRoomToRecord = { hasRoom }
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }

    // Early failure before audio still records pendingSkipPolish = true.
    session.start(locale: english, skipPolish: true)
    #expect(session.phase == .failed(.notEnoughMemory))
    #expect(session.pendingSkipPolish)

    // Try again preserves raw mode and encounters .nothingHeard ("Um.").
    hasRoom = true
    session.start(locale: english, skipPolish: session.pendingSkipPolish)
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.nothingHeard) })
    #expect(session.unfinishedAudio == nil)
    #expect(session.pendingSkipPolish)

    // Try again after .nothingHeard preserves raw mode and skips polish.
    session.start(locale: english, skipPolish: session.pendingSkipPolish)
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["We all met on Tuesday morning."])
    #expect(polisher.texts.isEmpty)

    // Subsequent regular Dictate (skipPolish: false) polishes normally.
    polisher.succeed("Let's meet again tomorrow afternoon.")
    session.start(locale: english)
    #expect(!session.pendingSkipPolish)
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(texts == ["We all met on Tuesday morning.", "Let's meet again tomorrow afternoon."])
    #expect(polisher.texts == ["Let us meet again tomorrow afternoon."])
  }

  @Test func setSkipPolishForCurrentTakeTogglesDuringRecordingAndIgnoresOnceTranscribing() async {
    let speech = FakeSpeech(
      .success("Please send raw URL https://example.com right now."),
      .success("Please polish this seven word sentence cleanly."))
    let polisher = FakePolisher()
    let session = DictationSession(microphone: microphone, speech: speech, polisher: polisher)
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }

    // No-op when idle.
    #expect(session.polishToggle == nil)
    session.setSkipPolishForCurrentTake(true)
    #expect(!session.pendingSkipPolish)

    session.start(locale: english)
    #expect(session.phase == .starting)
    #expect(session.polishToggle == true)
    session.setSkipPolishForCurrentTake(true)
    #expect(session.pendingSkipPolish)
    #expect(session.polishToggle == false)

    microphone.speak()
    #expect(session.phase == .listening)
    session.setSkipPolishForCurrentTake(false)
    #expect(!session.pendingSkipPolish)
    #expect(session.polishToggle == true)
    session.setSkipPolishForCurrentTake(true)
    #expect(session.pendingSkipPolish)
    #expect(session.polishToggle == false)

    session.finish(atOnce: true)
    #expect(session.phase == .transcribing)
    #expect(session.polishToggle == nil)
    // Ignored once transcription has started.
    session.setSkipPolishForCurrentTake(false)
    #expect(session.pendingSkipPolish)

    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(!session.pendingSkipPolish, "resets on delivery")
    #expect(texts == ["Please send raw URL https://example.com right now."])
    #expect(polisher.texts.isEmpty)

    // Next recording polishes as usual.
    polisher.succeed("Please polish this seven-word sentence cleanly.")
    session.start(locale: english)
    #expect(session.polishToggle == true)
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(!session.pendingSkipPolish)
    #expect(
      texts == [
        "Please send raw URL https://example.com right now.",
        "Please polish this seven-word sentence cleanly.",
      ])
    #expect(polisher.texts == ["Please polish this seven word sentence cleanly."])
  }

  @Test func setSkipPolishForCurrentTakeRestoresCapturedRouteAndIgnoresWhenPolishIsOff() async {
    let speech = FakeSpeech(.success("Dictating a long enough six word sentence."))
    let polisher = FakePolisher()
    let session = DictationSession(microphone: microphone, speech: speech, polisher: polisher)
    var texts: [String] = []
    session.deliver = { text, _ in
      texts.append(text)
      return true
    }

    polisher.succeed("Dictating a long enough, six-word sentence.")
    session.start(locale: english)
    microphone.speak()
    #expect(session.polishToggle == true)
    session.setSkipPolishForCurrentTake(true)
    #expect(session.polishToggle == false)
    session.setSkipPolishForCurrentTake(false)
    #expect(session.polishToggle == true)
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(polisher.texts == ["Dictating a long enough six word sentence."])
    #expect(texts == ["Dictating a long enough, six-word sentence."])

    // When AI polish is off at start, polishToggle stays nil and setSkipPolishForCurrentTake is a no-op.
    let noPolishSession = DictationSession(
      microphone: microphone, speech: FakeSpeech(.success("Raw text with six words total.")))
    noPolishSession.start(locale: english)
    microphone.speak()
    #expect(noPolishSession.polishToggle == nil)
    noPolishSession.setSkipPolishForCurrentTake(true)
    #expect(!noPolishSession.pendingSkipPolish)
    #expect(noPolishSession.polishToggle == nil)
    noPolishSession.cancel()
  }

  @Test func setSkipPolishForCurrentTakeOnDeviceSurvivesRetryAndResetsOnWaiting() async throws {
    let speech = FakeSpeech(
      .failure(.unreadableAudio),
      .success("Raw on-device retry dictation with six words."),
      .success("Polished on-device next dictation with six words."))
    let onDevice = FakeOnDevice(isChosen: true, answer: "Polished on device.")
    let session = DictationSession(microphone: microphone, speech: speech, onDevice: onDevice)
    session.deliver = { _, _ in false }
    #if TESTER
      let (reported, reportSent) = AsyncStream.makeStream(of: DictationReport.self)
      session.report = { reportSent.yield($0) }
    #endif

    session.start(locale: english)
    microphone.speak()
    #expect(session.polishToggle == true)
    session.setSkipPolishForCurrentTake(true)
    #expect(session.pendingSkipPolish)
    #expect(session.polishToggle == false)
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.transcriptionFailed) })
    #expect(session.pendingSkipPolish, "preserved across failed retry")

    session.retry()
    // Ignored during .transcribing on retry as well.
    session.setSkipPolishForCurrentTake(false)
    #expect(session.pendingSkipPolish)
    #expect(await eventually { session.phase == .idle })
    #expect(!session.pendingSkipPolish, "resets when transitioning to idle via waiting")
    #expect(session.waitingText == "Raw on-device retry dictation with six words.")
    #if TESTER
      let timeout = Task {
        try? await Task.sleep(for: .seconds(5))  // deadline-fallback: bounds report stream wait
        reportSent.finish()
      }
      var waitingReport: DictationReport?
      for await report in reported where report.ending == .waiting {
        waitingReport = report
        break
      }
      timeout.cancel()
      let report = try #require(waitingReport)
      #expect(report.route == DictationReport.Route.none)
      #expect(report.eg1AtStart == nil)
    #endif

    session.forgetWaitingText()
    session.start(locale: english)
    #expect(session.polishToggle == true)
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(session.waitingText == "Polished on device.")
  }

  @Test(arguments: ["   \n", ""])
  func blankPolishOutputRecoversDeterministicFloorInsteadOfDeliveringWhitespace(
    blankPolish: String
  ) async {
    let speech = FakeSpeech(.success("Um, please clean up this sentence now."))
    let polisher = FakePolisher()
    let session = DictationSession(microphone: microphone, speech: speech, polisher: polisher)
    var delivered: [String] = []
    session.deliver = { text, _ in
      delivered.append(text)
      return true
    }

    polisher.succeed(blankPolish)
    session.start(locale: english)
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)

    #expect(await eventually { session.phase == .idle })
    #expect(delivered == ["Please clean up this sentence now."])
    #expect(session.polishProblem == nil)
  }

  private func loudPCM(seconds: Double = 0.256, dBFS: Float = -12) -> Data {
    let sampleCount = Int((seconds * SpeechAudio.sampleRate).rounded())
    let peak = pow(10.0, Double(dBFS) / 20.0) * 2.0.squareRoot() * 32_768.0
    var data = Data(capacity: sampleCount * 2)
    for index in 0..<sampleCount {
      let phase = 2.0 * Double.pi * 440.0 * (Double(index) / SpeechAudio.sampleRate)
      let sample = Int16(max(-32_767, min(32_767, Int((sin(phase) * peak).rounded()))))
      var le = sample.littleEndian
      withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
    return data
  }

  @Test func liveLevelContinuesDuringLastWordTailAndClearsOnStopMicrophone() async {
    let speech = FakeSpeech(.success("Hello."))
    let session = session(speech)
    session.deliver = { _, _ in true }

    // 1. Existing level is preserved across finish(), updated during lastWord, cleared on stop.
    session.start(locale: english)
    microphone.send(.audio(loudPCM()))
    #expect(session.phase == .listening)
    #expect(session.level > 0)

    session.finish()
    #expect(session.phase == .transcribing)
    #expect(session.level > 0, "live level remains active during Limits.lastWord tail")

    microphone.send(.audio(Data(count: Int(0.5 * Double(SpeechAudio.bytesPerSecond)))))
    #expect(session.level == 0, "quiet tail frames update level during lastWord")

    microphone.send(.audio(loudPCM()))
    #expect(session.level > 0, "spoken tail frames drive live level during lastWord")

    pause.elapse(.milliseconds(300))
    #expect(await eventually { microphone.calls == [.start, .stop] })
    #expect(session.level == 0, "stopMicrophone() clears level immediately")

    // Late audio after stopMicrophone() (ending == .microphone) must keep level at 0.
    microphone.send(.audio(loudPCM()))
    #expect(session.level == 0)

    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(session.level == 0)
  }

  @Test func levelClearsImmediatelyOnFinishAtOnceTranscribeCancelAndFail() async {
    let speech = FakeSpeech(.success("First."), .success("Second."))
    let session = session(speech)
    session.deliver = { _, _ in true }

    // 1. finish(atOnce: true) invokes stopMicrophone() and clears level immediately.
    session.start(locale: english)
    microphone.send(.audio(loudPCM()))
    #expect(session.level > 0)
    session.finish(atOnce: true)
    #expect(session.level == 0)
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })

    // 2. transcribe() via .stopped during lastWord clears level immediately.
    session.start(locale: english)
    microphone.send(.audio(loudPCM()))
    session.finish()
    #expect(session.level > 0)
    microphone.send(.stopped)
    #expect(session.level == 0)
    #expect(await eventually { session.phase == .idle })

    // 3. cancel() during lastWord clears level immediately.
    session.start(locale: english)
    microphone.send(.audio(loudPCM()))
    session.finish()
    #expect(session.level > 0)
    session.cancel()
    #expect(session.level == 0)
    #expect(session.phase == .idle)

    // 4. fail(...) clears level immediately.
    session.start(locale: english)
    microphone.send(.audio(loudPCM()))
    #expect(session.level > 0)
    microphone.send(.available(false))
    #expect(session.level == 0)
    #expect(session.phase == .failed(.cannotRecord))
  }
}
