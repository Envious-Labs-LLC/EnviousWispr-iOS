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

private final class FakeSpeechScorer: SpeechProbabilityScoring, Sendable {
  private struct State {
    var results: [Result<Float, SileroSpeechModel.Failure>]
    var defaultProbability: Float
    var receivedFrames: [[Int16]] = []
    var resetCount = 0
  }

  private let state: Mutex<State>

  init(
    results: [Result<Float, SileroSpeechModel.Failure>] = [],
    defaultProbability: Float = 0.05
  ) {
    self.state = Mutex(State(results: results, defaultProbability: defaultProbability))
  }

  convenience init(probabilities: [Float], defaultProbability: Float = 0.05) {
    self.init(
      results: probabilities.map { .success($0) },
      defaultProbability: defaultProbability
    )
  }

  var receivedFrames: [[Int16]] {
    state.withLock { $0.receivedFrames }
  }

  var resetCount: Int {
    state.withLock { $0.resetCount }
  }

  func speechProbability(frame512PCM samples: UnsafeBufferPointer<Int16>) throws -> Float {
    let result = state.withLock { state -> Result<Float, SileroSpeechModel.Failure> in
      state.receivedFrames.append(Array(samples))
      if state.results.isEmpty {
        return .success(state.defaultProbability)
      }
      return state.results.removeFirst()
    }
    return try result.get()
  }

  func reset() {
    state.withLock { state in
      state.resetCount += 1
    }
  }
}

@Suite("SilenceStopTracker Neural VAD")
struct SilenceStopNeuralTests {
  @Test("falls back to RMS when vad is nil")
  func rmsFallbackWhenVadNil() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    let audio = SyntheticPCM.tone(seconds: 0.4, dBFS: -18) + SyntheticPCM.zeros(seconds: 2.5)
    var triggered = false
    SyntheticPCM.feed(audio, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames, pcm: chunk, vad: nil) {
        triggered = true
      }
    }
    #expect(tracker.isArmed)
    #expect(triggered)
  }

  @Test("falls back to RMS when PCM data is unavailable")
  func rmsFallbackWhenPCMUnavailable() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)
    let vad = FakeSpeechScorer(defaultProbability: 0.0)

    let audio = SyntheticPCM.tone(seconds: 0.4, dBFS: -18) + SyntheticPCM.zeros(seconds: 2.5)
    var triggered = false
    SyntheticPCM.feed(audio, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames, pcm: Data(), vad: vad) {
        triggered = true
      }
    }
    #expect(vad.receivedFrames.isEmpty)
    #expect(tracker.isArmed)
    #expect(triggered)
  }

  @Test("rejects single-frame >= 0.70 transient click and requires >= 2 consecutive frames")
  func singleFrameTransientRejected() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    // 10 frames quiet room (0.05), 1 transient frame (0.99), then 80 frames quiet room (0.05).
    var probs = [Float](repeating: 0.05, count: 10)
    probs.append(0.99)
    probs.append(contentsOf: [Float](repeating: 0.05, count: 80))
    let vad = FakeSpeechScorer(probabilities: probs)

    let audio =
      SyntheticPCM.noise(seconds: 0.32, dBFS: -55, seed: 1)
      + SyntheticPCM.tone(seconds: 0.032, dBFS: -14)
      + SyntheticPCM.noise(seconds: 2.56, dBFS: -55, seed: 2)

    var armedEver = false
    var triggered = false
    SyntheticPCM.feed(audio, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames, pcm: chunk, vad: vad) {
        triggered = true
      }
      if tracker.isArmed { armedEver = true }
    }
    #expect(!armedEver)
    #expect(!triggered)
  }

  @Test("high-noise room with quiet speech arms on >= 2 frames at >= 0.70 and stops accurately")
  func highNoiseQuietSpeechArmsAndStopsWithoutTailLag() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    let delay: TimeInterval = 2.0
    tracker.reset(delay: delay)

    // 56 frames (~1.8 s) of -30 dBFS steady fan noise (non-speech, prob 0.05) -> must not arm.
    // Then 10 frames (~0.32 s) of quiet -28 dBFS speech (below RMS speechThresholdDB = -24.5 dBFS)
    // with high Silero confidence (0.85) -> must arm cleanly on >= 2 consecutive frames.
    // Then 80 frames (~2.56 s) of -30 dBFS noise (prob 0.05) -> must stop within delay + 0.1 s.
    let leadFrames = 56
    let speechFrames = 10
    let trailFrames = 80

    var probs = [Float](repeating: 0.05, count: leadFrames)
    probs.append(contentsOf: [Float](repeating: 0.85, count: speechFrames))
    probs.append(contentsOf: [Float](repeating: 0.05, count: trailFrames))
    let vad = FakeSpeechScorer(probabilities: probs)

    let leadAudio = SyntheticPCM.noise(
      seconds: Double(leadFrames) * VoiceMeter.frameDuration, dBFS: -30, seed: 10)
    let quietSpeechAudio = SyntheticPCM.tone(
      seconds: Double(speechFrames) * VoiceMeter.frameDuration, dBFS: -28)
    let trailAudio = SyntheticPCM.noise(
      seconds: Double(trailFrames) * VoiceMeter.frameDuration, dBFS: -30, seed: 11)

    var triggeredEarly = false
    SyntheticPCM.feed(leadAudio, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames, pcm: chunk, vad: vad) { triggeredEarly = true }
    }
    #expect(!triggeredEarly)
    #expect(!tracker.isArmed, "steady -30 dBFS noise must not arm")

    SyntheticPCM.feed(quietSpeechAudio, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames, pcm: chunk, vad: vad) { triggeredEarly = true }
    }
    #expect(!triggeredEarly)
    #expect(tracker.isArmed, "quiet speech with >= 2 high-confidence frames must arm")

    var silenceElapsed: TimeInterval = 0
    var stoppedAt: TimeInterval?
    SyntheticPCM.feed(trailAudio, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      let triggeredNow = tracker.ingest(reading.frames, pcm: chunk, vad: vad)
      silenceElapsed += Double(reading.frames.count) * VoiceMeter.frameDuration
      if stoppedAt == nil, triggeredNow {
        stoppedAt = silenceElapsed
      }
    }
    #expect(stoppedAt != nil)
    if let stoppedAt {
      #expect(stoppedAt >= delay - 0.1 && stoppedAt <= delay + 0.15, "stoppedAt=\(stoppedAt)")
    }
  }

  @Test("loud steady non-speech noise rejected when neural probabilities stay low")
  func steadyLoudNoiseRejectedByNeuralVAD() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    let vad = FakeSpeechScorer(defaultProbability: 0.05)
    let loudFan = SyntheticPCM.noise(seconds: 4.0, dBFS: -18, seed: 15)

    var triggered = false
    SyntheticPCM.feed(loudFan, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames, pcm: chunk, vad: vad) { triggered = true }
    }
    #expect(!tracker.isArmed)
    #expect(!triggered)
  }

  @Test("hybrid energy + EMA path arms moderate speech below 0.70 and stops after delay")
  func hybridEnergyEMAOnsetAndStop() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    let delay: TimeInterval = 2.0
    tracker.reset(delay: delay)

    // 10 frames quiet room (0.05), 12 frames moderate speech (prob 0.50 -> ema crosses 0.45),
    // then 80 frames quiet room (0.05).
    var probs = [Float](repeating: 0.05, count: 10)
    probs.append(contentsOf: [Float](repeating: 0.50, count: 12))
    probs.append(contentsOf: [Float](repeating: 0.05, count: 80))
    let vad = FakeSpeechScorer(probabilities: probs)

    let audio =
      SyntheticPCM.noise(seconds: 10 * VoiceMeter.frameDuration, dBFS: -55, seed: 20)
      + SyntheticPCM.tone(seconds: 12 * VoiceMeter.frameDuration, dBFS: -18)
      + SyntheticPCM.noise(seconds: 80 * VoiceMeter.frameDuration, dBFS: -55, seed: 21)

    var stoppedAt: TimeInterval?
    var elapsed: TimeInterval = 0
    SyntheticPCM.feed(audio, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      elapsed += Double(reading.frames.count) * VoiceMeter.frameDuration
      if stoppedAt == nil, tracker.ingest(reading.frames, pcm: chunk, vad: vad) {
        stoppedAt = elapsed
      }
    }
    #expect(tracker.isArmed)
    #expect(stoppedAt != nil)
    if let stoppedAt {
      let expectedEnd = (10 + 12) * VoiceMeter.frameDuration + delay
      #expect(abs(stoppedAt - expectedEnd) <= 0.15, "stoppedAt=\(stoppedAt)")
    }
  }

  @Test("3,200-byte and odd-byte PCM chunks align 1:1 with VoiceMeter.hearFrames")
  func pcmAlignmentMatchesVoiceMeterAcross3200AndOddBytes() {
    let audio =
      SyntheticPCM.noise(seconds: 0.4, dBFS: -50, seed: 30)
      + SyntheticPCM.tone(seconds: 0.6, dBFS: -18)
      + SyntheticPCM.noise(seconds: 0.4, dBFS: -50, seed: 31)

    // Reference: exact 1,024-byte (512-sample) frames from the raw audio.
    var expectedFrames: [[Int16]] = []
    audio.withUnsafeBytes { bytes in
      let sampleCount = audio.count / 2
      for start in stride(from: 0, through: sampleCount - 512, by: 512) {
        var frame = [Int16](repeating: 0, count: 512)
        for index in 0..<512 {
          frame[index] = Int16(
            littleEndian: bytes.loadUnaligned(fromByteOffset: (start + index) * 2, as: Int16.self))
        }
        expectedFrames.append(frame)
      }
    }

    // Case 1: 3,200-byte chunks (variable frame counts per chunk).
    var meter3200 = VoiceMeter()
    var tracker3200 = SilenceStopTracker()
    tracker3200.reset(delay: 2.0)
    let vad3200 = FakeSpeechScorer(defaultProbability: 0.1)
    var frameCounts3200: [Int] = []
    SyntheticPCM.feed(audio, chunkBytes: 3_200) { chunk in
      let reading = meter3200.hearFrames(chunk)
      frameCounts3200.append(reading.frames.count)
      _ = tracker3200.ingest(reading.frames, pcm: chunk, vad: vad3200)
    }
    #expect(frameCounts3200.contains(3) && frameCounts3200.contains(4))
    #expect(vad3200.receivedFrames == expectedFrames)

    // Case 2: odd-byte chunk split (1,025 bytes, 1,023 bytes, then 3,200-byte chunks).
    var meterOdd = VoiceMeter()
    var trackerOdd = SilenceStopTracker()
    trackerOdd.reset(delay: 2.0)
    let vadOdd = FakeSpeechScorer(defaultProbability: 0.1)
    let oddSplits = [1_025, 1_023]
    var offset = 0
    for size in oddSplits {
      let chunk = audio.subdata(in: offset..<offset + size)
      offset += size
      let reading = meterOdd.hearFrames(chunk)
      _ = trackerOdd.ingest(reading.frames, pcm: chunk, vad: vadOdd)
    }
    SyntheticPCM.feed(audio.subdata(in: offset..<audio.count), chunkBytes: 3_200) { chunk in
      let reading = meterOdd.hearFrames(chunk)
      _ = trackerOdd.ingest(reading.frames, pcm: chunk, vad: vadOdd)
    }
    #expect(vadOdd.receivedFrames == expectedFrames)
  }

  @Test("resetSilence clears neural onset and silence while keeping PCM aligned with VoiceMeter")
  func resetSilencePreservesFloorAndKeepsPCMAlignedWithSameVoiceMeter() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    let room = SyntheticPCM.noise(seconds: 1.8, dBFS: -35, seed: 40)
    let roomVad = FakeSpeechScorer(defaultProbability: 0.05)
    var totalMeterFrames = 0
    SyntheticPCM.feed(room, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      totalMeterFrames += reading.frames.count
      _ = tracker.ingest(reading.frames, pcm: chunk, vad: roomVad)
    }
    #expect(roomVad.receivedFrames.count == totalMeterFrames)
    let settledFloor = tracker.stableFloorDB
    #expect(settledFloor != nil)

    // Part 1: Pre-arm 1 high-confidence frame + 511-byte odd remainder (1_535 = 1_024 + 511),
    // then resetSilence() and keep feeding the SAME VoiceMeter.
    let preResetAudio = SyntheticPCM.tone(seconds: 0.1, dBFS: -18).prefix(1_535)
    let preResetVad = FakeSpeechScorer(probabilities: [0.90], defaultProbability: 0.05)
    let preReading = meter.hearFrames(Data(preResetAudio))
    #expect(preReading.frames.count == 1)
    _ = tracker.ingest(preReading.frames, pcm: Data(preResetAudio), vad: preResetVad)
    #expect(preResetVad.receivedFrames.count == 1)
    #expect(!tracker.isArmed)

    tracker.resetSilence()
    #expect(tracker.stableFloorDB == settledFloor)
    #expect(tracker.silentDuration == 0)

    // Continuing with the same VoiceMeter: next frame scoring 0.90 must NOT arm (prior onset was
    // cleared) and every VoiceMeter frame must match a 512-sample VAD frame 1:1 across 3_200 B.
    let probeAudio = SyntheticPCM.tone(seconds: 0.2, dBFS: -18)
    let probeVad = FakeSpeechScorer(probabilities: [0.90, 0.05], defaultProbability: 0.05)
    var probeMeterFrames = 0
    SyntheticPCM.feed(probeAudio, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      probeMeterFrames += reading.frames.count
      _ = tracker.ingest(reading.frames, pcm: chunk, vad: probeVad)
    }
    #expect(!tracker.isArmed)
    #expect(probeVad.receivedFrames.count == probeMeterFrames)

    // Part 2: Armed mid-take resetSilence() with odd-byte remainder (1_535 B) followed by 3_200-byte
    // loud -18 dBFS fan-noise chunks (energySpeech == true, rawProb == 0.05).
    // If PCM/odd-byte alignment broke on resetSilence(), frames would fall back to RMS and the
    // loud fan would prevent auto-stop; aligned frames stay in neural mode and stop at ~2.0 s.
    let armAudio = SyntheticPCM.tone(seconds: 0.1, dBFS: -18)
    let armVad = FakeSpeechScorer(probabilities: [0.85, 0.85, 0.85], defaultProbability: 0.85)
    SyntheticPCM.feed(armAudio, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      _ = tracker.ingest(reading.frames, pcm: chunk, vad: armVad)
    }
    #expect(tracker.isArmed)

    let preSwitchFan = SyntheticPCM.noise(seconds: 0.1, dBFS: -18, seed: 41).prefix(1_535)
    let fanVad = FakeSpeechScorer(defaultProbability: 0.05)
    let preSwitchReading = meter.hearFrames(Data(preSwitchFan))
    let stoppedPreSwitch = tracker.ingest(
      preSwitchReading.frames, pcm: Data(preSwitchFan), vad: fanVad)
    #expect(!stoppedPreSwitch)

    let floorBeforeSecondReset = tracker.stableFloorDB
    #expect(floorBeforeSecondReset != nil)
    tracker.resetSilence()
    #expect(tracker.isArmed)
    #expect(tracker.stableFloorDB == floorBeforeSecondReset)
    #expect(tracker.silentDuration == 0)

    let shortFan = SyntheticPCM.noise(seconds: 1.5, dBFS: -18, seed: 42)
    var fanMeterFramesAfterReset = 0
    let fanVadAfterReset = FakeSpeechScorer(defaultProbability: 0.05)
    SyntheticPCM.feed(shortFan, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      fanMeterFramesAfterReset += reading.frames.count
      let stopped = tracker.ingest(reading.frames, pcm: chunk, vad: fanVadAfterReset)
      #expect(!stopped)
    }
    #expect(fanVadAfterReset.receivedFrames.count == fanMeterFramesAfterReset)

    let finishFan = SyntheticPCM.noise(seconds: 0.8, dBFS: -18, seed: 43)
    var stoppedAfterReset = false
    var extraFanMeterFrames = 0
    SyntheticPCM.feed(finishFan, chunkBytes: 3_200) { chunk in
      guard !stoppedAfterReset else { return }
      let reading = meter.hearFrames(chunk)
      extraFanMeterFrames += reading.frames.count
      if tracker.ingest(reading.frames, pcm: chunk, vad: fanVadAfterReset) {
        stoppedAfterReset = true
      }
    }
    #expect(stoppedAfterReset)
    #expect(fanVadAfterReset.receivedFrames.count == fanMeterFramesAfterReset + extraFanMeterFrames)
  }

  @Test("VAD error falls back take-wide to RMS mode and resets on next recording")
  func vadErrorFallsBackTakeWideToRMS() {
    var meter = VoiceMeter()
    var tracker = SilenceStopTracker()
    tracker.reset(delay: 2.0)

    // Even with 20 consecutive failures (or 1 failure before default 0.0), the first error disables
    // neural VAD for the remainder of the take so RMS arms and stops without calling VAD again.
    let failingResults = [Result<Float, SileroSpeechModel.Failure>](
      repeating: .failure(.notFinite), count: 20)
    let vad = FakeSpeechScorer(results: failingResults, defaultProbability: 0.0)

    let speech = SyntheticPCM.tone(seconds: 0.4, dBFS: -18)
    let silence = SyntheticPCM.zeros(seconds: 2.5)
    var triggered = false
    SyntheticPCM.feed(speech + silence, chunkBytes: 3_200) { chunk in
      let reading = meter.hearFrames(chunk)
      if tracker.ingest(reading.frames, pcm: chunk, vad: vad) {
        triggered = true
      }
    }
    #expect(tracker.vadDisabledForTake)
    #expect(vad.receivedFrames.count == 1)
    #expect(tracker.isArmed)
    #expect(triggered)

    // Single error followed by valid 0.0 probability also latches take-wide RMS fallback.
    var meter2 = VoiceMeter()
    tracker.reset(delay: 2.0)
    #expect(!tracker.vadDisabledForTake)
    let singleErrorVad = FakeSpeechScorer(
      results: [.failure(.notFinite)], defaultProbability: 0.0)
    var triggered2 = false
    SyntheticPCM.feed(speech + silence, chunkBytes: 3_200) { chunk in
      let reading = meter2.hearFrames(chunk)
      if tracker.ingest(reading.frames, pcm: chunk, vad: singleErrorVad) {
        triggered2 = true
      }
    }
    #expect(tracker.vadDisabledForTake)
    #expect(singleErrorVad.receivedFrames.count == 1)
    #expect(tracker.isArmed)
    #expect(triggered2)
  }
}
