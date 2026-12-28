import EnviousWisprCore
import EnviousWisprDictation
import Foundation
import Synchronization
import Testing

@testable import EnviousWisprEG1

/// Made-up words and a stand-in engine.
struct KeyboardTests {
  private final class Engine: EG1Running {
    let log = Mutex<[String]>([])
    let isReady: Bool
    init(isReady: Bool = true) { self.isReady = isReady }
    var condition: EG1Condition { .ready }
    func use(modelAt folder: URL?) {}
    func prepare() async -> Bool { true }
    func forgetFailure() {}
    func stop() { log.withLock { $0.append("stop") } }
    func release() async { log.withLock { $0.append("release") } }
    func polish(_ text: String, locale: Locale) async -> CloudPolishResult {
      log.withLock { $0.append("polish") }
      return CloudPolishResult(text: "Polished.", didPolish: true)
    }
  }

  private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  private let locale = Locale(identifier: "en-US")

  private func keyboard(
    _ engine: Engine, choice: OnDeviceChoice? = .on, room: Int = EG1InKeyboard.roomNeeded,
    build: String = "7"
  ) -> EG1InKeyboard {
    EG1InKeyboard(
      model: folder, mark: EG1LoadMark(folder: folder, build: build), choice: { choice },
      room: { room }, make: { _ in engine })
  }

  @Test func withRoomItPolishesLetsGoAndLeavesNoMark() async {
    let engine = Engine()
    let result = await keyboard(engine).polish("um one two three four", locale: locale)
    #expect(result.didPolish)
    #expect(engine.log.withLock { $0 } == ["polish", "release"])
    #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "loading").path))
  }

  @Test @MainActor func withoutRoomNothingLoadsAndNothingIsSaid() async {
    let engine = Engine()
    let eg1 = keyboard(engine, room: EG1InKeyboard.roomNeeded - 1)
    #expect(!eg1.isChosen)
    let result = await eg1.polish("um one two three four", locale: locale)
    #expect(result.text == "um one two three four")
    #expect(result.fallbackReason == .cancelled)
    #expect(engine.log.withLock { $0 }.isEmpty)
  }

  /// The mark as another keyboard, one that is gone by now, would have written it.
  private func mark(of process: String = UUID().uuidString) -> EG1LoadMark {
    EG1LoadMark(folder: folder, build: "7", process: process)
  }

  @Test @MainActor func aSecondDeathTurnsItOffForThatBuild() {
    let engine = Engine()
    for deaths in 1...2 {
      // A keyboard that is closed at it never takes its mark away.
      #expect(mark().hold() != nil)
      #expect(keyboard(engine).isChosen == (deaths < 2))
    }
    #expect(!keyboard(engine).isChosen)
    #expect(keyboard(engine, build: "8").isChosen)
  }

  @Test func aKeyboardThatLeftTheScreenNeverCountsAsADeath() {
    for _ in 1...20 {
      let gone = mark()
      #expect(gone.hold() != nil)
      // It leaves in mid polish, and iOS closes it before the polish can end.
      gone.leave()
      #expect(!mark().isOff)
    }
    #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "deaths.json").path))
  }

  @Test func aPolishEndingLateLeavesTheNextOnesMark() throws {
    let own = mark()
    let first = try #require(own.hold())
    // Its own mark is not a death, and there is one polish at a time.
    #expect(!own.isOff)
    #expect(own.hold() == nil)
    own.leave()
    let second = try #require(own.hold())
    first.release()
    #expect(own.hold() == nil)
    second.release()
    #expect(own.hold() != nil)
  }

  @Test(arguments: [(30, 3.2), (150, 4.0), (900, 9.0), (3000, 9.0)])
  func theWaitGrowsWithTheDictationAndEnds(length: Int, seconds: Double) {
    let budget = EG1InKeyboard.budget(for: String(repeating: "a", count: length))
    #expect(budget == .milliseconds(Int(seconds * 1000)))
  }

  /// Not ready yet, the company chosen before goes on.
  @Test(arguments: [nil, OnDeviceChoice.waiting])
  @MainActor func onlyAModelThatIsOnIsChosen(choice: OnDeviceChoice?) {
    #expect(!keyboard(Engine(), choice: choice).isChosen)
  }

  #if TESTER
    @Test @MainActor func itSaysWhyItDidNotPolish() async {
      let room = EG1InKeyboard.roomNeeded
      func look(_ eg1: EG1InKeyboard) -> OnDeviceLook? {
        _ = eg1.isChosen
        return eg1.lastLook
      }
      #expect(look(keyboard(Engine())) == OnDeviceLook(state: .ready, bytesLeft: room))
      #expect(look(keyboard(Engine(), choice: nil))?.state == .off)
      #expect(look(keyboard(Engine(), choice: .waiting))?.state == .waiting)
      #expect(
        look(keyboard(Engine(), room: room - 1))
          == OnDeviceLook(state: .noRoom, bytesLeft: room - 1))
      #expect(look(keyboard(Engine(isReady: false)))?.state == .notReady)

      let own = mark()
      let held = own.hold()
      let busy = EG1InKeyboard(
        model: folder, mark: own, choice: { .on }, room: { room }, make: { _ in Engine() })
      _ = await busy.polish("um one two three four", locale: locale)
      #expect(busy.lastLook?.state == .held)
      held?.release()
      _ = await busy.polish("um one two three four", locale: locale)
      #expect(busy.lastLook?.state == .ready)

      for _ in 1...2 {
        _ = mark().hold()
        _ = mark().isOff
      }
      #expect(look(keyboard(Engine()))?.state == .stoppedHere)
    }
  #endif
}
