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

  @Test @MainActor func aSecondDeathTurnsItOffForThatBuild() throws {
    let engine = Engine()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for deaths in 1...2 {
      // What a dead keyboard leaves: a mark nobody holds.
      try Data().write(to: folder.appending(path: "loading"))
      #expect(keyboard(engine).isChosen == (deaths < 2))
    }
    #expect(!keyboard(engine).isChosen)
    #expect(keyboard(engine, build: "8").isChosen)
  }

  @Test func aPolishGoingOnElsewhereIsNotADeath() throws {
    let mark = EG1LoadMark(folder: folder, build: "7")
    let held = try #require(mark.hold())
    #expect(!mark.isOff)
    #expect(mark.hold() == nil)
    held.release()
    #expect(mark.hold() != nil)
  }

  @Test(arguments: [(30, 3.2), (150, 4.0), (900, 9.0), (3000, 9.0)])
  func theWaitGrowsWithTheDictationAndEnds(length: Int, seconds: Double) {
    let budget = EG1InKeyboard.budget(for: String(repeating: "a", count: length))
    #expect(budget == .milliseconds(Int(seconds * 1000)))
  }
}
