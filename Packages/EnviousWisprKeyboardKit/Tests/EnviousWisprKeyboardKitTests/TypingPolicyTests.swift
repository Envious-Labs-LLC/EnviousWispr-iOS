import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

@MainActor
final class TypingPolicyTests: XCTestCase {
  private final class Checker: TextChecking {
    func isWordValid(_ word: String) -> Bool {
      ["hello", "the", "world"].contains(word.lowercased())
    }
    func guesses(for word: String) -> [String] { [] }
    func completions(for prefix: String) -> [String] { [] }
  }

  private func autocorrect() -> AutocorrectEngine {
    AutocorrectEngine(checker: Checker())
  }

  func testFirstQuotedKeepAndImmediateRevertBothLastTheSessionWithAsyncStrip() throws {
    for revert in [false, true] {
      let target = FixtureTextTarget()
      target.autocapitalizationType = UITextAutocapitalizationType.none
      let corrector = autocorrect()
      corrector.decoder = TypingDecoder(model: try XCTUnwrap(TypingDecoderModel.bundled))
      let engine = TypingEngine(target: target, autocorrect: corrector)
      var time = 100.0
      engine.clock = { time }
      engine.configureForField()
      func tap(_ kind: KeyKind) throws {
        let frame = try XCTUnwrap(engine.layout.key(kind)).frame
        let point = CGPoint(x: frame.midX, y: frame.midY)
        engine.touchBegan(id: 1, at: point)
        engine.touchEnded(id: 1, at: point)
        time += 0.1
      }
      for letter in "teh" { try tap(.character(String(letter))) }
      if revert {
        try tap(.space)
        XCTAssertEqual(target.text, "the ")
        try tap(.delete)
        XCTAssertEqual(engine.suggestions.first?.kind, .revert)
      } else {
        XCTAssertEqual(engine.suggestions.first?.kind, .keepLiteral)
      }
      engine.acceptSuggestion(try XCTUnwrap(engine.suggestions.first))
      XCTAssertTrue(corrector.suppressedInSession.contains("teh"))
      XCTAssertNil(
        corrector.replacementOnSpace(beforeInput: "teh", field: .text, autocorrectionType: .default)
      )
      // Nothing is kept: the next session corrects it again.
      let fresh = autocorrect()
      XCTAssertEqual(
        fresh.replacementOnSpace(beforeInput: "teh", field: .text, autocorrectionType: .default)?
          .replacement, "the")
    }
  }

  func testOffensiveWordsTheModelKnowsStayBlocked() throws {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    let words = OffensiveWords.bundled
    let known = words.entries.filter { model.index(of: $0) != nil }
    XCTAssertGreaterThan(known.count, 50, "the list must exercise bundled model words")
    for word in known {
      XCTAssertTrue(words.blocks(word))
      XCTAssertTrue(words.blocks(word.uppercased()))
    }
  }

  func testModelChangeDiscardsQueuedCompletionAndContinuationMass() async throws {
    let english = try XCTUnwrap(TypingDecoderModel.bundled)
    let other = try XCTUnwrap(TypingDecoderModel.load())
    // Also cover the empty-completions snapshot queued before letterOdds is installed.
    for oldModel in [other, nil] as [TypingDecoderModel?] {
      let target = FixtureTextTarget(text: "ca")
      target.autocapitalizationType = UITextAutocapitalizationType.none
      let corrector = autocorrect()
      corrector.decoder = TypingDecoder(model: other)
      let engine = TypingEngine(target: target, autocorrect: corrector)
      engine.letterOdds = oldModel
      engine.refreshSuggestions()
      // Finish the serial search while holding the main actor. Its completion is now
      // queued, but cannot run until after we change the model below.
      engine.suggestionWorker.queue.sync {}
      if let oldModel {
        XCTAssertNotNil(oldModel.continuations(after: try XCTUnwrap(oldModel.encode("ca"))))
      }
      let pending = engine.suggestions
      engine.letterOdds = english
      let stale = expectation(description: "the old model must not publish")
      stale.isInverted = true
      engine.onChange = { stale.fulfill() }
      // settle: nothing signals that a dropped result was dropped.
      await fulfillment(of: [stale], timeout: 0.1)
      XCTAssertEqual(engine.suggestions, pending)
      XCTAssertNil(engine.continuationMass(oldModel ?? english))

      let fresh = expectation(description: "the new model publishes")
      engine.onChange = { fresh.fulfill() }
      engine.refreshSuggestions()
      await fulfillment(of: [fresh], timeout: 5)
      XCTAssertNotNil(engine.continuationMass(english))
      XCTAssertGreaterThan(
        engine.suggestions.count, 1, "stale empty completions must not mask the new model")
    }
  }

  func testValidityListSurvivesDisablingSpatialDecoder() throws {
    let checker = SystemTextChecker()
    let engine = AutocorrectEngine(checker: checker)
    engine.decoder = TypingDecoder(model: try XCTUnwrap(TypingDecoderModel.bundled))
    engine.decoder = nil
    XCTAssertNotNil(checker.bundledWords)
    XCTAssertFalse(checker.isWordValid("qzxjvkq"))
  }

  func testAllCrossRowAdjacentQwertyCentersStayWithinMaxTapCostAndSwipeKeepsGaussians() throws {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    let p = TypingDecoder.Parameters()
    let keys = try XCTUnwrap(TypingDecoder.Keys(layout: KeyboardLayout(width: 393)))
    let rows: [[Character]] = [Array("qwertyuiop"), Array("asdfghjkl"), Array("zxcvbnm")]
    var rowOf: [Character: Int] = [:]
    for (r, row) in rows.enumerated() {
      for ch in row { rowOf[ch] = r }
    }
    var checked = 0
    for (from, fromPt) in keys.centres {
      guard let r0 = rowOf[from] else { continue }
      let row = try XCTUnwrap(
        TypingDecoder.tapCostMatrix(taps: [fromPt], model: model, keys: keys, parameters: p)
      ).first!
      XCTAssertEqual(row[Int(try XCTUnwrap(model.codes[from]))], 0, accuracy: 1e-12)
      for (to, toPt) in keys.centres {
        guard let r1 = rowOf[to], abs(r0 - r1) == 1 else { continue }
        let dx = abs(fromPt.x - toPt.x) / keys.pitch.width
        guard dx <= 0.55 else { continue }
        let cost = row[Int(try XCTUnwrap(model.codes[to]))]
        XCTAssertLessThanOrEqual(
          cost, p.maxTapCost, "\(from)->\(to) cost \(cost) exceeds maxTapCost \(p.maxTapCost)")
        checked += 1
      }
    }
    // 36 directed row-0 <-> row-1 pairs + 14 directed row-1 <-> row-2 pairs.
    XCTAssertEqual(checked, 50)
    // SwipeDecoder still loads swipe-fitted en.keyshapes untouched.
    let swipeDecoder = SwipeDecoder(model: model)
    XCTAssertNotNil(swipeDecoder.keyGaussians)
  }

  func testWorkerDiscardsRunningAndQueuedStaleResults() async {
    let worker = SuggestionWorker()
    let started = expectation(description: "old search started")
    let latest = expectation(description: "latest search published")
    let release = DispatchSemaphore(value: 0)
    var published: [Int] = []
    worker.submit(
      {
        XCTAssertFalse(Thread.isMainThread)
        started.fulfill()
        // deadline-fallback: a test that ends without letting go frees the queue
        _ = release.wait(timeout: .now() + 30)
        return 1
      }, completion: { published.append($0) })
    await fulfillment(of: [started], timeout: 5)
    worker.submit({ 2 }, completion: { published.append($0) })
    worker.submit(
      { 3 },
      completion: { value in
        published.append(value)
        latest.fulfill()
      })
    release.signal()
    await fulfillment(of: [latest], timeout: 5)
    XCTAssertEqual(published, [3])
  }

  func testRapidLettersAndSpaceMatchSynchronousCommitWhileStripIsBusy() async throws {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    func make(_ execution: SuggestionWorker.Execution) -> (TypingEngine, FixtureTextTarget) {
      let target = FixtureTextTarget()
      target.autocapitalizationType = UITextAutocapitalizationType.none
      let corrector = autocorrect()
      corrector.decoder = TypingDecoder(model: model)
      let engine = TypingEngine(
        suggestionExecution: execution, target: target, autocorrect: corrector)
      engine.width = 393
      engine.configureForField()
      return (engine, target)
    }
    let (background, actual) = make(.background)
    let (immediate, expected) = make(.immediate)
    let started = expectation(description: "strip busy")
    let released = DispatchSemaphore(value: 0)
    background.suggestionWorker.submit(
      {
        started.fulfill()
        // deadline-fallback: a test that ends without letting go frees the queue
        _ = released.wait(timeout: .now() + 30)
        return 0
      }, completion: { _ in XCTFail("stale strip work published") })
    await fulfillment(of: [started], timeout: 5)
    defer { released.signal() }
    var now = 100.0
    var letterMicros: [Double] = []
    for character in String(repeating: "hellp teh world ", count: 10) {
      for engine in [background, immediate] {
        engine.clock = { now }
        let kind: KeyKind = character == " " ? .space : .character(String(character))
        let frame = try XCTUnwrap(engine.layout.key(kind)).frame
        let point = CGPoint(x: frame.midX, y: frame.midY)
        engine.touchBegan(id: 1, at: point)
        let started = DispatchTime.now().uptimeNanoseconds
        engine.touchEnded(id: 1, at: point)
        if engine === background, character != " " {
          letterMicros.append(Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000)
        }
      }
      now += 0.08
    }
    let sorted = letterMicros.sorted()
    let p95 = sorted[Int(Double(sorted.count - 1) * 0.95)]
    XCTAssertLessThan(p95, 1_000, "lexical search must not block the main actor")
    XCTAssertEqual(actual.text, expected.text)
    XCTAssertTrue(actual.text.contains("the "))
    XCTAssertEqual(
      background.suggestions, immediate.suggestions,
      "Space publishes current next-word predictions, not old lexical readings")
  }

  func testARevertedTwoLetterTokenStaysAsTypedForTheSession() throws {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    let target = FixtureTextTarget(text: "that ")
    let ac = AutocorrectEngine()
    ac.contextModel = model
    ac.decoder = TypingDecoder(model: model)
    let engine = TypingEngine(suggestionExecution: .immediate, target: target, autocorrect: ac)
    engine.width = 402
    engine.letterOdds = model
    var now = 1_000.0
    engine.clock = {
      now += 0.1
      return now
    }
    engine.configureForField()
    func typeLowJs() throws {
      let jHit = try XCTUnwrap(engine.layout.key(.character("j"))).hitFrame
      let lowI = CGPoint(x: jHit.minX + 0.5 * jHit.width, y: jHit.minY + 20)
      let s = try XCTUnwrap(engine.layout.key(.character("s"))).frame
      let sp = try XCTUnwrap(engine.layout.key(.space)).frame
      for pt in [lowI, CGPoint(x: s.midX, y: s.midY), CGPoint(x: sp.midX, y: sp.midY)] {
        engine.touchBegan(id: 1, at: pt)
        engine.touchEnded(id: 1, at: pt)
      }
    }
    try typeLowJs()
    XCTAssertEqual(target.text, "that is ")
    engine.deleteBackward()
    engine.acceptSuggestion(try XCTUnwrap(engine.suggestions.first { $0.kind == .revert }))
    XCTAssertEqual(target.text, "that js")
    engine.insert(" that ")
    try typeLowJs()
    XCTAssertEqual(target.text, "that js that js ")
  }

  func testMidWordTypingNeverBlanksSuggestionTailAndRejectsStaleTailTaps() async throws {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    let target = FixtureTextTarget()
    target.autocapitalizationType = UITextAutocapitalizationType.none
    let ac = AutocorrectEngine(checker: SystemTextChecker())
    ac.decoder = TypingDecoder(model: model)
    let engine = TypingEngine(suggestionExecution: .background, target: target, autocorrect: ac)
    engine.width = 402
    engine.letterOdds = model
    var now = 100.0
    engine.clock = {
      now += 0.08
      return now
    }
    engine.configureForField()
    XCTAssertEqual(engine.suggestions.count, 3, "sentence starters fill all 3 slots")

    var observed: [[KeyboardSuggestion]] = []
    engine.onChange = { [weak engine] in
      guard let engine else { return }
      if observed.last != engine.suggestions {
        observed.append(engine.suggestions)
      }
    }

    func drainStrip() async {
      engine.suggestionWorker.queue.sync {}
      await Task.yield()
      // settle: the strip publishes on the main actor after the worker; one frame and a half.
      try? await Task.sleep(for: .milliseconds(25))
    }

    for letter in "every" {
      let frame = try XCTUnwrap(engine.layout.key(.character(String(letter)))).frame
      let pt = CGPoint(x: frame.midX, y: frame.midY)
      engine.touchBegan(id: 1, at: pt)
      engine.touchEnded(id: 1, at: pt)
      await drainStrip()
    }

    XCTAssertFalse(observed.isEmpty)
    for snapshot in observed {
      XCTAssertGreaterThan(
        snapshot.count, 1,
        "mid-word typing must never emit an intermediate 1-slot [keepLiteral] wipe: \(snapshot)"
      )
    }

    // Hold the worker busy while typing a new letter; tapping a carried stale tail pill must
    // be ignored while slot 0 keepLiteral still works.
    let gate = DispatchSemaphore(value: 0)
    let started = expectation(description: "worker blocked")
    engine.suggestionWorker.submit(
      {
        started.fulfill()
        // deadline-fallback: a test that ends without letting go frees the queue
        _ = gate.wait(timeout: .now() + 30)
        return 0
      }, completion: { _ in })
    await fulfillment(of: [started], timeout: 5)
    defer { gate.signal() }

    let prevTail = try XCTUnwrap(engine.suggestions.dropFirst().first)
    let zFrame = try XCTUnwrap(engine.layout.key(.character("z"))).frame
    engine.touchBegan(id: 2, at: CGPoint(x: zFrame.midX, y: zFrame.midY))
    engine.touchEnded(id: 2, at: CGPoint(x: zFrame.midX, y: zFrame.midY))
    XCTAssertEqual(target.text, "everyz")
    XCTAssertEqual(engine.suggestions.first?.replacement, "everyz")
    XCTAssertTrue(
      engine.suggestions.dropFirst().contains(prevTail), "tail held visually without flashing")

    engine.acceptSuggestion(prevTail)
    XCTAssertEqual(
      target.text, "everyz", "stale carried-over tail tap must not corrupt the new buffer")

    // Synchronous rollover border tap must still resolve continuationMass immediately.
    let mass = engine.continuationMass(model, computeIfMissing: true)
    XCTAssertNil(
      mass, "no English continuation after 'everyz', but cache is populated without error")

    // Slot 0 keepLiteral remains tappable while the background worker is still in flight.
    engine.acceptSuggestion(try XCTUnwrap(engine.suggestions.first))
    XCTAssertEqual(target.text, "everyz ")
    let tTarget = FixtureTextTarget()
    tTarget.autocapitalizationType = UITextAutocapitalizationType.none
    let tAc = AutocorrectEngine(checker: SystemTextChecker())
    tAc.decoder = TypingDecoder(model: model)
    let tEngine = TypingEngine(suggestionExecution: .background, target: tTarget, autocorrect: tAc)
    tEngine.width = 402
    tEngine.letterOdds = model
    tEngine.configureForField()
    let tKey = try XCTUnwrap(tEngine.layout.key(.character("t")))
    let hKey = try XCTUnwrap(tEngine.layout.key(.character("h")))
    // Two-thumb rollover: hold 't', press near 'h'/'g' border before releasing 't'.
    tEngine.touchBegan(id: 1, at: CGPoint(x: tKey.frame.midX, y: tKey.frame.midY))
    tEngine.touchBegan(id: 2, at: CGPoint(x: hKey.hitFrame.minX - 1, y: hKey.frame.midY))
    XCTAssertNotNil(
      tEngine.continuationMass(model), "rollover border tap fills continuationCache immediately")
    XCTAssertEqual(
      tEngine.touches[2]?.key.character, "h",
      "letterOdds still biases toward 'h' after 't' on rollover")
    tEngine.touchEnded(id: 1, at: CGPoint(x: tKey.frame.midX, y: tKey.frame.midY))
    tEngine.touchEnded(id: 2, at: CGPoint(x: hKey.hitFrame.minX - 1, y: hKey.frame.midY))
  }

  func testCenteredCrossRowTyposAutoCorrectAndNearMissesShowInStrip() throws {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    func makeEngine() -> (FixtureTextTarget, TypingEngine) {
      let target = FixtureTextTarget()
      target.autocapitalizationType = UITextAutocapitalizationType.none
      let ac = AutocorrectEngine(checker: SystemTextChecker())
      ac.contextModel = model
      ac.decoder = TypingDecoder(model: model)
      let engine = TypingEngine(suggestionExecution: .immediate, target: target, autocorrect: ac)
      engine.width = 402
      engine.letterOdds = model
      var now = 100.0
      engine.clock = {
        now += 0.1
        return now
      }
      engine.configureForField()
      return (target, engine)
    }
    func tapCentered(_ word: String, on engine: TypingEngine) throws {
      for ch in word {
        let kind: KeyKind = ch == " " ? .space : .character(String(ch))
        let frame = try XCTUnwrap(engine.layout.key(kind)).frame
        let pt = CGPoint(x: frame.midX, y: frame.midY)
        engine.touchBegan(id: 1, at: pt)
        engine.touchEnded(id: 1, at: pt)
      }
    }

    let (t1, e1) = makeEngine()
    try tapCentered("everythjnf ", on: e1)
    XCTAssertEqual(t1.text, "everything ")

    let (t2, e2) = makeEngine()
    try tapCentered("versikn ", on: e2)
    XCTAssertEqual(t2.text, "version ")

    let (t3, e3) = makeEngine()
    try tapCentered("tversikn", on: e3)
    XCTAssertTrue(
      e3.suggestions.dropFirst().contains { $0.replacement.lowercased() == "version" },
      "tversikn strip should surface 'version' via widened beam + near-miss: \(e3.suggestions)"
    )
    try tapCentered(" ", on: e3)
    XCTAssertEqual(t3.text, "tversikn ", "near-miss must not auto-replace when below autoMargin")

    let (t4, e4) = makeEngine()
    try tapCentered("suxjss", on: e4)
    XCTAssertTrue(
      e4.suggestions.dropFirst().contains { $0.replacement.lowercased() == "sucks" },
      "suxjss strip should surface 'sucks' as a tappable near-miss: \(e4.suggestions)"
    )
    try tapCentered(" ", on: e4)
    XCTAssertEqual(t4.text, "suxjss ", "near-miss 'sucks' must stay strip-only on space")
  }

  func testLowercaseRewritePenalizesStrongEnglishProperNouns() throws {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    let names = try XCTUnwrap(SortedWordList.names)
    XCTAssertGreaterThanOrEqual(try XCTUnwrap(names.value(of: "lakers")), 90)

    let keys = try XCTUnwrap(TypingDecoder.Keys(layout: KeyboardLayout(width: 402)))
    func nudgedLakts() throws -> [CGPoint] {
      let l = try XCTUnwrap(keys.centres["l"])
      let a = try XCTUnwrap(keys.centres["a"])
      let k = try XCTUnwrap(keys.centres["k"])
      let t = try XCTUnwrap(keys.centres["t"])
      let r = try XCTUnwrap(keys.centres["r"])
      let s = try XCTUnwrap(keys.centres["s"])
      // Nudge 't' 30% toward 'r': without proper-noun penalty, 'lakers' clears autoMargin.
      let tNearR = CGPoint(x: t.x + 0.30 * (r.x - t.x), y: t.y)
      // Up and down as in fast typing: typed with care, "lakts" stays whatever it is near.
      let away = 0.34 * keys.pitch.height
      return zip([l, a, k, tNearR, s], [away, -away, away, -away, away])
        .map { CGPoint(x: $0.x, y: $0.y + $1) }
    }

    let taps = try nudgedLakts()
    let unpenalized = TypingDecoder(model: model)
    XCTAssertEqual(
      unpenalized.decide(
        taps: taps, typed: "lakts", previous: "have", literalIsValid: false, keys: keys)?
        .replacement, "lakers")

    var penalized = TypingDecoder(model: model)
    penalized.properNouns = names
    XCTAssertNil(
      penalized.decide(
        taps: taps, typed: "lakts", previous: "have", literalIsValid: false, keys: keys)?
        .replacement,
      "lowercase 'lakts' must not auto-replace into proper noun 'Lakers'"
    )

    // End-to-end through AutocorrectEngine: lowercase stays literal, exact 'lakers' still
    // capitalises, and unambiguous proper-noun typos ('mray' -> 'Mary') still correct.
    let ac = AutocorrectEngine(checker: SystemTextChecker())
    ac.contextModel = model
    ac.decoder = TypingDecoder(model: model)
    ac.decoderKeys = keys
    ac.decoderTaps = taps
    XCTAssertNil(
      ac.replacementOnSpace(
        beforeInput: "we have lakts", field: .text, autocorrectionType: .default))
    XCTAssertEqual(
      ac.replacementOnSpace(
        beforeInput: "we have Lakts", field: .text, autocorrectionType: .default)?.replacement,
      "Lakers")
    ac.decoderTaps = try "lakers".map { try XCTUnwrap(keys.centres[$0]) }
    XCTAssertEqual(
      ac.replacementOnSpace(beforeInput: "the lakers", field: .text, autocorrectionType: .default)?
        .replacement, "Lakers")
    ac.decoderTaps = try "mray".map { try XCTUnwrap(keys.centres[$0]) }
    XCTAssertEqual(
      ac.replacementOnSpace(beforeInput: "ask mray", field: .text, autocorrectionType: .default)?
        .replacement, "Mary")
  }
}
