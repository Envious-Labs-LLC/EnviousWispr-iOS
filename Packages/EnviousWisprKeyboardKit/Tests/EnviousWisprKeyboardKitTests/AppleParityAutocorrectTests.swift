import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

@MainActor
final class AppleParityAutocorrectTests: XCTestCase {
  private var now: TimeInterval = 1_000

  private func makeHarness(
    before: String = "",
    autocapitalization: UITextAutocapitalizationType = UITextAutocapitalizationType.none,
    autocorrection: UITextAutocorrectionType = .default,
    keyboardType: UIKeyboardType = .default,
    isSecure: Bool? = nil
  ) throws -> (engine: TypingEngine, target: FixtureTextTarget, autocorrect: AutocorrectEngine) {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    let target = FixtureTextTarget(text: before)
    target.autocapitalizationType = autocapitalization
    target.autocorrectionType = autocorrection
    target.keyboardType = keyboardType
    target.isSecureTextEntry = isSecure
    let autocorrect = AutocorrectEngine(checker: SystemTextChecker())
    autocorrect.contextModel = model
    autocorrect.decoder = TypingDecoder(model: model)
    let engine = TypingEngine(
      suggestionExecution: .immediate, target: target, autocorrect: autocorrect)
    engine.width = 402
    engine.letterOdds = model
    engine.clock = { [unowned self] in now }
    engine.configureForField()
    return (engine, target, autocorrect)
  }

  private func tap(_ kind: KeyKind, on engine: TypingEngine, offset: CGPoint = .zero) throws {
    if engine.layout.key(kind) == nil {
      let toNumbers = KeyKind.layerSwitch(.numbers)
      if engine.layout.key(toNumbers) != nil {
        try tapDirect(toNumbers, on: engine, offset: .zero)
      }
      if engine.layout.key(kind) == nil {
        let toSymbols = KeyKind.layerSwitch(.symbols)
        if engine.layout.key(toSymbols) != nil {
          try tapDirect(toSymbols, on: engine, offset: .zero)
        }
      }
    }
    try tapDirect(kind, on: engine, offset: offset)
  }

  private func tapDirect(_ kind: KeyKind, on engine: TypingEngine, offset: CGPoint) throws {
    let frame = try XCTUnwrap(engine.layout.key(kind), "missing key \(kind)").frame
    let point = CGPoint(x: frame.midX + offset.x, y: frame.midY + offset.y)
    engine.touchBegan(id: 1, at: point)
    engine.touchEnded(id: 1, at: point)
    now += 0.12
  }

  private func typeCentered(_ text: String, on engine: TypingEngine) throws {
    for ch in text {
      if ch == " " {
        try tap(.space, on: engine)
        continue
      }
      if ch == "\n" {
        try tap(.returnKey, on: engine)
        continue
      }
      if ch.isLetter {
        let wantUpper = ch.isUppercase
        if engine.layout.layer != .letters {
          try tap(.layerSwitch(.letters), on: engine)
        }
        if engine.isUppercase != wantUpper {
          try tap(.shift, on: engine)
        }
        try tap(.character(String(ch).lowercased()), on: engine)
      } else {
        try tap(.character(String(ch)), on: engine)
      }
    }
  }

  private func typedOutcome(
    _ typed: String,
    ending: String = " ",
    before: String = "we ",
    autocorrection: UITextAutocorrectionType = .default
  ) throws -> String {
    let (engine, target, _) = try makeHarness(before: before, autocorrection: autocorrection)
    try typeCentered(typed + ending, on: engine)
    let result = SmartPunctuation.plain(target.text)
    XCTAssertTrue(result.hasPrefix(before), "expected prefix \(before) in \(result)")
    return String(result.dropFirst(before.count))
  }

  // MARK: - 1. Centered-Tap Positive Matrix

  func testCenteredTapPositiveMatrixFixesOnSpaceReturnAndPunctuation() throws {
    let centeredTypos: [(typed: String, expected: String)] = [
      ("hte", "the"), ("taht", "that"), ("helpo", "help"), ("becuase", "because"),
      ("recieve", "receive"), ("definately", "definitely"), ("seperate", "separate"),
      ("untill", "until"), ("thier", "their"), ("wiht", "with"), ("cmputr", "computer"),
      ("tommorow", "tomorrow"), ("probly", "probably"), ("goign", "going"),
      ("mispell", "misspell"), ("ninty", "ninety"), ("tyrany", "tyranny"),
      ("quizes", "quizzes"), ("gueses", "guesses"), ("awsome", "awesome"),
      ("occassion", "occasion"), ("wonderfull", "wonderful"), ("tihs", "this"),
      ("waht", "what"), ("jsut", "just"), ("knwo", "know"), ("ahve", "have"),
      ("abotu", "about"), ("yatch", "yacht"), ("necesssary", "necessary"),
      ("accomodate", "accommodate"), ("occured", "occurred"), ("enviornment", "environment"),
      ("restaraunt", "restaurant"), ("goverment", "government"), ("amature", "amateur"),
      ("batchelor", "bachelor"), ("aquire", "acquire"), ("wellcome", "welcome"),
      ("vacume", "vacuum"), ("tounge", "tongue"), ("publically", "publicly"),
      ("truley", "truly"), ("leasure", "leisure"), ("monkies", "monkeys"),
      ("collegue", "colleague"), ("eigth", "eighth"), ("develope", "develop"),
      ("greatful", "grateful"), ("carefull", "careful"),
    ]

    for correctionType in [UITextAutocorrectionType.default, .yes] {
      for (typed, expected) in centeredTypos {
        XCTAssertEqual(
          try typedOutcome(typed, ending: " ", autocorrection: correctionType),
          expected + " ",
          "centered space failed for \(typed) with autocorrection=\(correctionType.rawValue)"
        )
      }
    }

    // Return & punctuation commits
    for ending in ["\n", ".", ",", "!", "?", ";", ":"] {
      XCTAssertEqual(
        try typedOutcome("recieve", ending: ending),
        "receive" + ending,
        "punctuation commit failed for \(ending)"
      )
      XCTAssertEqual(
        try typedOutcome("occassion", ending: ending),
        "occasion" + ending,
        "punctuation commit failed for occassion + \(ending)"
      )
    }

    // Interior doubled-letter omission via TypingDecoder (`helo -> hello`), while ALL-CAPS `HELO`
    // stays untouched.
    XCTAssertEqual(try typedOutcome("helo", ending: " ", before: "say "), "hello ")
    XCTAssertEqual(try typedOutcome("HELO", ending: " ", before: "say "), "HELO ")
  }

  func testCenteredContractionsAndStandaloneIPositiveMatrix() throws {
    let contractions: [(typed: String, expected: String)] = [
      ("dont", "don't"), ("cant", "can't"), ("wont", "won't"), ("im", "I'm"),
      ("ive", "I've"), ("youre", "you're"), ("thats", "that's"), ("didnt", "didn't"),
      ("isnt", "isn't"), ("wasnt", "wasn't"), ("couldnt", "couldn't"),
      ("wouldnt", "wouldn't"), ("shouldnt", "shouldn't"), ("hes", "he's"),
      ("shes", "she's"), ("theyre", "they're"), ("wheres", "where's"),
      ("whats", "what's"), ("whod", "who'd"), ("thered", "there'd"),
    ]
    for (typed, expected) in contractions {
      XCTAssertEqual(try typedOutcome(typed, ending: " "), expected + " ", typed)
    }
    XCTAssertEqual(try typedOutcome("i", ending: " ", before: "yes "), "I ")
    XCTAssertEqual(try typedOutcome("i", ending: ",", before: "yes "), "I,")
    XCTAssertEqual(try typedOutcome("i", ending: ".", before: "yes "), "I.")
  }

  // MARK: - 2. Scatter / Bounce-Tap Positive Matrix

  func testScatterAndBounceTapsFixOrdinarySlips() throws {
    // 1. Single-tap drift: `tge` with `g` tapped 0.3 * pitch toward `h` -> `the`
    do {
      let (engine, target, _) = try makeHarness(before: "in ")
      let g = try XCTUnwrap(engine.layout.key(.character("g"))).frame
      let h = try XCTUnwrap(engine.layout.key(.character("h"))).frame
      let dx = (h.midX - g.midX) * 0.3
      try tap(.character("t"), on: engine)
      try tap(.character("g"), on: engine, offset: CGPoint(x: dx, y: 0))
      try tap(.character("e"), on: engine)
      try tap(.space, on: engine)
      XCTAssertEqual(SmartPunctuation.plain(target.text), "in the ")
    }

    // 2. Transpositions with realistic scatter: `wrok`, `frined`, `langauge`, `cna`
    let scatteredTranspositions: [(before: String, typed: String, expected: String)] = [
      ("at ", "wrok", "work"),
      ("my ", "frined", "friend"),
      ("swift ", "langauge", "language"),
      ("we ", "cna", "can"),
    ]
    for (before, typed, expected) in scatteredTranspositions {
      let (engine, target, _) = try makeHarness(before: before)
      for (idx, ch) in typed.enumerated() {
        let sign: CGFloat = idx.isMultiple(of: 2) ? 1 : -1
        try tap(.character(String(ch)), on: engine, offset: CGPoint(x: sign * 4, y: -sign * 3))
      }
      try tap(.space, on: engine)
      XCTAssertEqual(SmartPunctuation.plain(target.text), before + expected + " ", typed)
    }

    // 3. Repeated-letter and non-listed bounce insertions
    for (before, typed, expected) in [
      ("say ", "helllo", "hello"),
      ("is ", "goood", "good"),
      ("see ", "thatt", "that"),
      ("it ", "reallly", "really"),
      ("please ", "stopp", "stop"),
    ] {
      XCTAssertEqual(try typedOutcome(typed, ending: " ", before: before), expected + " ", typed)
    }

    // 4. Non-listed physical edge-bounce tap: `staret` where `e` bounced 0.72 * pitch from `r`
    //    (still inside `e`, within <= 0.78 pitch of `r`, so `costs[e][r] <= 3.6`) -> `start`.
    do {
      let (engine, target, _) = try makeHarness(before: "we ")
      let r = try XCTUnwrap(engine.layout.key(.character("r"))).frame
      let e = try XCTUnwrap(engine.layout.key(.character("e"))).frame
      let keys = try XCTUnwrap(TypingDecoder.Keys(layout: engine.layout))
      let bounceX = (r.midX - e.midX) * 0.28
      try typeCentered("star", on: engine)
      try tap(.character("e"), on: engine, offset: CGPoint(x: bounceX, y: 0))
      try tap(.character("t"), on: engine)
      // Verify the bounce tap landed within 0.78 pitch of `r` while resolving to `e`.
      let bounceTap = CGPoint(x: e.midX + bounceX, y: e.midY)
      XCTAssertLessThanOrEqual(abs(bounceTap.x - r.midX) / keys.pitch.width, 0.78)
      try tap(.space, on: engine)
      XCTAssertEqual(SmartPunctuation.plain(target.text), "we start ")
    }

    // 5. Slice-indexed extraTapCosts invariance: a bounced letter in the first word of a
    //    missed-space run (`wertake`, `topfink`) must not leak into `range` (`2..<n`) of the
    //    second word via `costs[tap]` vs `costs[range.lowerBound + tap]`.
    do {
      let model = try XCTUnwrap(TypingDecoderModel.bundled)
      let decoder = TypingDecoder(model: model)
      let keys = try XCTUnwrap(TypingDecoder.Keys(layout: KeyboardLayout(width: 402)))

      func decideRun(_ word: String, shiftIndex: Int, toward targetChar: Character) throws
        -> TypingDecoder.Decision?
      {
        let chars = Array(word)
        var taps = try chars.map { try XCTUnwrap(keys.centres[$0]) }
        let from = taps[shiftIndex]
        let to = try XCTUnwrap(keys.centres[targetChar])
        taps[shiftIndex] = CGPoint(
          x: from.x + (to.x - from.x) * 0.45,
          y: from.y + (to.y - from.y) * 0.45
        )
        return decoder.decide(
          taps: taps, typed: word, previous: nil, literalIsValid: false, keys: keys)
      }

      let wertakeClean = decoder.decide(
        taps: try "wertake".map { try XCTUnwrap(keys.centres[$0]) },
        typed: "wertake", previous: nil, literalIsValid: false, keys: keys)
      let wertakeBounced = try decideRun("wertake", shiftIndex: 1, toward: "r")
      XCTAssertEqual(wertakeBounced, wertakeClean)

      let topfinkClean = decoder.decide(
        taps: try "topfink".map { try XCTUnwrap(keys.centres[$0]) },
        typed: "topfink", previous: nil, literalIsValid: false, keys: keys)
      let topfinkBounced = try decideRun("topfink", shiftIndex: 1, toward: "p")
      XCTAssertEqual(topfinkBounced, topfinkClean)
    }
  }

  // MARK: - 3. Long-Field Sliding-Window Echo Test

  @MainActor
  private final class SlidingWindowTextTarget: FixtureTextTarget {
    let windowLimit: Int
    var lagDropAfterWrite = 0
    var trimLeftOnLag = 0
    private var activeLagDrop = 0
    private var activeTrimLeft = 0

    init(text: String, windowLimit: Int) {
      self.windowLimit = windowLimit
      super.init(text: text)
    }

    override func insertText(_ inserted: String) {
      super.insertText(inserted)
      activeLagDrop = lagDropAfterWrite
      activeTrimLeft = trimLeftOnLag
      lagDropAfterWrite = 0
      trimLeftOnLag = 0
    }

    func clearSimulatedLag() {
      activeLagDrop = 0
      activeTrimLeft = 0
    }

    override var documentContextBeforeInput: String? {
      guard let full = super.documentContextBeforeInput else { return nil }
      let effective = activeLagDrop > 0 ? String(full.dropLast(activeLagDrop)) : full
      let limit = max(64, windowLimit - activeTrimLeft)
      if effective.count <= limit { return effective }
      return String(effective.suffix(limit))
    }
  }

  func testLongFieldSlidingWindowEchoPreservesTokenTapsAndSettlesShadow() throws {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    let longPrefix = String(repeating: "notes and updates from today ", count: 9)  // > 250 chars
    XCTAssertGreaterThan(longPrefix.count, 250)

    let target = SlidingWindowTextTarget(text: longPrefix, windowLimit: 240)
    target.autocapitalizationType = UITextAutocapitalizationType.none
    let autocorrect = AutocorrectEngine(checker: SystemTextChecker())
    autocorrect.contextModel = model
    autocorrect.decoder = TypingDecoder(model: model)
    let engine = TypingEngine(
      suggestionExecution: .immediate, target: target, autocorrect: autocorrect)
    engine.width = 402
    engine.letterOdds = model
    engine.clock = { [unowned self] in now }
    engine.configureForField()

    // Type `t` -> `g` (drifted toward `h`) -> `e`, firing delayed host `textDidChange` echoes,
    // including a 1-char lag + left-window trim and duplicate caught-up notifications.
    let g = try XCTUnwrap(engine.layout.key(.character("g"))).frame
    let h = try XCTUnwrap(engine.layout.key(.character("h"))).frame
    let gOffset = CGPoint(x: (h.midX - g.midX) * 0.3, y: 0)

    // Step 1: `t` with 1-char lag + 1-char left window trim (keeping 239 >= 240 - 2), then
    // caught-up + duplicate echo.
    target.lagDropAfterWrite = 1
    target.trimLeftOnLag = 1
    try tap(.character("t"), on: engine)
    XCTAssertTrue(engine.hostIsBehind)
    XCTAssertTrue(engine.isOwnEditEcho)
    engine.textDidChange()
    XCTAssertEqual(engine.autocorrect.decoderTaps?.count, 1, "lag + trim must keep tokenTaps")

    target.clearSimulatedLag()
    XCTAssertFalse(engine.hostIsBehind)
    XCTAssertTrue(engine.isOwnEditEcho)
    engine.textDidChange()
    XCTAssertEqual(engine.hostShadow?.sawExpected, true)
    // Duplicate UIKit echo after settle must also stay recognized.
    XCTAssertTrue(engine.isOwnEditEcho)
    engine.textDidChange()
    XCTAssertEqual(engine.autocorrect.decoderTaps?.count, 1)

    // Step 2: drifted `g` and centered `e`, with caught-up trimmed echoes.
    try tap(.character("g"), on: engine, offset: gOffset)
    engine.textDidChange()
    XCTAssertEqual(engine.hostShadow?.sawExpected, true)
    XCTAssertEqual(engine.autocorrect.decoderTaps?.count, 2)

    try tap(.character("e"), on: engine)
    engine.textDidChange()
    XCTAssertEqual(engine.autocorrect.decoderTaps?.count, 3)

    // Step 3: Space must still see `decoderTaps` and fix `tge ` -> `the `!
    try tap(.space, on: engine)
    XCTAssertEqual(SmartPunctuation.plain(target.text), longPrefix + "the ")

    // Step 4: Genuine beginning-of-field deletion (`"draft "` deleted from `"draft draft ..."`)
    // shrinks the reported prefix beyond the window-slide tolerance and MUST clear `tokenTaps`.
    let draftPrefix = String(repeating: "draft ", count: 35)  // 210 chars >= 180
    let draftTarget = FixtureTextTarget(text: draftPrefix)
    draftTarget.autocapitalizationType = UITextAutocapitalizationType.none
    let draftAutocorrect = AutocorrectEngine(checker: SystemTextChecker())
    draftAutocorrect.contextModel = model
    draftAutocorrect.decoder = TypingDecoder(model: model)
    let draftEngine = TypingEngine(
      suggestionExecution: .immediate, target: draftTarget, autocorrect: draftAutocorrect)
    draftEngine.width = 402
    draftEngine.letterOdds = model
    draftEngine.clock = { [unowned self] in now }
    draftEngine.configureForField()

    try tap(.character("t"), on: draftEngine)
    try tap(.character("g"), on: draftEngine, offset: gOffset)
    XCTAssertEqual(draftEngine.autocorrect.decoderTaps?.count, 2)

    // External deletion removes leading `"draft "` (6 chars), leaving a suffix of `expected`.
    let remaining = String(draftTarget.text.dropFirst("draft ".count))
    draftTarget.empty()
    draftTarget.insertText(remaining)
    XCTAssertFalse(draftEngine.isOwnEditEcho)
    draftEngine.textDidChange()
    XCTAssertNil(
      draftEngine.autocorrect.decoderTaps,
      "genuine beginning-of-field deletion must clear tokenTaps")
  }

  // MARK: - 4. Negative Controls & #185/#190 Guards

  func testNegativeControlsAndExistingProtectionsStayIntact() throws {
    // 1. #190 centered identifiers, names, slang, and half-typed words
    for (before, word, expected) in [
      ("build with ", "cmake", "cmake"), ("ask ", "fadil", "fadil"), ("hi ", "Lok", "Lok"),
      ("ask ", "siri", "Siri"), ("ask ", "Siri", "Siri"),
      ("meet ", "mila", "Mila"), ("meet ", "Mila", "Mila"),
      ("play ", "sonos", "Sonos"), ("play ", "Sonos", "Sonos"),
      ("listening to ", "Weeknd", "Weeknd"),
      ("that is ", "highkey", "highkey"), ("see you ", "tomor", "tomor"),
      ("at the ", "libr", "libr"), ("go ", "anywh", "anywh"),
      ("at that ", "restau", "restau"), ("lunch with ", "linh", "linh"),
      ("hello to ", "duc", "duc"), ("so ", "adorbs", "adorbs"),
      ("open ", "trello", "trello"), ("use ", "zapier", "zapier"),
      ("with ", "haruto", "haruto"), ("stop ", "drivi", "drivi"),
      ("run ", "kubectl", "kubectl"),
    ] {
      XCTAssertEqual(
        try typedOutcome(word, ending: " ", before: before), expected + " ",
        "expected \(word) -> \(expected)"
      )
    }

    // 2. Centered title-case & punctuation boundaries (AutocorrectEngineTests:685, 694, 697, 648)
    XCTAssertEqual(try typedOutcome("Independant", ending: " ", before: ""), "Independant ")
    XCTAssertEqual(try typedOutcome("Independant", ending: " ", before: "see "), "Independant ")
    XCTAssertEqual(try typedOutcome("independant", ending: " ", before: "ok,"), "independant ")
    XCTAssertEqual(try typedOutcome("alot", ending: "/", before: "say "), "alot/")

    // 3. ALL-CAPS acronyms and Title-Case/ALL-CAPS proper nouns stay untouched
    //    (while DONT -> DON'T, TEH -> THE, and lowercase wellcome/batchelor fix).
    for acronym in [
      "CNA", "LSAT", "API", "HELO", "WHOD", "HOWD", "TIHS", "KEPP", "WELLCOME", "BATCHELOR",
    ] {
      XCTAssertEqual(try typedOutcome(acronym, ending: " ", before: "use "), acronym + " ", acronym)
    }
    XCTAssertEqual(try typedOutcome("Wellcome", ending: " ", before: ""), "Wellcome ")
    XCTAssertEqual(try typedOutcome("Batchelor", ending: " ", before: "Ask "), "Batchelor ")
    XCTAssertEqual(try typedOutcome("wellcome", ending: " ", before: "you are "), "welcome ")
    XCTAssertEqual(try typedOutcome("batchelor", ending: " ", before: "a "), "bachelor ")
    XCTAssertEqual(try typedOutcome("DONT", ending: " ", before: ""), "DON'T ")
    XCTAssertEqual(try typedOutcome("TEH", ending: " ", before: ""), "THE ")

    // 3b. Centered 4-letter trailing-repeat slang keeps full shortDoubt (`heyy`, `byee`, `broo`,
    //     `nahh`, `yooo` stay literal; `yess` keeps full 9.0-nat `short` + 1.2 far-reading
    //     excess = 10.2 nats per #190 baseline).
    for slang in ["heyy", "byee", "broo", "nahh", "yooo"] {
      XCTAssertEqual(try typedOutcome(slang, ending: " ", before: "say "), slang + " ", slang)
    }
    do {
      let model = try XCTUnwrap(TypingDecoderModel.bundled)
      let decoder = TypingDecoder(model: model)
      let keys = try XCTUnwrap(TypingDecoder.Keys(layout: KeyboardLayout(width: 402)))
      let taps = try "yess".map { try XCTUnwrap(keys.centres[$0]) }
      let decision = try XCTUnwrap(
        decoder.decide(taps: taps, typed: "yess", previous: nil, literalIsValid: false, keys: keys)
      )
      let yesReading = try XCTUnwrap(decision.readings.first { $0.text == "yes" })
      XCTAssertEqual(yesReading.doubt, 10.2, accuracy: 0.01)
    }

    // 4. #185 AutocorrectEngine.misspelled boundary controls (MisspellingTests:44, 47, 50)
    //    vs Space-commit deterministic entry in unambiguousFixes (`lisence` -> `license`).
    XCTAssertNil(AutocorrectEngine.misspelled("buisy", among: [("busy", 13)]))
    XCTAssertNil(AutocorrectEngine.misspelled("dunkin", among: [("duncan", 11)]))
    XCTAssertNil(AutocorrectEngine.misspelled("lisence", among: [("license", 15)]))
    XCTAssertEqual(AutocorrectEngine.unambiguousFixes["lisence"], "license")

    // 5. Ambiguous valid words
    XCTAssertEqual(try typedOutcome("ill", ending: " ", before: "I feel "), "ill ")
    XCTAssertEqual(try typedOutcome("id", ending: " ", before: "the "), "id ")
    XCTAssertEqual(try typedOutcome("were", ending: " ", before: "they "), "were ")
    XCTAssertEqual(try typedOutcome("going", ending: " ", before: "they were "), "going ")
    XCTAssertEqual(try typedOutcome("lets", ending: " ", before: "he "), "lets ")
    XCTAssertEqual(try typedOutcome("form", ending: " ", before: "the "), "form ")
    XCTAssertEqual(try typedOutcome("from", ending: " ", before: "sent "), "from ")
    XCTAssertEqual(try typedOutcome("bday", ending: " ", before: "happy "), "bday ")
    XCTAssertEqual(try typedOutcome("well", ending: " ", before: ""), "well ")

    // 6. CustomDictionaryStore ownWords protect custom terms even if listed in unambiguousFixes
    do {
      let (engine, target, autocorrect) = try makeHarness(before: "say ")
      autocorrect.setVocabulary(["helpo", "Saurabh"])
      try typeCentered("helpo ", on: engine)
      XCTAssertEqual(SmartPunctuation.plain(target.text), "say helpo ")
    }

    // 7. Structural tokens stay literal
    for structural in ["@hte", "https://example.com/hte", "snake_hte"] {
      let (_, _, autocorrect) = try makeHarness()
      XCTAssertNil(
        autocorrect.replacementOnSpace(
          beforeInput: structural, field: .text, autocorrectionType: .default),
        structural
      )
    }

    // 8. Disabled field traits never autocorrect
    XCTAssertEqual(try typedOutcome("teh", ending: " ", autocorrection: .no), "teh ")
    do {
      let (engine, target, _) = try makeHarness(keyboardType: .emailAddress)
      try typeCentered("teh ", on: engine)
      XCTAssertEqual(SmartPunctuation.plain(target.text), "teh ")
    }
    do {
      let (engine, target, _) = try makeHarness(keyboardType: .URL)
      try typeCentered("teh ", on: engine)
      XCTAssertEqual(SmartPunctuation.plain(target.text), "teh ")
    }
    do {
      let (engine, target, _) = try makeHarness(isSecure: true)
      try typeCentered("teh ", on: engine)
      XCTAssertEqual(SmartPunctuation.plain(target.text), "teh ")
    }

    // 9. Backspace revert + retype suppression
    do {
      let (engine, target, _) = try makeHarness(before: "we ")
      try typeCentered("occassion ", on: engine)
      XCTAssertEqual(SmartPunctuation.plain(target.text), "we occasion ")
      for _ in 0..<24 where SmartPunctuation.plain(target.text) != "we " {
        try tap(.delete, on: engine)
      }
      XCTAssertEqual(SmartPunctuation.plain(target.text), "we ")
      try typeCentered("occassion ", on: engine)
      XCTAssertEqual(SmartPunctuation.plain(target.text), "we occassion ")
    }
  }

  // MARK: - 5. Wave 2 Everyday Contractions, Possessives, Splits, Spelling & Strip UX

  func testWave2EverydayContractionsAndIndefinitePossessives() throws {
    for (typed, expected) in [
      ("hed", "he'd"), ("itd", "it'd"), ("thereve", "there've"), ("thatve", "that've"),
      ("whatve", "what've"), ("whereve", "where've"), ("howve", "how've"),
      ("whatre", "what're"), ("therere", "there're"), ("wherere", "where're"),
      ("didint", "didn't"), ("dindt", "didn't"), ("doesent", "doesn't"),
      ("couldent", "couldn't"), ("shouldent", "shouldn't"), ("wouldent", "wouldn't"),
      ("wasent", "wasn't"), ("isent", "isn't"), ("havnt", "haven't"), ("hasent", "hasn't"),
      ("hadent", "hadn't"), ("woudlnt", "wouldn't"), ("coudlnt", "couldn't"),
      ("shoudlnt", "shouldn't"), ("theyr", "they're"),
      ("everybodys", "everybody's"), ("nobodys", "nobody's"),
      ("somebodys", "somebody's"), ("anybodys", "anybody's"), ("everythings", "everything's"),
      ("everyones", "everyone's"), ("someones", "someone's"), ("anyones", "anyone's"),
    ] {
      XCTAssertEqual(try typedOutcome(typed, ending: " ", before: "so "), expected + " ", typed)
    }

    // ALL-CAPS acronyms stay untouched for protected contraction keys.
    for acronym in ["HED", "ITD", "ALOT"] {
      XCTAssertEqual(try typedOutcome(acronym, ending: " ", before: "use "), acronym + " ", acronym)
    }

    // Context-sensitive contractions with conversational openers and modern verbs.
    for (phrase, expected) in [
      ("ok ill call ", "ok I'll call "),
      ("hey ill text ", "hey I'll text "),
      ("sorry ill be ", "sorry I'll be "),
      ("yeah ill check ", "yeah I'll check "),
      ("btw ill bring ", "btw I'll bring "),
      ("ok well see ", "ok we'll see "),
      ("id look ", "I'd look "),
      ("id text ", "I'd text "),
      ("id figure ", "I'd figure "),
      ("id pick ", "I'd pick "),
      ("id watch ", "I'd watch "),
      ("were supposed to ", "we're supposed to "),
      ("were headed to ", "we're headed to "),
      ("were headed out ", "we're headed out "),
      ("were able to ", "we're able to "),
      ("were glad to ", "we're glad to "),
      ("were thrilled to ", "we're thrilled to "),
      ("were interested in ", "we're interested in "),
      ("were available to ", "we're available to "),
      ("were available for ", "we're available for "),
      ("were available now ", "we're available now "),
      ("were concerned about ", "we're concerned about "),
      ("were prepared to ", "we're prepared to "),
      ("were satisfied with ", "we're satisfied with "),
      ("were eligible for ", "we're eligible for "),
      ("were qualified to ", "we're qualified to "),
      ("were involved in ", "we're involved in "),
      ("were affected by ", "we're affected by "),
      ("were worried about ", "we're worried about "),
      ("were tired of ", "we're tired of "),
      ("Were going to the store", "We're going to the store"),
      ("Were ready to leave", "We're ready to leave"),
      ("Were always here ", "We're always here "),
      ("Were sure ", "We're sure "),
      ("Were available.", "We're available."),
      ("Were available!", "We're available!"),
      ("Were interested.", "We're interested."),
      ("Were concerned.", "We're concerned."),
    ] {
      let (engine, target, _) = try makeHarness(before: "")
      try typeCentered(phrase, on: engine)
      XCTAssertEqual(SmartPunctuation.plain(target.text), expected, phrase)
    }

    // Negative controls for context-sensitive contractions must never flip.
    for untouched in [
      "the id check ", "an id card ", "feel ill today ", "ok ill health ", "ok well done ",
      "they were going ", "were you there ", "were all the doors ",
      "Were tired drivers pulled over?", "So were worried parents notified?",
      "Were supposed experts consulted?",
      "Were available?",
      "Were interested buyers waiting?", "Were available spots taken?",
      "So were interested buyers waiting?", "And were available spots taken?",
      "Were concerned parents notified?", "Were prepared meals delivered?",
      "Were satisfied customers surveyed?", "Were eligible voters registered?",
      "Were qualified candidates interviewed?", "Were present members counted?",
      "Were involved parties notified?", "Were affected users notified?",
    ] {
      let (engine, target, _) = try makeHarness(before: "")
      try typeCentered(untouched, on: engine)
      XCTAssertEqual(SmartPunctuation.plain(target.text), untouched, untouched)
    }
  }

  func testWave2LowercaseCustomPossessivesAndPronounStripParity() throws {
    // Candidate bar highlights `I'm` / `I'll` / `I've` / `I'd` as auto-replace while typing,
    // and tapping keepLiteral suppresses it for the session.
    for (typed, expected) in [("i'm", "I'm"), ("i'll", "I'll"), ("i've", "I've"), ("i'd", "I'd")] {
      let (engine, target, _) = try makeHarness(before: "so ")
      try typeCentered(typed, on: engine)
      let primary = try XCTUnwrap(
        engine.suggestions.first { $0.willAutoReplace && $0.replacement == expected },
        "expected highlighted \(expected) in \(engine.suggestions)"
      )
      XCTAssertEqual(primary.kind, .primary(autoReplace: true))
      let literal = try XCTUnwrap(engine.suggestions.first { $0.kind == .keepLiteral })
      engine.acceptSuggestion(literal)
      XCTAssertEqual(SmartPunctuation.plain(target.text), "so \(typed) ")
      try typeCentered("\(typed) ", on: engine)
      XCTAssertEqual(SmartPunctuation.plain(target.text), "so \(typed) \(typed) ")
    }

    // Lowercase custom-name plural (`saurabhs`) must stay literal on Space so
    // `"there are two saurabhs on the team"` is preserved, while offering `"Saurabh's"`
    // as a tap-only strip suggestion. Title-Case `"Saurabhs"` still auto-replaces.
    let (negEngine, negTarget, negAc) = try makeHarness(before: "")
    negAc.setVocabulary(["Saurabh", "Bell"])
    try typeCentered("there are two saurabhs on the team ", on: negEngine)
    XCTAssertEqual(
      SmartPunctuation.plain(negTarget.text), "there are two saurabhs on the team ")

    let (tapEngine, tapTarget, tapAc) = try makeHarness(before: "ask ")
    tapAc.setVocabulary(["Saurabh", "Bell"])
    try typeCentered("saurabhs", on: tapEngine)
    let tapOnly = try XCTUnwrap(
      tapEngine.suggestions.first { $0.replacement == "Saurabh's" },
      "expected tap-only Saurabh's in \(tapEngine.suggestions)"
    )
    XCTAssertFalse(tapOnly.willAutoReplace)
    tapEngine.acceptSuggestion(tapOnly)
    XCTAssertEqual(SmartPunctuation.plain(tapTarget.text), "ask Saurabh's ")

    let (engine, target, ac) = try makeHarness(before: "ask ")
    ac.setVocabulary(["Saurabh", "Bell"])
    try typeCentered("Saurabhs ", on: engine)
    XCTAssertEqual(SmartPunctuation.plain(target.text), "ask Saurabh's ")
    try typeCentered("bells ", on: engine)
    XCTAssertEqual(SmartPunctuation.plain(target.text), "ask Saurabh's bells ")
  }

  func testWave2SplitWordsClassSpellingFixesAndNoTapFallback() throws {
    for (typed, expected) in [
      ("alot", "a lot"), ("upto", "up to"), ("thankyou", "thank you"), ("incase", "in case"),
      ("aswell", "as well"), ("infact", "in fact"), ("atleast", "at least"), ("abit", "a bit"),
      ("noone", "no one"), ("eachother", "each other"), ("nevermind", "never mind"),
      ("afterall", "after all"), ("eventhough", "even though"), ("inspite", "in spite"),
      ("sothat", "so that"), ("ofcourse", "of course"), ("rightnow", "right now"),
      ("allright", "all right"), ("goodmorning", "good morning"), ("bytheway", "by the way"),
      ("forsure", "for sure"), ("holdon", "hold on"), ("comeon", "come on"), ("letme", "let me"),
      ("highschool", "high school"), ("icecream", "ice cream"),
    ] {
      XCTAssertEqual(try typedOutcome(typed, ending: " ", before: "just "), expected + " ", typed)
    }

    // Title-Case / ALL-CAPS brand & surname guards for split entries.
    for literal in ["Incase", "INCASE", "Noone", "NOONE", "Nevermind", "NEVERMIND"] {
      XCTAssertEqual(try typedOutcome(literal, ending: " ", before: "see "), literal + " ", literal)
    }

    // Everyday 4-12 char typos including `-ally` adverbs, `definatly`, `soory`, `promiss`, and
    // class-level 8+ char 1-omission/1-insertion `spellingFix` cases.
    for (typed, expected) in [
      ("becasue", "because"), ("pepole", "people"), ("freind", "friend"), ("beleive", "believe"),
      ("adress", "address"), ("agian", "again"), ("statoin", "station"), ("realy", "really"),
      ("arguement", "argument"), ("begining", "beginning"),
      ("suprised", "surprised"), ("equiptment", "equipment"), ("particuarly", "particularly"),
      ("imediately", "immediately"), ("unfortunatly", "unfortunately"),
      ("unecessary", "unnecessary"),
      ("disapear", "disappear"), ("disapoint", "disappoint"), ("embarassing", "embarrassing"),
      ("occassionally", "occasionally"), ("mispelled", "misspelled"), ("usefull", "useful"),
      ("usualy", "usually"), ("somtimes", "sometimes"), ("strenght", "strength"),
      ("definatly", "definitely"), ("originaly", "originally"), ("generaly", "generally"),
      ("personaly", "personally"), ("promiss", "promise"), ("soory", "sorry"),
      ("definitly", "definitely"), ("basicaly", "basically"), ("actualy", "actually"),
      ("literaly", "literally"), ("finaly", "finally"), ("normaly", "normally"),
      ("probabaly", "probably"), ("probaly", "probably"), ("somthing", "something"),
      ("wnat", "want"), ("plese", "please"), ("runing", "running"),
    ] {
      XCTAssertEqual(try typedOutcome(typed, ending: " ", before: "the "), expected + " ", typed)
    }

    // 8+ letter half-typed prefix stays untouched in `spellingFix` via `!hasPrefix`
    // (`recommen` -> `recommend`).
    let (_, _, prefixAc) = try makeHarness(before: "would ")
    prefixAc.beforeInput = "would recommen"
    XCTAssertNil(prefixAc.spellingFix(for: "recommen"))

    // Without `decoderTaps` (e.g., after cursor tap), unambiguous split/typo fixes still resolve
    // instead of falling back to `alot -> alto`, `aswell -> swell`, `infact -> intact`.
    let (_, _, ac) = try makeHarness()
    for (typed, expected) in [
      ("alot", "a lot"), ("thankyou", "thank you"), ("incase", "in case"),
      ("aswell", "as well"), ("infact", "in fact"), ("atleast", "at least"),
      ("becasue", "because"), ("pepole", "people"), ("freind", "friend"),
      ("suprised", "surprised"), ("equiptment", "equipment"), ("particuarly", "particularly"),
      ("soory", "sorry"),
    ] {
      XCTAssertEqual(
        ac.replacementOnSpace(
          beforeInput: "just " + typed, field: .text, autocorrectionType: .default)?.replacement,
        expected,
        "no-taps fallback for \(typed)"
      )
    }
  }

  func testWave2SwipeContractionsAndSplitRevertSuppression() throws {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    let keys = try XCTUnwrap(TypingDecoder.Keys(layout: KeyboardLayout(width: 402)))
    var swipe = SwipeDecoder(model: model)
    var extra = SwipeDecoder.ExtraWords()
    extra.add(
      AutocorrectEngine.englishContractions, cost: { SwipeDecoder.costOfContraction($0) },
      model: model, contractions: true
    )
    swipe.extraWords = extra

    for (pathWord, expected) in [
      ("hed", "he'd"), ("theyre", "they're"), ("weve", "we've"), ("couldnt", "couldn't"),
      ("shouldnt", "shouldn't"), ("wouldnt", "wouldn't"),
    ] {
      let pts = SwipePath.through(pathWord, keys: keys)
      let got = swipe.decode(pts, keys: keys).first?.text
      XCTAssertEqual(got, expected, "swipe '\(pathWord)'")
    }

    // Backspace revert on split fix (`alot` -> `a lot`) and retroactive `ok ill call`.
    let (engine, target, _) = try makeHarness(before: "thanks ")
    try typeCentered("alot ", on: engine)
    XCTAssertEqual(SmartPunctuation.plain(target.text), "thanks a lot ")
    try tap(.delete, on: engine)
    let revert = try XCTUnwrap(engine.suggestions.first { $0.kind == .revert })
    engine.acceptSuggestion(revert)
    XCTAssertEqual(SmartPunctuation.plain(target.text), "thanks alot")
    try typeCentered(" alot ", on: engine)
    XCTAssertEqual(SmartPunctuation.plain(target.text), "thanks alot alot ")

    let (ctxEngine, ctxTarget, _) = try makeHarness(before: "")
    try typeCentered("ok ill call ", on: ctxEngine)
    XCTAssertEqual(SmartPunctuation.plain(ctxTarget.text), "ok I'll call ")
    try tap(.delete, on: ctxEngine)
    XCTAssertEqual(SmartPunctuation.plain(ctxTarget.text), "ok ill call ")
  }

  // MARK: - 6. Wave 3 Everyday Parity, Disambiguation, No-Taps Fallback & Long-Field Undo

  func testWave3ContextContractionsAndConversationalDisambiguation() throws {
    let phrases: [(phrase: String, expected: String)] = [
      // lets -> let's after sentence-leading conversational openers, conjunctions, and sentence
      // start
      ("ok lets go ", "ok let's go "),
      ("hey lets eat ", "hey let's eat "),
      ("yeah lets meet ", "yeah let's meet "),
      ("wait lets check ", "wait let's check "),
      ("sure lets do ", "sure let's do "),
      ("sorry lets go ", "sorry let's go "),
      ("then lets see ", "then let's see "),
      ("ok lets ask ", "ok let's ask "),
      ("ok lets email ", "ok let's email "),
      ("ok lets text ", "ok let's text "),
      ("ok lets dm ", "ok let's dm "),
      ("so lets go ", "so let's go "),
      ("and lets see ", "and let's see "),
      ("lets grab ", "let's grab "),
      ("ok lets go\n", "ok let's go\n"),
      ("ok lets go.", "ok let's go."),
      ("ok lets go!", "ok let's go!"),
      ("ok lets go,", "ok let's go,"),
      ("ok lets go?", "ok let's go?"),
      // shell / hell / well with modern chat verbs & openers
      ("shell text you ", "she'll text you "),
      ("hell text me ", "he'll text me "),
      ("well text you ", "we'll text you "),
      ("ok well text you ", "ok we'll text you "),
      ("ok hell be there ", "ok he'll be there "),
      ("yeah shell call you ", "yeah she'll call you "),
      ("hey hell get it ", "hey he'll get it "),
      ("sorry shell be late ", "sorry she'll be late "),
      // shed -> she'd valid opensClause / looseClauseOpeners cases
      ("because shed love to ", "because she'd love to "),
      ("so shed call ", "so she'd call "),
      ("she said shed call ", "she said she'd call "),
      ("shed rather stay ", "she'd rather stay "),
      // were -> we're stance openers ("sorry"/"maybe") vs clause openers ("because")
      ("Sorry were closed today", "Sorry we're closed today"),
      ("Sorry were running late", "Sorry we're running late"),
      ("Sorry were all set ", "Sorry we're all set "),
      ("Because were all going", "Because we're all going"),
      // id -> I'd expanded followers
      ("yeah id always go ", "yeah I'd always go "),
      ("so id still try ", "so I'd still try "),
      ("id buy it ", "I'd buy it "),
      ("id email you ", "I'd email you "),
      ("yeah id email you ", "yeah I'd email you "),
      ("id book it ", "I'd book it "),
      ("id honestly wait ", "I'd honestly wait "),
    ]

    for correctionType in [UITextAutocorrectionType.default, .yes] {
      for (phrase, expected) in phrases {
        let (engine, target, _) = try makeHarness(before: "", autocorrection: correctionType)
        try typeCentered(phrase, on: engine)
        XCTAssertEqual(
          SmartPunctuation.plain(target.text), expected,
          "failed '\(phrase)' with autocorrection=\(correctionType.rawValue)")
      }
    }

    let newContractionsAndTypos: [(typed: String, expected: String)] = [
      ("whyd", "why'd"), ("whyll", "why'll"), ("whyve", "why've"), ("whyre", "why're"),
      ("howre", "how're"), ("whenre", "when're"), ("shant", "shan't"),
      ("arnt", "aren't"), ("wernt", "weren't"), ("dnot", "don't"), ("domt", "don't"),
      ("camt", "can't"), ("yorue", "you're"), ("yrou", "you're"),
      ("therye", "they're"), ("tehyre", "they're"), ("thyer", "they're"),
      ("thast", "that's"), ("tahts", "that's"), ("wahts", "what's"),
      ("whast", "what's"), ("tehres", "there's"),
    ]
    for correctionType in [UITextAutocorrectionType.default, .yes] {
      for (typed, expected) in newContractionsAndTypos {
        for ending in [" ", "\n"] {
          XCTAssertEqual(
            try typedOutcome(
              typed, ending: ending, before: "so ", autocorrection: correctionType),
            expected + ending,
            "\(typed) with ending \(ending.debugDescription)"
          )
        }
      }
    }
  }

  func testWave3HijackFixesInflectionsDaysMonthsAndNoTapFallback() throws {
    let hijackAndInflections: [(typed: String, expected: String)] = [
      ("peice", "piece"), ("peices", "pieces"), ("theif", "thief"), ("colleage", "colleague"),
      ("importent", "important"), ("restraunt", "restaurant"), ("adresses", "addresses"),
      ("acount", "account"), ("commitee", "committee"), ("harrass", "harass"),
      ("hiting", "hitting"), ("cuting", "cutting"), ("shoping", "shopping"),
      ("writen", "written"), ("hiden", "hidden"),
      ("enviroment", "environment"), ("govenment", "government"), ("recieved", "received"),
      ("beleived", "believed"), ("acheive", "achieve"), ("seperated", "separated"),
      ("definetly", "definitely"), ("tommorrow", "tomorrow"), ("yestrday", "yesterday"),
      ("becouse", "because"), ("freinds", "friends"),
      ("febuary", "February"), ("wendsday", "Wednesday"), ("thrusday", "Thursday"),
      ("saterday", "Saturday"),
    ]
    for correctionType in [UITextAutocorrectionType.default, .yes] {
      for (typed, expected) in hijackAndInflections {
        XCTAssertEqual(
          try typedOutcome(typed, ending: " ", before: "the ", autocorrection: correctionType),
          expected + " ",
          "\(typed) with autocorrection=\(correctionType.rawValue)"
        )
      }
    }

    // Return / Send commit on Wave 3 fixes, plus lowercase "nad" -> "and"
    XCTAssertEqual(try typedOutcome("arnt", ending: "\n", before: "we "), "aren't\n")
    XCTAssertEqual(try typedOutcome("peice", ending: "\n", before: "one "), "piece\n")
    XCTAssertEqual(try typedOutcome("nad", ending: " ", before: "you "), "and ")

    // `no-taps` fallback parity (decoderTaps == nil, including non-adjacent 1-edit <= 1.35)
    let (_, _, ac) = try makeHarness()
    for (typed, expected) in [
      ("upto", "up to"), ("ofcourse", "of course"), ("bytheway", "by the way"),
      ("rightnow", "right now"), ("allright", "all right"), ("goodmorning", "good morning"),
      ("wrok", "work"), ("cna", "can"), ("becasue", "because"),
      ("peice", "piece"), ("theif", "thief"), ("importent", "important"),
      ("restraunt", "restaurant"),
      ("independant", "independent"), ("irrelivant", "irrelevant"),
      ("persistant", "persistent"), ("apparantly", "apparently"),
    ] {
      XCTAssertEqual(
        ac.replacementOnSpace(
          beforeInput: "just " + typed, field: .text, autocorrectionType: .default)?.replacement,
        expected,
        "no-taps fallback failed for \(typed)"
      )
    }
  }

  func testWave3LongFieldSlidingWindowUndoSmartQuoteSuppressionAndReturnCommit() throws {
    // 1. > 220-char sliding-window immediate (< 0.5s) Backspace undo without waiting for
    //    textDidChange(), while left window slides by 1 char.
    let model = try XCTUnwrap(TypingDecoderModel.bundled)
    let longPrefix = String(repeating: "notes and updates from today ", count: 9)  // > 250 chars
    XCTAssertGreaterThan(longPrefix.count, 220)
    let target = SlidingWindowTextTarget(text: longPrefix, windowLimit: 240)
    target.autocapitalizationType = UITextAutocapitalizationType.none
    target.documentIdentifier = UUID()
    let autocorrect = AutocorrectEngine(checker: SystemTextChecker())
    autocorrect.contextModel = model
    autocorrect.decoder = TypingDecoder(model: model)
    let engine = TypingEngine(
      suggestionExecution: .immediate, target: target, autocorrect: autocorrect)
    engine.width = 402
    engine.letterOdds = model
    engine.clock = { [unowned self] in now }
    engine.configureForField()

    try typeCentered("well see", on: engine)
    target.trimLeftOnLag = 1
    let startAtSpace = now
    try tap(.space, on: engine)
    XCTAssertEqual(SmartPunctuation.plain(target.text), longPrefix + "we'll see ")

    // Tap Backspace immediately (< 0.5s, without calling textDidChange())
    XCTAssertLessThan(now - startAtSpace, 0.5)
    try tap(.delete, on: engine)
    XCTAssertEqual(SmartPunctuation.plain(target.text), longPrefix + "well see ")

    // Reapply chip also works in the sliding-window field without waiting for textDidChange()
    let reapply = try XCTUnwrap(
      engine.suggestions.first { $0.kind == .secondary && $0.replacement == "we'll see" })
    engine.acceptSuggestion(reapply)
    XCTAssertEqual(SmartPunctuation.plain(target.text), longPrefix + "we'll see ")

    // 2. Smart quotes ON + curly-apostrophe `i'm` kept literal stays suppressed on retype
    let (sqEngine, sqTarget, _) = try makeHarness(before: "so ")
    sqTarget.smartQuotesType = .yes
    sqEngine.configureForField()
    try typeCentered("i'm", on: sqEngine)
    let literal = try XCTUnwrap(sqEngine.suggestions.first { $0.kind == .keepLiteral })
    sqEngine.acceptSuggestion(literal)
    XCTAssertEqual(sqTarget.text, "so i\u{2019}m ")
    try typeCentered("i'm ", on: sqEngine)
    XCTAssertEqual(sqTarget.text, "so i\u{2019}m i\u{2019}m ")
  }

  func testWave3NegativeControlsAndNonRegressionInvariants() throws {
    let untouchedPhrases: [String] = [
      // Intentional "lets" verb/plural contexts (including mid-sentence subjects/clauses)
      "he lets me ", "she lets us ", "it lets you ", "that lets them ",
      "this lets anyone ", "he never lets go ", "the system lets users ",
      "She smiles and lets go.", "nobody ever lets go ", "everyone just lets go ",
      // Intentional "hell" / "shell" / "shed" / "wed" / "ill" / "id" / "well" contexts
      "till hell freezes ", "hell no ", "hell yeah ", "the hell is ",
      "shell script ", "the shell is ", "the shed needs ", "she shed a tear ",
      "dogs that shed like crazy ", "the people you told me were coming ",
      "I think that shed already has a lock.", "There is no shed left in stock.",
      "The dogs you told me shed like crazy are up for adoption.",
      "Then were over 100 people evacuated?",
      "Sorry were all the bags packed?",
      "Maybe were most people gone?",
      "feel ill today ", "the id check ", "an id card ",
      "ok well done ", "well done ",
    ]
    for correctionType in [UITextAutocorrectionType.default, .yes] {
      for phrase in untouchedPhrases {
        let (engine, target, _) = try makeHarness(before: "", autocorrection: correctionType)
        try typeCentered(phrase, on: engine)
        XCTAssertEqual(
          SmartPunctuation.plain(target.text), phrase,
          "false flip on '\(phrase)' with autocorrection=\(correctionType.rawValue)")
      }
    }

    // Real words & capitalization behavior that keep the target word literal
    XCTAssertEqual(try typedOutcome("june", ending: " ", before: "they wed "), "June ")
    let (wedEngine, wedTarget, _) = try makeHarness(before: "")
    try typeCentered("they wed in june ", on: wedEngine)
    XCTAssertEqual(SmartPunctuation.plain(wedTarget.text), "they wed in June ")

    // Real words, surname title-case guards, and ALL-CAPS acronyms never overridden
    for untouchedWord in [
      "colleagues", "goodnight", "whore", "cal", "tel", "ned", "stoped", "goodby",
      "Hiden", "Suden", "Litle", "Folow", "Nad",
      "CNA", "NAD", "ARNT", "DNOT", "DOMT", "CAMT", "SHANT", "NMAE", "NOEW", "SOEM", "SAEM",
      "OPNE",
    ] {
      XCTAssertEqual(
        try typedOutcome(untouchedWord, ending: " ", before: "see "),
        untouchedWord + " ",
        untouchedWord
      )
    }

    // #185 / #190 / slash boundaries preserved
    XCTAssertEqual(try typedOutcome("definitly", ending: "/", before: "say "), "definitly/")
    XCTAssertEqual(try typedOutcome("alot", ending: "/", before: "say "), "alot/")
    XCTAssertEqual(try typedOutcome("Independant", ending: " ", before: ""), "Independant ")
    XCTAssertNil(AutocorrectEngine.misspelled("buisy", among: [("busy", 13)]))
    XCTAssertNil(AutocorrectEngine.misspelled("dunkin", among: [("duncan", 11)]))
    XCTAssertNil(AutocorrectEngine.misspelled("lisence", among: [("license", 15)]))
    for (word, expected) in [
      ("cmake", "cmake"), ("fadil", "fadil"), ("linh", "linh"), ("duc", "duc"),
      ("adorbs", "adorbs"), ("highkey", "highkey"), ("tomor", "tomor"), ("libr", "libr"),
      ("stati", "stati"), ("anywh", "anywh"), ("restau", "restau"), ("Lok", "Lok"),
      ("siri", "Siri"), ("mila", "Mila"), ("sonos", "Sonos"), ("Weeknd", "Weeknd"),
    ] {
      XCTAssertEqual(
        try typedOutcome(word, ending: " ", before: "ask "),
        expected + " ",
        word
      )
    }
  }
}
