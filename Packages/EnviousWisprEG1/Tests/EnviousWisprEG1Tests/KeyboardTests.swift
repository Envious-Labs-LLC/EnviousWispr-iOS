import EnviousWisprCore
import Foundation
import Synchronization
import Testing

@testable import EnviousWisprEG1

/// Made-up words and a stand-in engine.
struct KeyboardTests {
  private final class Engine: EG1Running {
    let log = Mutex<[String]>([])
    let isReady = true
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
    _ engine: Engine, room: Int = EG1InKeyboard.roomNeeded, build: String = "7"
  ) -> EG1InKeyboard {
    EG1InKeyboard(
      model: folder, mark: EG1LoadMark(folder: folder, build: build), isOn: { true },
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
}
