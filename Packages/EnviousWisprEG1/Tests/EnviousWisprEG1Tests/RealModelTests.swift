import CryptoKit
import Darwin
import EnviousWisprCore
import Foundation
import Synchronization
import Testing

@testable import EnviousWisprEG1

private let modelFolder = ProcessInfo.processInfo.environment["EG1_MODEL_DIR"]
private let stageName = ProcessInfo.processInfo.environment["EG1_STAGE"]
private let cacheFolder = ProcessInfo.processInfo.environment["EG1_CACHE"]
private let qualityPath = ProcessInfo.processInfo.environment["EG1_QUALITY"]
private let qualityOutPath = ProcessInfo.processInfo.environment["EG1_QUALITY_OUT"]

private struct MemorySample: Sendable {
  let physFootprint: UInt64
  let ledgerPeak: UInt64
  let internalBytes: UInt64
  let externalBytes: UInt64
  let compressedBytes: UInt64

  static func mib(_ bytes: UInt64) -> String {
    String(format: "%.2f", Double(bytes) / 1_048_576.0)
  }

  static func mb(_ bytes: UInt64) -> String {
    String(format: "%.2f", Double(bytes) / 1_000_000.0)
  }

  func line(_ label: String) -> String {
    "\(label): phys_footprint=\(physFootprint)B (\(Self.mib(physFootprint)) MiB / "
      + "\(Self.mb(physFootprint)) MB) ledger_phys_footprint_peak=\(ledgerPeak)B "
      + "(\(Self.mib(ledgerPeak)) MiB / \(Self.mb(ledgerPeak)) MB) "
      + "internal=\(Self.mib(internalBytes)) MiB external=\(Self.mib(externalBytes)) MiB "
      + "compressed=\(Self.mib(compressedBytes)) MiB"
  }
}

private func sampleMemory() -> MemorySample {
  var info = task_vm_info_data_t()
  var count = mach_msg_type_number_t(
    MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
  let kr = withUnsafeMutablePointer(to: &info) { ptr in
    ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
      task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
    }
  }
  guard kr == KERN_SUCCESS else {
    return MemorySample(
      physFootprint: 0, ledgerPeak: 0, internalBytes: 0, externalBytes: 0, compressedBytes: 0)
  }
  return MemorySample(
    physFootprint: info.phys_footprint,
    ledgerPeak: UInt64(max(0, info.ledger_phys_footprint_peak)),
    internalBytes: info.internal,
    externalBytes: info.external,
    compressedBytes: info.compressed)
}

private func sha256Hex(of file: URL) throws -> String {
  let handle = try FileHandle(forReadingFrom: file)
  defer { try? handle.close() }
  var hasher = SHA256()
  while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
    hasher.update(data: chunk)
  }
  return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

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
    let model = URL(filePath: try #require(modelFolder), directoryHint: .isDirectory)
    polish.use(modelAt: model)
    #expect(!polish.isReady)
    let clock = ContinuousClock()
    var start = clock.now
    #expect(await polish.prepare(modelAt: model))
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

/// Stage-isolated memory and parity benchmarks. Each test runs in its own fresh process via
/// `--filter` when `EG1_STAGE`, `EG1_MODEL_DIR`, and `EG1_CACHE` are explicitly set.
@Suite(
  .serialized,
  .enabled(if: stageName != nil && modelFolder != nil && cacheFolder != nil))
struct EG1StageBenchmarkTests {
  private struct QualityCase: Decodable {
    let id: String
    let input: String
    let system: String
    let cap: Int
  }

  private struct QualityOutput: Encodable {
    let id: String
    let output: String
    let finishReason: String
    let seconds: Double

    enum CodingKeys: String, CodingKey {
      case id, output
      case finishReason = "finish_reason"
      case seconds
    }
  }

  private func setupEngine() throws -> (
    engine: EG1Engine, polish: EG1Polish, folders: EG1Folders, modelURL: URL
  ) {
    let modelURL = URL(filePath: try #require(modelFolder), directoryHint: .isDirectory)
    let cacheURL = URL(filePath: try #require(cacheFolder), directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: cacheURL, withIntermediateDirectories: true)
    let folders = EG1Folders(cacheRoot: cacheURL, key: MNNModel.key)
    let engine = EG1Engine(folders: folders) { MNNModel(config: $0, prepared: $1) }
    engine.use(modelAt: modelURL)
    let polish = EG1Polish(engine: engine, budget: .seconds(180))
    return (engine, polish, folders, modelURL)
  }

  @Test(.enabled(if: stageName == "cold_prep"))
  func coldPrepOnly() async throws {
    let (_, polish, folders, modelURL) = try setupEngine()
    try #require(!polish.isReady, "Use a fresh EG1_CACHE for a cold run")
    print(sampleMemory().line("pre_work"))
    try #require(await polish.prepare(modelAt: modelURL))
    let atReturn = sampleMemory()
    print(atReturn.line("cold_prep_return"))
    print(
      "cold_prep_peak: \(atReturn.ledgerPeak)B (\(MemorySample.mib(atReturn.ledgerPeak)) MiB / "
        + "\(MemorySample.mb(atReturn.ledgerPeak)) MB)")
    await polish.release()
    let afterUnload = sampleMemory()
    print(afterUnload.line("cold_prep_after_unload"))
    let staticFile = folders.prepared(for: modelURL).appending(path: "0_0_0_0_0.static")
    let digest = try sha256Hex(of: staticFile)
    print("0_0_0_0_0.static sha256 \(digest)")
  }

  @Test(.enabled(if: stageName == "cold_to_polish"))
  func coldToFirstPolish() async throws {
    let (_, polish, _, modelURL) = try setupEngine()
    try #require(!polish.isReady, "Use a fresh EG1_CACHE for a cold run")
    print(sampleMemory().line("pre_work"))
    try #require(await polish.prepare(modelAt: modelURL))
    print(sampleMemory().line("prepare_return"))

    let peakSample = Mutex(sampleMemory().physFootprint)
    let sampler = Task {
      while !Task.isCancelled {
        let current = sampleMemory().physFootprint
        peakSample.withLock { if current > $0 { $0 = current } }
        // settle: periodic 10 ms phys_footprint sampler while polish runs
        try? await Task.sleep(for: .milliseconds(10))
      }
    }
    let result = await polish.polish(
      "um so we will meet on tuesday, no wednesday, to go over the budget",
      locale: Locale(identifier: "en_US"))
    sampler.cancel()
    await sampler.value
    #expect(result.didPolish)

    let sampledPeak = peakSample.withLock { $0 }
    let afterPolish = sampleMemory()
    print(
      "polish_peak: sampled_phys=\(sampledPeak)B (\(MemorySample.mib(sampledPeak)) MiB / "
        + "\(MemorySample.mb(sampledPeak)) MB) "
        + "ledger_peak=\(afterPolish.ledgerPeak)B (\(MemorySample.mib(afterPolish.ledgerPeak)) MiB / "
        + "\(MemorySample.mb(afterPolish.ledgerPeak)) MB)")
    print("polish_result: didPolish=\(result.didPolish) text=\(result.text)")
    await polish.release()
    print(sampleMemory().line("after_unload"))
  }

  @Test(.enabled(if: stageName == "twenty"))
  func twentyDictations() async throws {
    let (_, polish, _, _) = try setupEngine()
    try #require(polish.isReady, "Pre-warm EG1_CACHE before running warm stage")
    print(sampleMemory().line("pre_work"))
    let samples = [
      "um please send the invoice before five pm",
      "hey alex can we move our call to four oclock today",
      "so we need to buy coffee beans wait no tea bags for tomorrow morning",
      "hi sam i reviewed the slides and left two comments on the timeline slide thanks",
      "remind me to call the dentist before noon on thursday to confirm my appointment",
      "um the package arrived this morning and everything inside the box looks intact and ready for setup",
      "let us meet at the north entrance at nine thirty or maybe ten if morning traffic is still heavy on main street",
      "please ask the contractor for an updated quote that separates labor costs and material prices before we sign anything",
      "we finished the first draft of the release notes and will share them with the customer support team right after lunch",
      "hi maya i am running about fifteen minutes late because the commuter train stopped between stations near oak street",
      "um for the workshop next week we need twenty notebooks ballpoint pens and printed name badges stacked at the front registration desk",
      "the test results came back completely normal so we do not need to reschedule the follow up clinic visit that we booked for may",
      "please tell the engineering team that we are switching the weekly planning sync from tuesday morning to wednesday afternoon starting next week",
      "um i checked the storage room and we still have plenty of thermal shipping labels and packing tape but almost no medium cardboard boxes left on the shelf",
      "when you send out the agenda please attach the latest budget spreadsheet from last quarter so everyone joins the review with the exact same baseline numbers",
      "hi jordan thank you for walking through the new onboarding checklist yesterday i updated the first three steps added fresh screenshots and pushed the draft to the shared folder",
      "the catering crew will arrive at seven thirty to set up the coffee and pastry station and then the audiovisual team checks all the wireless microphones in the main hall at eight",
      "um before we publish the product announcement make sure the download button points to the verified archive and double check that the support email address is spelled correctly on every page",
      "so the plan for tomorrow is that we meet the caterers at nine and then walk the lower garden with the florist before noon because the wedding planner arrives right after lunch and wants to review the updated seating chart table layout and rain backup tent near the terrace",
      "hi taylor i walked through the whole venue this morning with the event coordinator and we agreed to keep the welcome table near the main courtyard doors put the acoustic duo under the covered stone terrace in case of afternoon rain and serve cold appetizers on the east lawn at five thirty while the photographer finishes family portraits before dinner starts at seven",
    ]
    // Extend longest cases up to ~1,100 chars so multi-part splitting and warm peak are exercised.
    let extraParagraph =
      " also remind the lighting crew to test the warm string lights along the walkway before "
      + "sunset and confirm that the shuttle driver has the updated hotel pickup list for both "
      + "guest blocks so nobody waits outside after the final toast wraps up at ten thirty."
    let closingParagraph =
      " please send a quick confirmation text to maya and sam once the rental truck clears the "
      + "loading dock and the extra folding chairs are stacked neatly beside the storage shed, and "
      + "leave the signed vendor receipts in the blue folder at the front desk before locking the "
      + "courtyard gate for the night. also check that the kitchen staff packed the remaining "
      + "dessert boxes into the refrigerated van before midnight and left the spare keys inside."
    let extendedSamples = samples.enumerated().map { index, text in
      switch index {
      case 16: text + " please keep two spare power strips behind the podium just in case."
      case 17:
        text
          + " finally ask the legal reviewer to confirm that the open source notices match the "
          + "latest build archive before the public release link goes live tomorrow morning."
      case 18: text + extraParagraph + " we should also double check the microphone batteries."
      case 19: text + extraParagraph + closingParagraph
      default: text
      }
    }
    let locale = Locale(identifier: "en_US")
    var maxStepFootprint: UInt64 = 0
    for (index, text) in extendedSamples.enumerated() {
      let result = await polish.polish(text, locale: locale)
      #expect(result.didPolish, "step \(index + 1) length \(text.count)")
      let mem = sampleMemory()
      if mem.physFootprint > maxStepFootprint { maxStepFootprint = mem.physFootprint }
      print(mem.line("step_\(index + 1)_chars_\(text.count)"))
    }
    let peakMem = sampleMemory()
    print(
      "warm_peak: max_step_phys=\(maxStepFootprint)B (\(MemorySample.mib(maxStepFootprint)) MiB / "
        + "\(MemorySample.mb(maxStepFootprint)) MB) "
        + "ledger_peak=\(peakMem.ledgerPeak)B (\(MemorySample.mib(peakMem.ledgerPeak)) MiB / "
        + "\(MemorySample.mb(peakMem.ledgerPeak)) MB)")
    await polish.release()
    print(sampleMemory().line("after_unload"))
  }

  @Test(.enabled(if: stageName == "quality200" && qualityPath != nil && qualityOutPath != nil))
  func quality200() async throws {
    let (engine, _, _, _) = try setupEngine()
    let inURL = URL(filePath: try #require(qualityPath))
    let outURL = URL(filePath: try #require(qualityOutPath))
    try FileManager.default.createDirectory(
      at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

    let raw = try String(contentsOf: inURL, encoding: .utf8)
    let decoder = JSONDecoder()
    let cases = try raw.split(whereSeparator: \.isNewline).compactMap { line -> QualityCase? in
      let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return nil }
      return try decoder.decode(QualityCase.self, from: Data(trimmed.utf8))
    }
    try #require(!cases.isEmpty)

    try #require(engine.isReady, "Pre-warm EG1_CACHE before running warm stage")
    print(sampleMemory().line("pre_work"))
    let stamp = engine.stamp
    #expect(await engine.load(since: stamp))
    print(sampleMemory().line("warm_after_load"))

    let clock = ContinuousClock()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    var times: [Double] = []
    times.reserveCapacity(cases.count)
    var maxCaseFootprint: UInt64 = 0
    var outputLines = Data()

    for item in cases {
      let start = clock.now
      let answer = await engine.answer(
        system: item.system, user: item.input, maxTokens: item.cap,
        until: .now + .seconds(180), since: stamp)
      let elapsed = clock.now - start
      let seconds =
        Double(elapsed.components.seconds)
        + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000_000.0
      times.append(seconds)

      let (text, reason): (String, String) =
        switch answer {
        case .finished(let value): (value, "stop")
        case .refused: ("", "length")
        case .timedOut, .stopped, .failed: ("", "error")
        }
      let mem = sampleMemory()
      if mem.physFootprint > maxCaseFootprint { maxCaseFootprint = mem.physFootprint }
      let row = try encoder.encode(
        QualityOutput(id: item.id, output: text, finishReason: reason, seconds: seconds))
      outputLines.append(row)
      outputLines.append(0x0A)
    }

    try outputLines.write(to: outURL, options: .atomic)
    let peakMem = sampleMemory()
    print(
      "warm_peak: max_case_phys=\(maxCaseFootprint)B (\(MemorySample.mib(maxCaseFootprint)) MiB / "
        + "\(MemorySample.mb(maxCaseFootprint)) MB) "
        + "ledger_peak=\(peakMem.ledgerPeak)B (\(MemorySample.mib(peakMem.ledgerPeak)) MiB / "
        + "\(MemorySample.mb(peakMem.ledgerPeak)) MB)")

    await engine.release()
    print(sampleMemory().line("warm_after_unload"))

    let sorted = times.sorted()
    let median = sorted[sorted.count / 2]
    let p95 = sorted[min(sorted.count - 1, sorted.count * 95 / 100)]
    let maxSeconds = sorted.last ?? 0
    print(
      String(
        format: "quality200 summary: count=%d median=%.4fs p95=%.4fs max=%.4fs out=%@",
        cases.count, median, p95, maxSeconds, outURL.path))
  }
}
