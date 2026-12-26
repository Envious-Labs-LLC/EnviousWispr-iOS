import EnviousWisprCore
import Foundation
import Testing

@testable import EnviousWisprEG1

private let modelFolder = ProcessInfo.processInfo.environment["EG1_MODEL_DIR"]

/// The shipped Swift path with the real model. It runs only when `EG1_MODEL_DIR` names a folder of
/// the five model files, which are never in this repository.
@Suite(.enabled(if: modelFolder != nil))
struct RealModelTests {
  @Test func theRealModelPreparesAndPolishes() async throws {
    let cache = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: cache) }
    // A long limit: this run is about the words, and a busy Mac is several times slower.
    let folders = EG1Folders(cacheRoot: cache, key: MNNModel.key)
    let polish = EG1Polish(
      engine: EG1Engine(folders: folders) { MNNModel(config: $0, prepared: $1) },
      budget: .seconds(180))
    polish.use(modelAt: URL(filePath: try #require(modelFolder), directoryHint: .isDirectory))
    #expect(!polish.isReady)
    let clock = ContinuousClock()
    var start = clock.now
    #expect(await polish.prepare())
    print("EG1 prepared in \(clock.now - start)")

    let long = """
      um so the plan for tomorrow is that we meet the caterers at nine and then walk the garden \
      with the florist. the florist cannot come until noon so we will see the planner first. we \
      still need to settle where the band sets up and whether the tables go under the trees. i \
      think the gravel is safer if it rains again like it did last week. please ask the venue \
      about the covered terrace and how many people it holds. and tell the couple before friday. \
      sorry, i meant before thursday. also remind them that the final numbers are due on monday.
      """
    let cases = [
      ("en_US", "um we will meet on tuesday, no wednesday, to go over the budget"),
      ("ja_JP", "えーと明日の会議は三時からです、いや四時からです、資料を忘れないでください"),
      ("zh_CN", "嗯那个我们明天下午三点开会，不对是四点开会，记得带上预算表"),
      ("en_US", long),
    ]
    for (language, text) in cases {
      start = clock.now
      let result = await polish.polish(text, locale: Locale(identifier: language))
      print("EG1 \(language) \(clock.now - start) \(result.didPolish) \(result.text)")
      #expect(result.didPolish, "\(language)")
      #expect(result.text != text)
    }
    await polish.release()
  }
}
