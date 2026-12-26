#if canImport(UIKit)
  import Testing
  import UIKit
  import WebKit

  @testable import EnviousWisprDictation

  /// The real page in a real web view, hearing a tone the page plays to itself: no microphone is
  /// used. Needs iOS, so it runs in a simulator: `scripts/test-keyboard-kit.sh`.
  @MainActor final class WebMicrophoneTests {
    /// A window without a scene, as there is no app here. Its own initializers are deprecated.
    private let window = (UIWindow.self as NSObject.Type).init() as! UIWindow
    private let keyboard = UIView()
    private var microphone: WebMicrophone!
    private var events: [MicrophoneEvent] = []

    /// How much has been heard.
    private var seconds: Double {
      events.reduce(0) {
        if case .audio(let audio) = $1 {
          $0 + SpeechAudio.duration(ofBytes: audio.count)
        } else {
          $0
        }
      }
    }
    /// Everything it told except the sound.
    private var told: [MicrophoneEvent] {
      events.filter { if case .audio = $0 { false } else { true } }
    }

    @Test func soundArrivesUntilTheStop() async throws {
      open()
      try await until { self.told == [.available(true)] }
      microphone.start()
      try await until { self.seconds > 0.5 }
      microphone.stop()
      try await until { self.told == [.available(true), .stopped] }
      try await until { try await self.page("isOff()") }
      let pieces = events.compactMap { if case .audio(let audio) = $0 { audio } else { nil } }
      // Past the first blocks, in which the tone is still starting.
      let heard = tone(in: pieces.dropFirst(2).prefix(4).reduce(Data(), +))
      #expect(abs(heard.frequency - 440) < 15, "\(heard.frequency) Hz")
      #expect(heard.amplitude > 0.9, "the tone is as loud as it can be: \(heard.amplitude)")
    }

    @Test func aTapBeforeThePageIsReadyRecordsOnceItIs() async throws {
      open()
      microphone.start()
      #expect(events.isEmpty)
      try await until { self.seconds > 0 }
    }

    @Test func aStopWhileTheMicrophoneIsOpeningTurnsItOff() async throws {
      open("holds = true")
      try await until { self.told == [.available(true)] }
      microphone.start()
      try await until { try await self.page("answers.length === 1") }
      microphone.stop()
      try await until { self.told == [.available(true), .stopped] }
      try await answerLate()
      #expect(told == [.available(true), .stopped])
    }

    @Test func aCancelWhileTheMicrophoneIsOpeningTurnsItOff() async throws {
      open("holds = true")
      try await until { self.told == [.available(true)] }
      microphone.start()
      try await until { try await self.page("answers.length === 1") }
      microphone.cancel()
      try await answerLate()
      #expect(told == [.available(true)])
    }

    @Test func aKeyboardThatStopsAnsweringTurnsTheMicrophoneOffAndIsTold() async throws {
      open()
      microphone.start()
      try await until { self.seconds > 0 }
      for _ in 1...3 {
        try await letPass("limit - 1")
        microphone.keepAlive()
      }
      #expect(told == [.available(true)])
      try await letPass("limit + 1")
      try await until { self.told == [.available(true), .interrupted] }
      try await until { try await self.page("isOff()") }
    }

    @Test func aMicrophoneIOSTakesAwayKeepsWhatWasSaid() async throws {
      open()
      microphone.start()
      try await until { self.seconds > 0.5 }
      try await webView.evaluateJavaScript("tracks[0].stop()")
      try await until { self.told == [.available(true), .interrupted] }
    }

    @Test func aPageThatEndsKeepsWhatWasSaidAndTheNextOneRecords() async throws {
      open()
      microphone.start()
      try await until { self.seconds > 0.5 }
      let process = try #require(webView.value(forKey: "_webProcessIdentifier") as? pid_t)
      #expect(kill(process, SIGKILL) == 0)
      try await until { self.told == [.available(true), .interrupted, .available(true)] }
      events = []
      microphone.start()
      try await until { self.seconds > 0.5 }
    }

    @Test func aRefusedMicrophoneSaysSo() async throws {
      open("refuses = true")
      microphone.start()
      try await until { self.told == [.available(true), .failed("NotAllowedError")] }
    }

    @Test func aPageThatMayNotRecordSaysSo() async throws {
      open("Object.defineProperty(navigator, 'mediaDevices', { value: undefined })")
      try await until { self.told == [.available(false)] }
    }

    /// Stands in for the microphone and the clock, so a slow Mac changes nothing.
    private static let stage = """
      let now = 0, looks = 0;
      Date.now = () => now;
      const every = setInterval;
      window.setInterval = (look, pace) => every(() => { look(); looks += 1; }, pace);

      let holds = false, refuses = false;
      const answers = [], tracks = [];
      const isOff = () => tracks.length > 0 && tracks.every((track) => track.readyState === "ended");
      Object.defineProperty(navigator, "mediaDevices", { configurable: true, value: {
        getUserMedia: async () => {
          if (refuses) throw new DOMException("", "NotAllowedError");
          if (holds) await new Promise((answer) => answers.push(answer));
          const context = new AudioContext();
          const tone = context.createOscillator(), out = context.createMediaStreamDestination();
          tone.connect(out);
          tone.start();
          tracks.push(...out.stream.getAudioTracks());
          return out.stream;
        }
      } });
      """

    private func open(_ setup: String = "") {
      window.isHidden = false
      window.addSubview(keyboard)
      let stage = "<script>\(Self.stage)\(setup)</script>"
      microphone = WebMicrophone(host: keyboard, page: stage + RecorderPage.html)
      microphone.onEvent = { [weak self] in self?.events.append($0) }
    }

    private var webView: WKWebView { keyboard.subviews.compactMap { $0 as? WKWebView }.last! }

    private func page(_ condition: String) async throws -> Bool {
      try await webView.evaluateJavaScript(condition) as? Bool ?? false
    }

    /// Returns once the page has looked at the clock again.
    private func letPass(_ milliseconds: String) async throws {
      try await webView.evaluateJavaScript("now += \(milliseconds); looks = 0")
      try await until { try await self.page("looks > 0") }
    }

    /// The microphone opens only now, when nobody wants it any more.
    private func answerLate() async throws {
      try await webView.evaluateJavaScript("answers[0]()")
      try await until { try await self.page("isOff()") }
      #expect(seconds == 0)
    }

    /// Returns once the condition holds, and fails if it never does.
    private func until(_ condition: () async throws -> Bool) async throws {
      for _ in 0..<6_000 {
        if try await condition() { return }
        // deadline-fallback: the signal is the condition itself, looked for here
        try await Task.sleep(for: .milliseconds(5))
      }
      try #require(Bool(false), "told \(told), heard \(seconds) s")
    }
  }
#endif
