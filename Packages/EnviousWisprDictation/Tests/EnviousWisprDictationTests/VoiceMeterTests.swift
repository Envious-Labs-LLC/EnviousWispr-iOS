import Foundation
import Testing

@testable import EnviousWisprDictation

/// Sound as samples from -1 to 1, 16,000 a second. Its noise is the same every run.
private enum Sound {
  static func silence(_ seconds: Double) -> [Float] {
    [Float](repeating: 0, count: Int(seconds * 16_000))
  }

  /// Even noise, `loudness` decibels below full scale.
  static func hiss(_ seconds: Double, _ loudness: Float, seed: UInt64 = 1) -> [Float] {
    var random = Seeded(seed)
    let size = pow(10, loudness / 20)
    return (0..<Int(seconds * 16_000)).map { _ in random.bell() * size }
  }

  /// Noise that is mostly low, as traffic and air conditioning are.
  static func rumble(_ seconds: Double, _ loudness: Float, seed: UInt64 = 2) -> [Float] {
    var last: Float = 0
    let drifting = hiss(seconds, 0, seed: seed).map {
      last = 0.98 * last + $0
      return last
    }
    let power = drifting.reduce(0) { $0 + $1 * $1 } / Float(drifting.count)
    let size = pow(10, loudness / 20) / power.squareRoot()
    return drifting.map { $0 * size }
  }

  static func pcm(_ samples: some Sequence<Float>) -> Data {
    let values = samples.map { Int16(max(-32_768, min(32_767, ($0 * 32_768).rounded()))) }
    return values.withUnsafeBufferPointer { Data(buffer: $0) }
  }

  private struct Seeded {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed }

    private mutating func unit() -> Float {
      state &+= 0x9E37_79B9_7F4A_7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
      z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
      return Float((z ^ (z >> 31)) >> 40 &+ 1) / Float(1 << 24)
    }

    /// A normally distributed number.
    mutating func bell() -> Float { (-2 * log(unit())).squareRoot() * cos(2 * .pi * unit()) }
  }
}

/// What the meter reads after each block. The keyboard's blocks are 1,024 samples.
private func readings(_ samples: [Float], block: Int = 1_024) -> [Float] {
  var meter = VoiceMeter()
  return stride(from: 0, through: samples.count - block, by: block).map {
    meter.hear(Sound.pcm(samples[$0..<$0 + block]))
  }
}

struct VoiceMeterTests {
  @Test func silenceReadsAsRest() {
    #expect(readings(Sound.silence(5)).max() == 0)
    var meter = VoiceMeter()
    #expect(meter.hear(Data()) == 0)
    #expect(meter.hear(Data([1])) == 0)
  }

  @Test(arguments: [-70, -55, -40, -30, -20] as [Float])
  func aSteadyRoomReadsAsRestOnceHeard(_ loudness: Float) {
    for room in [Sound.hiss(8, loudness), Sound.rumble(8, loudness)] {
      let settled = readings(room).dropFirst(32)
      #expect(settled.max()! < 0.1, "\(settled.max()!)")
    }
  }

  /// Before it has heard the room, the meter takes a loud one for a voice, for a moment.
  @Test(arguments: [(-40, 0.3), (-30, 0.8)] as [(Float, Float)])
  func aLoudRoomFromTheStartSettlesSoon(_ loudness: Float, _ peak: Float) {
    for room in [Sound.hiss(4, loudness), Sound.rumble(4, loudness)] {
      let read = readings(room)
      #expect(read.max()! < peak, "\(read.max()!)")
      #expect(read.dropFirst(24).max()! < 0.2, "after 1.5 s")
    }
  }

  @Test func aCoughMovesItOnlyWhileItLasts() {
    let before = Sound.hiss(2.048, -60)
    let cough = Sound.hiss(0.3, -8, seed: 3)
    let read = readings(before + cough + Sound.hiss(1.024, -60, seed: 4))
    let after = (before.count + cough.count + 1_023) / 1_024
    #expect(read[..<after].max()! > 0.8)
    #expect(read[after...].max()! == 0)
  }

  /// A microphone that is opening sends zeros. They must not make the room after them loud.
  @Test func zerosDoNotBecomeTheRoom() {
    let gap = readings(
      Sound.hiss(2.048, -65) + Sound.silence(2.048) + Sound.hiss(3.072, -45, seed: 5))
    #expect(gap.max()! == 0)
    #expect(readings(Sound.silence(0.512) + Sound.hiss(3.072, -55)).max()! == 0)
  }
}

#if os(macOS)
  /// Speech from the Mac's own voice, in made rooms.
  struct VoiceMeterSpeechTests {
    private let speech: [Float]
    /// The blocks of the sentence that hold the voice, not a gap between words.
    private let voiced: [Int]

    init() throws {
      let audio = try spokenAudio("Please move the meeting to Thursday and bring the blue folder.")
      let samples = audio.withUnsafeBytes { bytes in
        (0..<bytes.count / 2).map {
          Float(bytes.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) / 32_768
        }
      }
      speech = samples
      let power = stride(from: 0, through: samples.count - 1_024, by: 1_024).map {
        samples[$0..<$0 + 1_024].reduce(0) { $0 + $1 * $1 } / 1_024
      }
      // Within 20 dB of the loud moments.
      let loud = power.sorted()[power.count * 95 / 100]
      voiced = power.indices.filter { power[$0] > loud / 100 }
    }

    /// The sentence from its first sound, as when somebody speaks the moment they tap.
    private var fromTheFirstSound: [Float] {
      Array(speech[(voiced[0] * 1_024)...])
    }

    private func median(_ values: [Float]) -> Float { values.sorted()[values.count / 2] }

    @Test(arguments: [1, 0.1] as [Float])
    func aNearAndAFarVoiceMoveItAndTheRoomRestsIt(_ distance: Float) {
      let room = Sound.hiss(Double(speech.count) / 16_000, -72, seed: 6)
      let lead = Sound.hiss(2.048, -72)
      let heard = lead + zip(speech, room).map { $0 * distance + $1 }
      let read = readings(heard + Sound.hiss(2.048, -72, seed: 7))
      #expect(read[..<32].max()! == 0)
      let spoken = median(voiced.map { read[32 + $0] })
      #expect(spoken > 0.4, "\(spoken)")
      // From half a second after the sentence on.
      #expect(read[((heard.count + 8_000) / 1_024)...].max()! == 0)
    }

    @Test(arguments: [(1, 0.5), (0.1, 0.3)] as [(Float, Float)])
    func speechFromTheFirstBlockShows(_ distance: Float, _ least: Float) {
      let read = readings(fromTheFirstSound.map { $0 * distance })
      #expect(read.prefix(16).max()! > least, "\(read.prefix(16).max()!)")
    }

    @Test(arguments: [1, 0.1] as [Float])
    func speechAfterAPauseShows(_ distance: Float) {
      let said = fromTheFirstSound.map { $0 * distance }
      let lead = said + Sound.hiss(5.12, -65)
      let after = readings(lead + said).dropFirst(lead.count / 1_024)
      #expect(after.prefix(16).max()! > 0.5, "\(after.prefix(16).max()!)")
    }

    /// The keyboard hands over 64 ms at a time and the app 100 ms. Each reading of 32 ms is the
    /// same for both, and a block reads as the loudest of those it completes.
    @Test(arguments: [1_024, 1_600])
    func aBlockReadsAsItsLoudestMoment(_ block: Int) {
      let room = Sound.hiss(2.048, -65)
      // A click just before a boundary of one block size, and just after one of the other.
      var click = Sound.hiss(1.6, -65, seed: 8)
      for start in [1_022, 9_600] {
        click.replaceSubrange(start..<start + 32, with: Sound.hiss(0.002, -8, seed: 9))
      }
      let heard = room + click + speech + room
      let each = readings(heard, block: 512)
      let read = readings(heard, block: block)
      let loudest = read.indices.map { each[($0 * block / 512)..<(($0 + 1) * block / 512)].max()! }
      #expect(read == loudest)
      let clicks = (room.count / block)..<((room.count + click.count) / block)
      #expect(read[clicks].filter { $0 > 0.5 }.count == 2, "neither click is lost")
    }
  }
#endif

@MainActor struct VoiceLevelOfADictationTests {
  let microphone = FakeMicrophone()
  let pause = ManualPause()
  let english = Locale(identifier: "en_US")
  /// Half a second of a quiet room, then something loud.
  let loud = MicrophoneEvent.audio(
    Sound.pcm(Sound.hiss(0.512, -60) + Sound.hiss(0.128, -12, seed: 3)))

  private func session(_ speech: FakeSpeech) -> DictationSession {
    DictationSession(
      microphone: microphone, speech: speech, pause: { [pause] in try await pause($0) })
  }

  @Test func thereIsALevelOnlyWhileListeningOrLastWord() async {
    let session = session(FakeSpeech(.success("Hi.")))
    #expect(session.level == 0)
    session.start(locale: english)
    #expect(session.level == 0)
    microphone.send(loud)
    #expect(session.level > 0.5)
    session.finish()
    #expect(session.level > 0.5, "live level stays active during the last-word tail")
    microphone.send(loud)
    #expect(session.level > 0.5, "audio arriving during lastWord updates the live level")
    pause.elapse(.milliseconds(300))
    #expect(await eventually { microphone.calls == [.start, .stop] })
    #expect(session.level == 0, "stopMicrophone() clears level immediately")
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .idle })
    #expect(session.level == 0)
  }

  @Test func aRecordingThatIsThrownAwayOrFailsLeavesNoLevel() {
    let session = session(FakeSpeech())
    session.start(locale: english)
    microphone.send(loud)
    session.cancel()
    #expect(session.level == 0)
    session.start(locale: english)
    #expect(session.level == 0)
    microphone.send(loud)
    #expect(session.level > 0.5, "a new recording hears the room afresh")
    microphone.send(.available(false))
    #expect(session.level == 0)
  }

  @Test func soundThatStopsArrivingIsNotAVoice() async {
    let session = session(FakeSpeech())
    session.start(locale: english)
    #expect(await eventually { microphone.signs == 1 })
    microphone.send(loud)
    pause.elapse(.seconds(1))
    #expect(await eventually { microphone.signs == 2 })
    #expect(session.level > 0.5)
    pause.elapse(.seconds(1))
    #expect(await eventually { microphone.signs == 3 })
    #expect(session.level == 0)
    #expect(session.phase == .listening)
    session.cancel()
  }
}
