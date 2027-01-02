import EnviousWisprCore
import Foundation
import Synchronization
import Testing

@testable import EnviousWisprDictation

private enum SyntheticPCM {
  static func zeros(seconds: Double) -> Data {
    let sampleCount = Int((seconds * SpeechAudio.sampleRate).rounded())
    return Data(count: sampleCount * MemoryLayout<Int16>.size)
  }

  static func tone(seconds: Double, dBFS: Float, frequency: Double = 220) -> Data {
    let sampleCount = Int((seconds * SpeechAudio.sampleRate).rounded())
    let rms = pow(10.0, Double(dBFS) / 20.0)
    let peak = rms * 2.0.squareRoot() * 32_768.0
    var data = Data(capacity: sampleCount * 2)
    for index in 0..<sampleCount {
      let phase = 2.0 * Double.pi * frequency * (Double(index) / SpeechAudio.sampleRate)
      let clamped = Int16(max(-32_767, min(32_767, Int((sin(phase) * peak).rounded()))))
      var le = clamped.littleEndian
      withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
    return data
  }

  static func noise(seconds: Double, dBFS: Float, seed: UInt64 = 42) -> Data {
    let sampleCount = Int((seconds * SpeechAudio.sampleRate).rounded())
    var state = seed
    func nextUnit() -> Double {
      state &+= 0x9E37_79B9_7F4A_7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
      z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
      return Double((z ^ (z >> 31)) >> 40 &+ 1) / Double(1 << 24)
    }
    let scale = pow(10.0, Double(dBFS) / 20.0) * 32_768.0
    var data = Data(capacity: sampleCount * 2)
    for _ in 0..<sampleCount {
      let gaussian = (-2.0 * log(nextUnit())).squareRoot() * cos(2.0 * .pi * nextUnit())
      let clamped = Int16(max(-32_767, min(32_767, Int((gaussian * scale).rounded()))))
      var le = clamped.littleEndian
      withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
    return data
  }

  static func feed(_ pcm: Data, chunkBytes: Int, into send: (Data) -> Void) {
    var offset = 0
    while offset < pcm.count {
      let end = min(offset + chunkBytes, pcm.count)
      send(pcm.subdata(in: offset..<end))
      offset = end
    }
  }
}

@Suite("SilenceStopTracker")
struct SilenceStopTrackerTests {
  @Test("disabled when delay is nil or non-positive")
  func disabledWhenOffOrNonPositive() {
    for delay in [nil, 0.0, -1.0] as [TimeInterval?] {
      var meter = VoiceMeter()
      var tracker = SilenceStopTracker()
      tracker.reset(delay: delay)
      let speechAndSilence =
        SyntheticPCM.tone(seconds: 0.5, dBFS: -18) + SyntheticPCM.zeros(seconds: 4.0)
      var triggered = false
      SyntheticPCM.feed(speechAndSilence, chunkBytes: 3_200) { chunk in
        let reading = meter.hearFrames(chunk)
        if tracker.ingest(reading.frames) { triggered = true }
      }
      #expect(!triggered)
      #expect(!tracker.isArmed)
    }
  }

  @Test("desk taps below -45 dBFS and brief transients under 256 ms never arm")
  func tapsAndBriefTransientsDoNotArm() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    // Quiet room + -48 dBFS desk tap (1 s) + brief 128 ms click at -16 dBFS + 3 s silence.
    let audio =
      SyntheticPCM.noise(seconds: 0.5, dBFS: -62)
      + SyntheticPCM.tone(seconds: 1.0, dBFS: -48)
      + SyntheticPCM.noise(seconds: 0.5, dBFS: -62, seed: 2)
      + SyntheticPCM.tone(seconds: 0.128, dBFS: -16)
      + SyntheticPCM.zeros(seconds: 3.0)

    var triggered = false
    SyntheticPCM.feed(audio, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames) { triggered = true }
    }
    #expect(!tracker.isArmed)
    #expect(!triggered)
  }

  @Test("steady -35 dBFS background noise never falsely arms")
  func steadyBackgroundNoiseDoesNotArm() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    let audio = SyntheticPCM.noise(seconds: 5.0, dBFS: -35)
    var triggered = false
    SyntheticPCM.feed(audio, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames) { triggered = true }
    }
    #expect(!tracker.isArmed)
    #expect(!triggered)
  }

  @Test("soft speech above steady -35 dBFS room noise is sustained by hysteresis")
  func softSpeechInNoisyRoomSustainsAndTriggersAfterSilence() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    // Settle room at -35 dBFS for 1.8 s, speak loud at -10 dBFS (widening span), then soft at
    // -25 dBFS (+10 dB over room) for 1.0 s, then pause for 1.5 s, speak soft again, then 2.1 s
    // background noise.
    let leadNoise = SyntheticPCM.noise(seconds: 1.8, dBFS: -35, seed: 10)
    let loudSpeech = SyntheticPCM.tone(seconds: 0.4, dBFS: -10)
    let softSpeech = SyntheticPCM.tone(seconds: 1.0, dBFS: -25)
    let shortPause = SyntheticPCM.noise(seconds: 1.5, dBFS: -35, seed: 11)
    let trailingNoise = SyntheticPCM.noise(seconds: 2.2, dBFS: -35, seed: 12)

    var triggered = false
    for segment in [leadNoise, loudSpeech, softSpeech, shortPause, softSpeech] {
      SyntheticPCM.feed(segment, chunkBytes: 3_200) { chunk in
        let reading = meter.hearFrames(chunk)
        if tracker.ingest(reading.frames) { triggered = true }
      }
      #expect(!triggered, "short pauses and soft speech must not trigger")
    }
    #expect(tracker.isArmed)

    SyntheticPCM.feed(trailingNoise, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames) { triggered = true }
    }
    #expect(triggered)
  }

  @Test("exact 32 ms frame accounting works identically across 32 ms and 100 ms chunk sizes")
  func chunkSizeIndependentFrameTiming() {
    func triggerTime(chunkBytes: Int) -> TimeInterval? {
      var meter = VoiceMeter()
      var tracker = SilenceStopTracker()
      tracker.reset(delay: 2.0)
      let audio =
        SyntheticPCM.tone(seconds: 0.4, dBFS: -18) + SyntheticPCM.zeros(seconds: 3.0)
      var elapsed: TimeInterval = 0
      var stoppedAt: TimeInterval?
      SyntheticPCM.feed(audio, chunkBytes: chunkBytes) { chunk in
        let reading = meter.hearFrames(chunk)
        elapsed += Double(reading.frames.count) * VoiceMeter.frameDuration
        if stoppedAt == nil, tracker.ingest(reading.frames) {
          stoppedAt = elapsed
        }
      }
      return stoppedAt
    }

    let at32ms = triggerTime(chunkBytes: 1_024)
    let at100ms = triggerTime(chunkBytes: 3_200)
    #expect(at32ms != nil)
    #expect(at100ms != nil)
    if let at32ms, let at100ms {
      #expect(abs(at32ms - at100ms) <= 0.1)
    }
  }

  @Test("soft -25 dBFS speech arms in settled -35 dBFS noise without prior loud speech")
  func softSpeechInSettledNoisyRoomArmsDirectly() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    let roomLead = SyntheticPCM.noise(seconds: 1.8, dBFS: -35, seed: 30)
    let softSpeech = SyntheticPCM.tone(seconds: 1.0, dBFS: -25)
    let trailingRoom = SyntheticPCM.noise(seconds: 2.5, dBFS: -35, seed: 31)

    var triggeredDuringLeadOrSpeech = false
    for segment in [roomLead, softSpeech] {
      SyntheticPCM.feed(segment, chunkBytes: 3_200) { chunk in
        let reading = meter.hearFrames(chunk)
        if tracker.ingest(reading.frames) { triggeredDuringLeadOrSpeech = true }
      }
    }
    #expect(!triggeredDuringLeadOrSpeech)
    #expect(tracker.isArmed, "-25 dBFS soft speech must arm in -35 dBFS room")

    var triggeredAfterSilence = false
    SyntheticPCM.feed(trailingRoom, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames) { triggeredAfterSilence = true }
    }
    #expect(triggeredAfterSilence)
  }

  @Test(
    "brief quiet dips inside steady -35 dBFS noise never falsely arm",
    arguments: [(1.0, 0.1), (2.0, 0.05)] as [(Double, Double)]
  )
  func briefQuietDipInNoisyRoomDoesNotArm(leadSeconds: Double, dipSeconds: Double) {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    let audio =
      SyntheticPCM.noise(seconds: leadSeconds, dBFS: -35, seed: 40)
      + SyntheticPCM.noise(seconds: dipSeconds, dBFS: -55, seed: 41)
      + SyntheticPCM.noise(seconds: 5.0, dBFS: -35, seed: 42)

    var triggered = false
    SyntheticPCM.feed(audio, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames) { triggered = true }
    }
    #expect(!tracker.isArmed)
    #expect(!triggered)
  }

  @Test("VoiceMeter.hearFrames preserves sample alignment across odd-byte chunk boundaries")
  func voiceMeterOddByteChunkAlignment() {
    let audio =
      SyntheticPCM.noise(seconds: 0.256, dBFS: -55, seed: 50)
      + SyntheticPCM.tone(seconds: 0.256, dBFS: -18)

    var evenMeter = VoiceMeter()
    let evenReading = evenMeter.hearFrames(audio)

    var oddMeter = VoiceMeter()
    let split = 1_025
    let firstPart = audio.prefix(split)
    let secondPart = audio.dropFirst(split)
    let firstReading = oddMeter.hearFrames(Data(firstPart))
    let secondReading = oddMeter.hearFrames(Data(secondPart))
    let combinedFrames = firstReading.frames + secondReading.frames

    #expect(combinedFrames.count == evenReading.frames.count)
    for (oddFrame, evenFrame) in zip(combinedFrames, evenReading.frames) {
      #expect(abs(oddFrame.loudnessDB - evenFrame.loudnessDB) < 1e-4)
      #expect(abs(oddFrame.level - evenFrame.level) < 1e-4)
      #expect(oddFrame.isHeard == evenFrame.isHeard)
    }
  }

  @Test("modulated speech does not drag floor up or starve subsequent -25 dBFS soft speech")
  func modulatedSpeechDoesNotCreepFloor() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    var modulated = Data()
    for index in 0..<18 {
      modulated.append(SyntheticPCM.tone(seconds: 0.3, dBFS: index.isMultiple(of: 2) ? -15 : -30))
    }

    let segments = [
      SyntheticPCM.noise(seconds: 1.8, dBFS: -35, seed: 60),
      SyntheticPCM.tone(seconds: 0.4, dBFS: -15),
      modulated,
      SyntheticPCM.tone(seconds: 1.0, dBFS: -25),
    ]

    var prematureTrigger = false
    for segment in segments {
      SyntheticPCM.feed(segment, chunkBytes: 3_200) { chunk in
        let reading = meter.hearFrames(chunk)
        if tracker.ingest(reading.frames) { prematureTrigger = true }
      }
      #expect(!prematureTrigger)
    }
    #expect(tracker.isArmed)

    var triggered = false
    SyntheticPCM.feed(
      SyntheticPCM.noise(seconds: 2.5, dBFS: -35, seed: 61), chunkBytes: 3_200
    ) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames) { triggered = true }
    }
    #expect(triggered)
  }

  @Test("modulated speech pre-arm followed by -25 dBFS soft speech arms and triggers cleanly")
  func modulatedPreArmThenSoftSpeech() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    var modulated = Data()
    for index in 0..<10 {
      modulated.append(SyntheticPCM.tone(seconds: 0.3, dBFS: index.isMultiple(of: 2) ? -15 : -30))
    }

    for segment in [
      SyntheticPCM.noise(seconds: 1.8, dBFS: -35, seed: 70),
      modulated,
      SyntheticPCM.tone(seconds: 1.5, dBFS: -25),
    ] {
      var triggeredEarly = false
      SyntheticPCM.feed(segment, chunkBytes: 3_200) { chunk in
        let reading = meter.hearFrames(chunk)
        if tracker.ingest(reading.frames) { triggeredEarly = true }
      }
      #expect(!triggeredEarly)
    }
    #expect(tracker.isArmed)

    var triggered = false
    SyntheticPCM.feed(
      SyntheticPCM.noise(seconds: 2.5, dBFS: -35, seed: 71), chunkBytes: 3_200
    ) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames) { triggered = true }
    }
    #expect(triggered)
  }

  @Test("immediate -29 dBFS steady tone does not arm until -23 dBFS speech, then stops on -55")
  func immediateModerateToneThenSpeechThenQuiet() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    var triggeredEarly = false
    SyntheticPCM.feed(SyntheticPCM.tone(seconds: 2.0, dBFS: -29), chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames) { triggeredEarly = true }
    }
    #expect(!triggeredEarly)
    #expect(!tracker.isArmed)

    SyntheticPCM.feed(SyntheticPCM.tone(seconds: 1.0, dBFS: -23), chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames) { triggeredEarly = true }
    }
    #expect(!triggeredEarly)
    #expect(tracker.isArmed)

    var triggered = false
    SyntheticPCM.feed(
      SyntheticPCM.noise(seconds: 2.5, dBFS: -55, seed: 80), chunkBytes: 3_200
    ) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames) { triggered = true }
    }
    #expect(triggered)
  }

  @Test("rising stationary -35 dBFS AC noise after speech adapts floor and triggers auto-stop")
  func risingStationaryNoiseAdaptsAndStops() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    var triggeredBeforeAC = false
    for segment in [
      SyntheticPCM.noise(seconds: 1.0, dBFS: -55, seed: 90),
      SyntheticPCM.tone(seconds: 0.5, dBFS: -15),
    ] {
      SyntheticPCM.feed(segment, chunkBytes: 3_200) { chunk in
        let reading = meter.hearFrames(chunk)
        if tracker.ingest(reading.frames) { triggeredBeforeAC = true }
      }
    }
    #expect(!triggeredBeforeAC)
    #expect(tracker.isArmed)

    var triggeredOnAC = false
    SyntheticPCM.feed(
      SyntheticPCM.noise(seconds: 6.0, dBFS: -35, seed: 91), chunkBytes: 3_200
    ) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames) { triggeredOnAC = true }
    }
    #expect(triggeredOnAC)
  }

  @Test(
    "1 to 3 frame -55 dBFS startup ramp into steady -35 dBFS room never arms or triggers",
    arguments: [1, 2, 3]
  )
  func startupRampIntoSteadyRoomNeverArms(rampFrames: Int) {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    let rampSeconds = Double(rampFrames) * VoiceMeter.frameDuration
    let audio =
      SyntheticPCM.noise(seconds: rampSeconds, dBFS: -55, seed: 100)
      + SyntheticPCM.noise(seconds: 5.0, dBFS: -35, seed: 101)

    var armedEver = false
    var triggered = false
    SyntheticPCM.feed(audio, chunkBytes: 1_024) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames) { triggered = true }
      if tracker.isArmed { armedEver = true }
    }
    #expect(!armedEver)
    #expect(!triggered)
  }

  @Test("rising stationary -35 dBFS AC noise without speech disarms and never triggers")
  func risingStationaryNoiseWithoutSpeechNeverTriggers() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    let audio =
      SyntheticPCM.noise(seconds: 1.8, dBFS: -55, seed: 110)
      + SyntheticPCM.noise(seconds: 6.0, dBFS: -35, seed: 111)

    var triggered = false
    SyntheticPCM.feed(audio, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames) { triggered = true }
    }
    #expect(!triggered)
    #expect(!tracker.isArmed)
  }

  @Test("steady -26 dBFS fan at startup switching off to -55 dBFS never arms or triggers")
  func startupLoudFanSwitchingOffNeverTriggers() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    let audio =
      SyntheticPCM.noise(seconds: 2.0, dBFS: -26, seed: 120)
      + SyntheticPCM.noise(seconds: 4.0, dBFS: -55, seed: 121)

    var armedEver = false
    var triggered = false
    SyntheticPCM.feed(audio, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames) { triggered = true }
      if tracker.isArmed { armedEver = true }
    }
    #expect(!armedEver)
    #expect(!triggered)
  }

  @Test(
    "soft -32 dBFS speech before a -26 dBFS fan turns on stays armed and stops after delay",
    arguments: [0.3, 0.5]
  )
  func softSpeechBeforeFanStartsTriggersAutoStop(speechSeconds: Double) {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    var triggeredBeforeFan = false
    for segment in [
      SyntheticPCM.noise(seconds: 1.8, dBFS: -55, seed: 130),
      SyntheticPCM.tone(seconds: speechSeconds, dBFS: -32),
    ] {
      SyntheticPCM.feed(segment, chunkBytes: 3_200) { chunk in
        let reading = meter.hearFrames(chunk)
        if tracker.ingest(reading.frames) { triggeredBeforeFan = true }
      }
    }
    #expect(!triggeredBeforeFan)
    #expect(tracker.isArmed)

    var triggeredOnFan = false
    SyntheticPCM.feed(
      SyntheticPCM.noise(seconds: 4.0, dBFS: -26, seed: 131), chunkBytes: 3_200
    ) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames) { triggeredOnFan = true }
    }
    #expect(triggeredOnFan)
  }

  @Test(
    "400 ms -42 dBFS fan spin-up into steady -35 dBFS fan disarms and never triggers",
    arguments: [0.0, 1.8]
  )
  func fanSpinUpIntoSteadyFanNeverTriggers(quietLeadSeconds: Double) {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    var audio = Data()
    if quietLeadSeconds > 0 {
      audio.append(SyntheticPCM.noise(seconds: quietLeadSeconds, dBFS: -55, seed: 140))
    }
    audio.append(SyntheticPCM.noise(seconds: 0.4, dBFS: -42, seed: 141))
    audio.append(SyntheticPCM.noise(seconds: 6.0, dBFS: -35, seed: 142))

    var triggered = false
    SyntheticPCM.feed(audio, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames) { triggered = true }
    }
    #expect(!triggered)
    #expect(!tracker.isArmed)
  }
}

@MainActor @Suite("DictationSession Silence Auto-Stop")
struct SilenceStopTests {
  let microphone = FakeMicrophone()
  let pause = ManualPause()
  let english = Locale(identifier: "en_US")

  private func makeSession(
    speech: FakeSpeech,
    delay: @escaping @Sendable () -> TimeInterval? = { nil }
  ) -> DictationSession {
    DictationSession(
      microphone: microphone,
      speech: speech,
      pause: { [pause] in try await pause($0) },
      silenceStopDelay: delay
    )
  }

  @Test("pre-speech silence never triggers auto-stop")
  func preSpeechSilenceDoesNotTrigger() async {
    let speech = FakeSpeech(.success("Done."))
    let session = makeSession(speech: speech, delay: { 2.0 })
    session.start(locale: english)

    SyntheticPCM.feed(SyntheticPCM.zeros(seconds: 4.0), chunkBytes: 3_200) {
      microphone.send(.audio($0))
    }
    #expect(session.phase == .listening)
    #expect(microphone.calls == [.start])

    session.cancel()
    #expect(session.phase == .idle)
  }

  @Test("brief pause resets silence timer and sustained silence stops with lastWord tail")
  func briefPauseResetsThenSustainedSilenceCompletesNormally() async throws {
    let speech = FakeSpeech(.success("First part. Second part."))
    let session = makeSession(speech: speech, delay: { 2.0 })
    var delivered: [String] = []
    session.deliver = { text, _ in
      delivered.append(text)
      return true
    }

    session.start(locale: english)
    // 0.4 s speech -> 1.5 s quiet room pause (< 2.0 s) -> 0.4 s resumed speech
    let initialAndResume =
      SyntheticPCM.tone(seconds: 0.4, dBFS: -16)
      + SyntheticPCM.noise(seconds: 1.5, dBFS: -62, seed: 20)
      + SyntheticPCM.tone(seconds: 0.4, dBFS: -16)
    SyntheticPCM.feed(initialAndResume, chunkBytes: 3_200) {
      microphone.send(.audio($0))
    }
    #expect(session.phase == .listening)
    #expect(microphone.calls == [.start])

    // 1.5 s more quiet room (< 2.0 s because resumed speech reset the timer).
    SyntheticPCM.feed(SyntheticPCM.noise(seconds: 1.5, dBFS: -62, seed: 21), chunkBytes: 3_200) {
      microphone.send(.audio($0))
    }
    #expect(session.phase == .listening)

    // Reaching >= 2.0 s total post-speech silence triggers finish(atOnce: false), preserving the
    // 300 ms lastWord tail before calling microphone.stop().
    SyntheticPCM.feed(SyntheticPCM.noise(seconds: 0.7, dBFS: -62, seed: 22), chunkBytes: 3_200) {
      microphone.send(.audio($0))
    }
    #expect(session.phase == .transcribing)
    #expect(microphone.calls == [.start], "waits 300 ms lastWord tail before stopping mic")

    let tailAudio = SyntheticPCM.tone(seconds: 0.25, dBFS: -16)
    microphone.send(.audio(tailAudio))
    pause.elapse(.milliseconds(300))
    #expect(await eventually { microphone.calls == [.start, .stop] })
    microphone.send(.stopped)

    #expect(await eventually { session.phase == .idle })
    #expect(delivered == ["First part. Second part."])
    let heardBytes = try #require(speech.heardByteCounts.first)
    #expect(heardBytes > initialAndResume.count + Int(2.0 * Double(SpeechAudio.bytesPerSecond)))
  }

  @Test("off setting never triggers auto-stop after speech and silence")
  func offSettingNeverTriggers() async {
    let session = makeSession(speech: FakeSpeech(), delay: { nil })
    session.start(locale: english)

    let audio = SyntheticPCM.tone(seconds: 0.5, dBFS: -16) + SyntheticPCM.zeros(seconds: 6.0)
    SyntheticPCM.feed(audio, chunkBytes: 3_200) {
      microphone.send(.audio($0))
    }
    #expect(session.phase == .listening)
    #expect(microphone.calls == [.start])
    session.cancel()
  }

  @Test("keyboard default DictationSession leaves silence auto-stop disabled")
  func keyboardDefaultDisablesSilenceAutoStop() {
    let session = DictationSession(
      microphone: microphone,
      speech: FakeSpeech(),
      pause: { [pause] in try await pause($0) }
    )
    session.start(locale: english)

    let audio = SyntheticPCM.tone(seconds: 0.5, dBFS: -16) + SyntheticPCM.zeros(seconds: 6.0)
    SyntheticPCM.feed(audio, chunkBytes: 3_200) {
      microphone.send(.audio($0))
    }
    #expect(session.phase == .listening)
    #expect(microphone.calls == [.start])
    session.cancel()
  }

  @Test("delay is snapshotted once at start")
  func delayIsSnapshottedAtStart() {
    let configured = Mutex<TimeInterval?>(3.0)
    let session = makeSession(speech: FakeSpeech(), delay: { configured.withLock { $0 } })
    session.start(locale: english)

    // Speak and then drop setting to 2.0 s mid-recording; session keeps 3.0 s.
    SyntheticPCM.feed(SyntheticPCM.tone(seconds: 0.5, dBFS: -16), chunkBytes: 3_200) {
      microphone.send(.audio($0))
    }
    configured.withLock { $0 = 2.0 }

    SyntheticPCM.feed(SyntheticPCM.zeros(seconds: 2.3), chunkBytes: 3_200) {
      microphone.send(.audio($0))
    }
    #expect(session.phase == .listening, "still uses snapshotted 3.0 s delay")

    SyntheticPCM.feed(SyntheticPCM.zeros(seconds: 0.8), chunkBytes: 3_200) {
      microphone.send(.audio($0))
    }
    #expect(session.phase == .transcribing)
    session.cancel()
  }

  @Test("switching language mid-pause resets silence timer")
  func useLocaleResetsSilenceTimer() {
    let session = makeSession(speech: FakeSpeech(), delay: { 2.0 })
    session.start(locale: english)

    let audio = SyntheticPCM.tone(seconds: 0.5, dBFS: -16) + SyntheticPCM.zeros(seconds: 1.8)
    SyntheticPCM.feed(audio, chunkBytes: 3_200) {
      microphone.send(.audio($0))
    }
    #expect(session.phase == .listening)

    session.use(Locale(identifier: "es_ES"))
    // Another 1.5 s after switching (< 2.0 s fresh window) must not stop yet.
    SyntheticPCM.feed(SyntheticPCM.zeros(seconds: 1.5), chunkBytes: 3_200) {
      microphone.send(.audio($0))
    }
    #expect(session.phase == .listening)

    // Crossing 2.0 s after the language switch triggers finish.
    SyntheticPCM.feed(SyntheticPCM.zeros(seconds: 0.6), chunkBytes: 3_200) {
      microphone.send(.audio($0))
    }
    #expect(session.phase == .transcribing)
    session.cancel()
  }

  @Test("cancel resets tracker cleanly for next recording")
  func cancelResetsTracker() {
    let session = makeSession(speech: FakeSpeech(), delay: { 2.0 })
    session.start(locale: english)

    let firstTake = SyntheticPCM.tone(seconds: 0.5, dBFS: -16) + SyntheticPCM.zeros(seconds: 1.8)
    SyntheticPCM.feed(firstTake, chunkBytes: 3_200) {
      microphone.send(.audio($0))
    }
    #expect(session.phase == .listening)
    session.cancel()

    // Second recording starts un-armed: 2.5 s of pure silence must not trigger.
    session.start(locale: english)
    SyntheticPCM.feed(SyntheticPCM.zeros(seconds: 2.5), chunkBytes: 3_200) {
      microphone.send(.audio($0))
    }
    #expect(session.phase == .listening)
    session.cancel()
  }

  @Test("audio arriving after finish() never re-triggers finish()")
  func audioAfterFinishDoesNotRetrigger() async {
    let speech = FakeSpeech(.success("Finished cleanly."))
    let session = makeSession(speech: speech, delay: { 2.0 })
    session.start(locale: english)

    SyntheticPCM.feed(SyntheticPCM.tone(seconds: 0.5, dBFS: -16), chunkBytes: 3_200) {
      microphone.send(.audio($0))
    }
    session.finish()
    #expect(session.phase == .transcribing)

    // Sustained silence during lastWord tail must not disturb ending == .lastWord.
    SyntheticPCM.feed(SyntheticPCM.zeros(seconds: 2.5), chunkBytes: 3_200) {
      microphone.send(.audio($0))
    }
    #expect(microphone.calls == [.start])
    pause.elapse(.milliseconds(300))
    #expect(await eventually { microphone.calls == [.start, .stop] })
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
  }

  @Test("leftover recovery ignores silenceStopDelay and next recording stays intact")
  func leftoverRecoveryIgnoresSilenceStop() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let staleTime = Mutex(Date(timeIntervalSince1970: 1_000))
    let store = DictationStore(rootURL: folder, now: { staleTime.withLock { $0 } })
    let claim = try store.begin(owner: DictationOwner(kind: .app), language: "en_US")
    let leftoverAudio =
      SyntheticPCM.tone(seconds: 0.5, dBFS: -16) + SyntheticPCM.zeros(seconds: 2.5)
    try store.appendAudio(leftoverAudio, claim: claim)
    staleTime.withLock { $0 = Date(timeIntervalSince1970: 1_020) }

    let speech = FakeSpeech(.success("Recovered."), .success("Fresh."))
    let session = DictationSession(
      microphone: microphone,
      speech: speech,
      journal: DictationJournal(store: store, owner: .app),
      pause: { [pause] in try await pause($0) },
      silenceStopDelay: { 2.0 }
    )
    var delivered: [String] = []
    session.deliver = { text, _ in
      delivered.append(text)
      return true
    }

    await session.recover()
    #expect(await eventually { session.phase == .idle })
    #expect(microphone.calls.isEmpty, "leftover recovery does not touch the microphone")
    #expect(session.waitingText == "Recovered.")

    session.start(locale: english)
    SyntheticPCM.feed(
      SyntheticPCM.tone(seconds: 0.4, dBFS: -16) + SyntheticPCM.zeros(seconds: 2.2),
      chunkBytes: 3_200
    ) {
      microphone.send(.audio($0))
    }
    #expect(session.phase == .transcribing)
    pause.elapse(.milliseconds(300))
    #expect(await eventually { microphone.calls == [.start, .stop] })
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(delivered == ["Fresh."])
  }
}
