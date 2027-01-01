import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

/// What the app sees of the keyboard: the microphone key, the strip, the height, the person's own
/// words, and what VoiceOver and Full Access change.
@MainActor
final class TypingKeyboardViewTests: XCTestCase {
  private func makeKeyboard(
    _ target: FixtureTextTarget, hasFullAccess: Bool = false
  ) -> TypingKeyboardView {
    let view = TypingKeyboardView.upright(target, hasFullAccess: hasFullAccess)
    view.feedback.playClick = {}
    view.frame = CGRect(x: 0, y: 0, width: 402, height: view.preferredHeight)
    view.layoutIfNeeded()
    return view
  }

  private func words(in view: TypingKeyboardView) -> [String] {
    view.strip.subviews.filter(\.isAccessibilityElement).compactMap(\.accessibilityLabel)
  }

  private func element(_ kind: KeyKind, in view: TypingKeyboardView) -> KeyAccessibilityElement? {
    (view.plane.accessibilityElements as? [KeyAccessibilityElement])?.first { $0.kind == kind }
  }

  private func press(_ kind: KeyKind, in view: TypingKeyboardView) throws {
    XCTAssertTrue(try XCTUnwrap(element(kind, in: view), "\(kind)").accessibilityActivate())
  }

  /// Lets the background suggestion search finish and publish: its result is on its way to the main
  /// actor once the queue is empty, ahead of the task made here.
  private func finishSuggestions(_ view: TypingKeyboardView) async {
    view.engine.suggestionWorker.queue.sync {}
    await Task { @MainActor in }.value
  }

  // MARK: Where the keyboard sits

  /// iOS gives the input view other heights while the keyboard comes up: the whole screen, then
  /// about 200 points too many. The keys are where they will stay at every one of them.
  func testTheKeysStayAtTheBottomWhateverHeightIOSGivesTheView() {
    let view = TypingKeyboardView.upright(FixtureTextTarget(), hasFullAccess: false)
    let input = UIView(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
    _ = view.holdToBottom(of: input)
    let wanted = view.preferredHeight
    for given in [874, wanted + 228, wanted, wanted + 201] {
      input.frame.size.height = given
      input.layoutIfNeeded()
      XCTAssertEqual(
        view.frame, CGRect(x: 0, y: given - wanted, width: 402, height: wanted), "given \(given)")
    }
    // Where iOS gives less than asked for, the keyboard takes what there is.
    input.frame.size.height = wanted - 20
    input.layoutIfNeeded()
    XCTAssertEqual(view.frame, CGRect(x: 0, y: 0, width: 402, height: wanted - 20))
  }

  // MARK: The keys' picture

  func testTheKeysPictureLeavesOutTheBarAndNothingMoves() throws {
    let view = makeKeyboard(FixtureTextTarget(text: ""))
    for isSearching in [false, true] {
      // The emoji search makes the keyboard taller, with the bar and the keys further down.
      if isSearching { view.openEmoji(search: "pizza") }
      view.frame.size.height = view.preferredHeight
      view.layoutIfNeeded()
      let layout = view.engine.layout
      let plane = view.plane
      let top = view.callout.frame.minY
      XCTAssertEqual(top > 0, isSearching)
      XCTAssertEqual(
        plane.bounds.height, view.bounds.height - top - layout.stripBarFrame.height)
      for key in layout.keys where key.row >= 0 {
        XCTAssertTrue(plane.bounds.contains(key.frame), "\(key.kind)")
        XCTAssertGreaterThan(key.frame.minY, plane.bounds.minY + 3, "\(key.kind)")
        XCTAssertEqual(
          view.convert(key.frame, from: plane).minY, top + key.frame.minY, accuracy: 0.001)
      }
      let q = try XCTUnwrap(layout.key(.character("q"))).frame
      XCTAssertEqual(
        try XCTUnwrap(element(.character("q"), in: view)).accessibilityFrameInContainerSpace, q)
      let trail = try XCTUnwrap(plane.swipe).trail
      XCTAssertEqual(trail.convert(q.origin, to: plane), q.origin, "where a swipe is drawn")
    }
  }

  // MARK: Pop-ups

  /// A picture as large as the keyboard takes close to 4 MB, and iOS ends a keyboard that takes too
  /// much.
  func testAPopUpIsDrawnNoLargerThanItIsAndLeavesNoPicture() throws {
    let view = makeKeyboard(FixtureTextTarget(text: ""))
    let layout = view.engine.layout
    let key = try XCTUnwrap(layout.key(.character("g")))
    let menu = AccentMenu.build(
      for: key.frame, rawOptions: ["e", "é", "è"], in: view.bounds.width)
    let pops: [(UIView, CGRect, () -> Void)] = [
      (
        view.callout, try XCTUnwrap(layout.balloon(for: key)).bubble,
        { view.callout.show(nil, label: "") }
      ),
      (view.accentCallout, menu.bubbleFrame, { view.accentCallout.show(nil) }),
    ]
    view.callout.show(layout.balloon(for: key), label: "g")
    view.accentCallout.show(menu)
    for (pop, bubble, close) in pops {
      let canvas = try XCTUnwrap(pop.subviews.first)
      XCTAssertFalse(canvas.isHidden)
      XCTAssertTrue(canvas.frame.contains(bubble), "\(canvas.frame) \(bubble)")
      XCTAssertLessThan(
        canvas.frame.width * canvas.frame.height, view.bounds.width * view.bounds.height / 2)
      XCTAssertEqual(canvas.bounds.origin, canvas.frame.origin, "drawn where the pop-up is")
      canvas.layer.displayIfNeeded()
      XCTAssertNotNil(canvas.layer.contents)
      XCTAssertNil(pop.layer.contents)
      close()
      XCTAssertTrue(canvas.isHidden)
      XCTAssertNil(canvas.layer.contents)
    }
  }

  // MARK: Microphone

  func testTheMicrophoneKeyEndsTheStripAndOnlyReportsTaps() throws {
    let target = FixtureTextTarget(text: "hello")
    let view = makeKeyboard(target)
    var taps = 0
    view.onMicrophoneTap = { taps += 1 }
    let key = try XCTUnwrap(view.engine.layout.key(.microphone))
    XCTAssertEqual(key.row, -1, "in the strip, not beside the space bar")
    let lastSlot = try XCTUnwrap(view.engine.layout.stripSlotFrames.last)
    XCTAssertLessThanOrEqual(lastSlot.maxX, key.frame.minX)
    let center = view.convert(CGPoint(x: key.frame.midX, y: key.frame.midY), from: view.plane)
    XCTAssertTrue(view.hitTest(center, with: nil) === view.microphone)

    // While it writes, the key is off (`testTheMicrophoneKeyIsOffWhileItWrites`).
    let states: [MicrophoneKeyState] = [.unavailable, .ready, .starting, .listening]
    for (index, state) in states.enumerated() {
      view.microphoneState = state
      XCTAssertTrue(view.microphone.accessibilityActivate())
      XCTAssertEqual(taps, index + 1, "\(state)")
      XCTAssertEqual(view.microphoneState, state, "a tap changes nothing by itself")
    }
    XCTAssertEqual(target.text, "hello")
  }

  func testTheMicrophoneKeyCanBeTappedOrHeld() {
    let view = makeKeyboard(FixtureTextTarget(text: ""))
    var events: [String] = []
    view.onMicrophoneTap = { [unowned view] in
      events.append("tap")
      view.microphoneState = view.microphoneState == .ready ? .starting : .working
    }
    view.onMicrophoneHoldEnd = { events.append("hold ended") }
    let key = view.microphone

    key.press(at: 10)
    XCTAssertEqual(events, ["tap"], "dictation starts under the finger")
    key.lift(at: 10.2)
    XCTAssertEqual(events, ["tap"], "a short press leaves it going")
    key.press(at: 20)
    XCTAssertEqual(events, ["tap"], "finishing waits for the finger to lift")
    key.lift(at: 25)
    XCTAssertEqual(events, ["tap", "tap"], "however long that press was")

    events = []
    view.microphoneState = .ready
    key.press(at: 30)
    view.microphoneState = .listening
    key.lift(at: 30.5)
    XCTAssertEqual(events, ["tap", "hold ended"])

    events = []
    view.microphoneState = .ready
    key.press(at: 40)
    key.lost()
    XCTAssertEqual(events, ["tap", "hold ended"], "a lost finger never leaves the microphone on")

    events = []
    view.microphoneState = .listening
    key.press(at: 50)
    key.lost()
    XCTAssertEqual(events, [], "sliding away from Finish changes nothing")
  }

  func testTheMicrophoneKeySaysWhatATapDoes() {
    let view = makeKeyboard(FixtureTextTarget())
    func spoken(_ state: MicrophoneKeyState) -> [String?] {
      view.microphoneState = state
      return [view.microphone.accessibilityLabel, view.microphone.accessibilityValue]
    }
    XCTAssertEqual(spoken(.ready), ["Start dictation", nil])
    XCTAssertEqual(spoken(.unavailable), ["Start dictation", "Unavailable"])
    XCTAssertEqual(spoken(.starting), ["Finish dictation", nil])
    XCTAssertEqual(spoken(.listening), ["Finish dictation", nil])
    XCTAssertEqual(spoken(.working), ["Start dictation", "Writing"])
  }

  /// iOS keeps from a keyboard every touch that lands where it draws nothing. The strip draws a
  /// fill behind the microphone key's room and the words, but not in the rim over row 1, where a
  /// high tap for P would start a dictation.
  func testTheStripIsDrawnForItsTouchesDownToTheRimOverRowOne() throws {
    let view = makeKeyboard(FixtureTextTarget())
    let layout = view.engine.layout
    let fill = view.plane.convert(view.stripTouchFill.frame, from: view)
    XCTAssertGreaterThan(view.stripTouchFill.backgroundColor?.cgColor.alpha ?? 0, 0)
    XCTAssertFalse(view.stripTouchFill.isUserInteractionEnabled)
    XCTAssertEqual(fill.minY, 0, accuracy: 0.001)
    XCTAssertEqual(fill.maxY, layout.stripBarFrame.maxY - 8, accuracy: 0.001)
    XCTAssertEqual(fill.minX, layout.stripBarFrame.minX, accuracy: 0.001)
    let microphone = try XCTUnwrap(layout.key(.microphone))
    XCTAssertGreaterThanOrEqual(fill.maxX, microphone.hitFrame.maxX)
  }

  func testTheMicrophoneKeyIsFilledWhenATapStartsOrFinishes() {
    let view = makeKeyboard(FixtureTextTarget())
    let key = view.microphone
    for (state, symbol, isFilled) in [
      (MicrophoneKeyState.ready, "mic.fill", true), (.starting, "checkmark", true),
      (.listening, "checkmark", true), (.unavailable, "mic.fill", false),
      (.working, "mic.fill", false),
    ] {
      view.microphoneState = state
      XCTAssertEqual(key.symbol.image, UIImage(systemName: symbol), "\(state)")
      XCTAssertEqual(key.disc.backgroundColor == key.palette.accent, isFilled, "\(state)")
      XCTAssertEqual(key.symbol.isHidden, state == .working, "\(state)")
    }
  }

  func testOnlyTheTapThatStartsARecordingQuietsVoiceOver() {
    let view = makeKeyboard(FixtureTextTarget())
    func quiets(_ state: MicrophoneKeyState) -> Bool {
      view.microphoneState = state
      return view.microphone.accessibilityTraits.contains(.startsMediaSession)
    }
    XCTAssertTrue(quiets(.ready))
    for state in [MicrophoneKeyState.unavailable, .starting, .listening, .working] {
      XCTAssertFalse(quiets(state), "\(state)")
    }
  }

  func testTheEmojiPanelNeverCoversTheKeyThatStopsARecording() throws {
    let view = makeKeyboard(FixtureTextTarget())
    for state in [MicrophoneKeyState.starting, .listening] {
      view.microphoneState = state
      try press(.emoji, in: view)
      XCTAssertNil(view.emojiPanel, "\(state)")
      XCTAssertFalse(view.microphone.isHidden)
    }
    view.microphoneState = .ready
    try press(.emoji, in: view)
    XCTAssertNotNil(view.emojiPanel)
  }

  // MARK: Keys that are off

  /// A finger on the middle of a key, as far as `began`.
  private func finger(on kind: KeyKind, in view: TypingKeyboardView) throws -> TouchSample {
    let frame = try XCTUnwrap(view.engine.layout.key(kind), "\(kind)").frame
    return TouchSample(point: CGPoint(x: frame.midX, y: frame.midY), timestamp: 0)
  }

  private func saysDimmed(_ kind: KeyKind, in view: TypingKeyboardView) throws -> Bool {
    try XCTUnwrap(element(kind, in: view), "\(kind)").accessibilityTraits.contains(.notEnabled)
  }

  /// The panel cannot open over a recording, so the emoji key is off for as long as that lasts.
  func testTheEmojiKeyIsOffWhileRecording() throws {
    let view = makeKeyboard(FixtureTextTarget())
    var touches = 0
    // The click and the vibration go out with this.
    view.onTouch = { touches += 1 }
    for state in [MicrophoneKeyState.starting, .listening] {
      view.microphoneState = state
      let sample = try finger(on: .emoji, in: view)
      view.plane.began(id: 1, sample: sample)
      XCTAssertFalse(view.engine.pressedKinds.contains(.emoji), "no light: \(state)")
      view.plane.ended(id: 1, sample: sample)
      XCTAssertEqual(touches, 0, "no click: \(state)")
      XCTAssertNil(view.emojiPanel, "\(state)")
      XCTAssertTrue(try saysDimmed(.emoji, in: view), "\(state)")
    }
    // The recording is over, whether or not its words have come yet.
    view.microphoneState = .working
    XCTAssertFalse(try saysDimmed(.emoji, in: view))
    try press(.emoji, in: view)
    XCTAssertEqual(touches, 1)
    XCTAssertNotNil(view.emojiPanel)
  }

  func testAReturnKeyThatIsOffIsSilent() throws {
    let target = FixtureTextTarget()
    target.enablesReturnKeyAutomatically = true
    let view = makeKeyboard(target)
    var touches = 0
    view.onTouch = { touches += 1 }
    try press(.returnKey, in: view)
    XCTAssertEqual(touches, 0)
    XCTAssertTrue(try saysDimmed(.returnKey, in: view))
    XCTAssertEqual(target.text, "")

    // A letter still held goes in as the next finger lands, so return is on by then.
    let letter = try finger(on: .character("a"), in: view)
    let enter = try finger(on: .returnKey, in: view)
    view.plane.began(id: 1, sample: letter)
    view.plane.began(id: 2, sample: enter)
    view.plane.ended(id: 1, sample: letter)
    view.plane.ended(id: 2, sample: enter)
    XCTAssertEqual(touches, 2)
    XCTAssertEqual(target.text, "A\n")

    // A field that reports its text while the finger is on the key still gets its return.
    target.empty()
    view.fieldChanged()
    let late = try finger(on: .returnKey, in: view)
    view.plane.began(id: 3, sample: late)
    target.insertText("x")
    view.plane.ended(id: 3, sample: late)
    XCTAssertEqual(touches, 2)
    XCTAssertEqual(target.text, "x\n")
  }

  func testTheMicrophoneKeyIsOffWhileItWrites() {
    let view = makeKeyboard(FixtureTextTarget())
    var taps = 0
    view.onMicrophoneTap = { taps += 1 }
    var touches = 0
    view.onTouch = { touches += 1 }
    view.microphoneState = .working
    view.microphone.press(at: 1)
    view.microphone.lift(at: 1.1)
    XCTAssertFalse(view.microphone.accessibilityActivate())
    XCTAssertEqual(taps, 0)
    XCTAssertTrue(view.microphone.accessibilityTraits.contains(.notEnabled))
    view.microphone.press(at: 2)
    view.microphoneState = .ready
    view.microphone.lift(at: 2.1)
    XCTAssertEqual(taps, 0, "it came down while the key was off")
    XCTAssertFalse(view.microphone.accessibilityTraits.contains(.notEnabled))
  }

  // MARK: The name on the space bar

  /// As the keyboard comes up, as Apple's names its language there. No window: GitHub runs these
  /// on a Mac without an app, where none can be made. `appeared()` names the bar as joining a
  /// window does.
  private func comingUp(_ view: TypingKeyboardView) {
    view.layoutIfNeeded()
    view.appeared()
  }

  private func shownName(in view: TypingKeyboardView) -> SpaceBarName? {
    view.plane.spaceName.flatMap { $0.isHidden || $0.superview == nil ? nil : $0 }
  }

  func testTheSpaceBarSaysWhichKeyboardThisIsUntilAKeyIsPressed() throws {
    let view = makeKeyboard(FixtureTextTarget())
    comingUp(view)
    let name = try XCTUnwrap(shownName(in: view))
    XCTAssertEqual(name.text, "EnviousWispr")
    XCTAssertEqual(name.frame, try XCTUnwrap(view.engine.layout.key(.space)).frame)
    XCTAssertFalse(name.isAccessibilityElement)
    XCTAssertEqual(element(.space, in: view)?.accessibilityLabel, "Space")
    try press(.character("a"), in: view)
    XCTAssertNil(view.plane.spaceName)
    // A field change does not bring it back, the keyboard coming up again does.
    view.fieldChanged()
    view.layoutIfNeeded()
    XCTAssertNil(view.plane.spaceName)
    view.disappeared()
    view.appeared()
    XCTAssertNotNil(shownName(in: view))
  }

  /// iPhone SE and the minis are 375 pt wide; with the globe and the emoji key beside it the bar is
  /// at its narrowest there.
  func testTheNameFitsTheSpaceBarOrIsNotShown() throws {
    let types: [UIKeyboardType] = [.default, .emailAddress, .URL, .twitter, .webSearch]
    for width in [375.0, 402.0] {
      for type in types {
        let target = FixtureTextTarget()
        target.keyboardType = type
        let view = makeKeyboard(target)
        view.frame.size.width = width
        comingUp(view)
        view.engine.showsGlobe = true
        view.plane.invalidateChanges()
        XCTAssertNotNil(view.engine.layout.key(.globe))
        let space = try XCTUnwrap(view.engine.layout.key(.space)).frame
        if let name = shownName(in: view) {
          let needed = name.intrinsicContentSize.width
          XCTAssertLessThanOrEqual(needed, space.width, "never cut off: \(width) \(type.rawValue)")
          XCTAssertGreaterThanOrEqual(name.font.pointSize, 12, "\(width) \(type.rawValue)")
        }
      }
    }
    // A bar too narrow even for the smaller letters, and a page with no space bar.
    let name = SpaceBarName()
    name.place(on: CGRect(x: 0, y: 0, width: 80, height: 42))
    XCTAssertTrue(name.isHidden)
    let number = FixtureTextTarget()
    number.keyboardType = .numberPad
    let pad = makeKeyboard(number)
    comingUp(pad)
    XCTAssertNil(shownName(in: pad))
  }

  // MARK: Strip

  func testTheHostsViewTakesTheSuggestionsPlace() {
    let view = makeKeyboard(FixtureTextTarget(text: "wor"))
    XCTAssertFalse(words(in: view).isEmpty)

    let status = UIView()
    view.stripContent = status
    view.layoutIfNeeded()
    XCTAssertTrue(status.isDescendant(of: view))
    XCTAssertEqual(words(in: view), [])
    XCTAssertEqual(status.frame.width, view.strip.bounds.width)
    XCTAssertTrue(view.strip.bounds.contains(status.frame))
    let microphone = view.microphone.convert(view.microphone.keycapFrame, to: view)
    XCTAssertEqual(
      status.convert(status.bounds, to: view).midY, microphone.midY, accuracy: 0.5)
    XCTAssertFalse(status.convert(status.bounds, to: view).intersects(microphone))

    view.stripContent = nil
    XCTAssertNil(status.superview)
    XCTAssertFalse(words(in: view).isEmpty)
  }

  func testTheHostHearsWhenTheKeysChangeTheText() throws {
    let view = makeKeyboard(FixtureTextTarget())
    var edits = 0
    view.onEdit = { edits += 1 }
    try press(.character("h"), in: view)
    XCTAssertEqual(edits, 1)
    try press(.delete, in: view)
    XCTAssertEqual(edits, 2)
    try press(.shift, in: view)
    view.textChanged()
    XCTAssertEqual(edits, 2, "nothing was typed")
  }

  // MARK: Height

  func testTheEmojiSearchAsksForRoomAndGivesItBack() {
    let view = makeKeyboard(FixtureTextTarget())
    var heights: [CGFloat] = []
    view.onPreferredHeightChange = { [unowned view] in heights.append(view.preferredHeight) }
    let resting = view.preferredHeight
    view.openEmoji()
    XCTAssertEqual(heights, [], "the panel fits the keys' height")
    view.beginEmojiSearch()
    XCTAssertEqual(heights.count, 1)
    XCTAssertGreaterThan(view.preferredHeight, resting)
    view.disappeared()
    XCTAssertEqual(heights.last, resting)
    XCTAssertNil(view.emojiPanel)
  }

  // MARK: Dictation

  func testADictationIsTypedAtTheCursorAndCanBeTakenBack() throws {
    let target = FixtureTextTarget(text: "Tail")
    target.adjustTextPosition(byCharacterOffset: -4)
    let view = makeKeyboard(target)
    let typed = try XCTUnwrap(
      view.insert({ _ in "Simulator recording" }, spacing: { _, _ in true }))
    XCTAssertEqual(target.text, "Simulator recording Tail")
    XCTAssertEqual(typed.words, "Simulator recording")
    XCTAssertTrue(typed.separator, "a space of its own goes with it")
    XCTAssertEqual(
      target.documentContextBeforeInput, "Simulator recording",
      "the cursor stays with the words, before that space")
    XCTAssertTrue(view.takeBack(typed.words.count))
    XCTAssertEqual(target.text, " Tail", "only the words are taken")
  }

  func testUndoIsOfferedFirstInTheStripAndATapAsksForIt() throws {
    let view = makeKeyboard(FixtureTextTarget(text: ""))
    var undos = 0
    view.onUndo = { undos += 1 }
    XCTAssertFalse(words(in: view).contains("Undo dictation"))
    view.undoChip = .offered
    view.layoutIfNeeded()
    XCTAssertEqual(words(in: view).first, "Undo dictation")
    let button = try XCTUnwrap(
      view.strip.subviews.compactMap { $0 as? UIControl }
        .first { $0.accessibilityLabel == "Undo dictation" })
    button.sendActions(for: .touchUpInside)
    XCTAssertEqual(undos, 1)
    view.undoChip = .working
    button.sendActions(for: .touchUpInside)
    XCTAssertEqual(undos, 1, "not while it is being taken back")
    view.undoChip = .hidden
    view.layoutIfNeeded()
    XCTAssertFalse(words(in: view).contains("Undo dictation"))
  }

  func testInsertLastDictationPillShowsOnlyWhenIdleStripIsEmptyAndYieldsToOtherStripStates()
    async throws
  {
    let target = FixtureTextTarget(text: "")
    let view = makeKeyboard(target)
    var inserts = 0
    view.onInsertLastDictation = { inserts += 1 }

    // Off by default: starter predictions show when field is empty.
    XCTAssertFalse(words(in: view).contains("Insert last dictation"))
    XCTAssertEqual(words(in: view), ["I", "The", "I'm"])

    // Shown when idle field has no typed text, no undo, and no stripContent.
    view.offersLastDictation = true
    view.layoutIfNeeded()
    XCTAssertEqual(words(in: view), ["Insert last dictation"])

    let pill = try XCTUnwrap(
      view.strip.subviews.compactMap { $0 as? UIControl }
        .first { $0.accessibilityLabel == "Insert last dictation" })
    XCTAssertFalse(pill.isHidden)
    XCTAssertTrue(pill.isAccessibilityElement)
    pill.sendActions(for: .touchUpInside)
    XCTAssertEqual(inserts, 1)

    // Undo takes priority over Insert last.
    view.undoChip = .offered
    view.layoutIfNeeded()
    XCTAssertFalse(words(in: view).contains("Insert last dictation"))
    XCTAssertTrue(pill.isHidden)
    XCTAssertEqual(words(in: view).first, "Undo dictation")

    view.undoChip = .hidden
    view.layoutIfNeeded()
    XCTAssertEqual(words(in: view), ["Insert last dictation"])
    XCTAssertFalse(pill.isHidden)

    // DictationStrip (stripContent) takes priority over Insert last.
    let status = UIView()
    view.stripContent = status
    view.layoutIfNeeded()
    XCTAssertFalse(words(in: view).contains("Insert last dictation"))
    XCTAssertTrue(pill.isHidden)

    view.stripContent = nil
    view.layoutIfNeeded()
    XCTAssertEqual(words(in: view), ["Insert last dictation"])
    XCTAssertFalse(pill.isHidden)

    // Typing suggestions take priority over Insert last.
    try press(.character("w"), in: view)
    try press(.character("o"), in: view)
    try press(.character("r"), in: view)
    await finishSuggestions(view)
    XCTAssertFalse(view.engine.suggestions.isEmpty)
    XCTAssertFalse(words(in: view).contains("Insert last dictation"))
    XCTAssertTrue(pill.isHidden)

    // Direct non-empty suggestions in SuggestionStripView also hide the pill.
    target.empty()
    view.fieldChanged()
    view.layoutIfNeeded()
    XCTAssertEqual(words(in: view), ["Insert last dictation"])
    view.strip.show([
      KeyboardSuggestion(displayText: "hello", replacement: "hello", kind: .nextWord)
    ])
    view.layoutIfNeeded()
    XCTAssertFalse(words(in: view).contains("Insert last dictation"))
    XCTAssertTrue(pill.isHidden)

    // Turning offersLastDictation off restores starter predictions when empty.
    view.offersLastDictation = false
    view.layoutIfNeeded()
    XCTAssertFalse(words(in: view).contains("Insert last dictation"))
    XCTAssertTrue(pill.isHidden)

    // Regression: stays hidden when target.hasText == true even if offered == [].
    view.offersLastDictation = true
    let digitsTarget = FixtureTextTarget(text: "123 ")
    let digitsView = makeKeyboard(digitsTarget)
    digitsView.offersLastDictation = true
    digitsView.layoutIfNeeded()
    XCTAssertTrue(digitsView.engine.suggestions.isEmpty)
    XCTAssertFalse(words(in: digitsView).contains("Insert last dictation"))

    let noAutocorrectTarget = FixtureTextTarget(text: "hello")
    noAutocorrectTarget.autocorrectionType = .no
    let noAutocorrectView = makeKeyboard(noAutocorrectTarget)
    noAutocorrectView.offersLastDictation = true
    noAutocorrectView.layoutIfNeeded()
    XCTAssertTrue(noAutocorrectView.engine.suggestions.isEmpty)
    XCTAssertFalse(words(in: noAutocorrectView).contains("Insert last dictation"))

    // Regression: stays hidden when text is selected (hasSelection == true) and offered == [].
    let selectionTarget = FixtureTextTarget(text: "hello")
    selectionTarget.selectedText = "hello"
    let selectionView = makeKeyboard(selectionTarget)
    selectionView.offersLastDictation = true
    selectionView.layoutIfNeeded()
    XCTAssertTrue(selectionView.engine.hasSelection)
    XCTAssertTrue(selectionView.engine.suggestions.isEmpty)
    XCTAssertFalse(words(in: selectionView).contains("Insert last dictation"))
  }

  // MARK: Own words

  func testYourOwnWordsAreOfferedAndNeverCorrectedAway() async throws {
    func type(
      _ word: String, ownWords: [String]
    ) async throws -> (offered: [String], text: String) {
      let target = FixtureTextTarget(text: "we use ")
      let view = makeKeyboard(target)
      view.ownWords = ownWords
      for letter in word { try press(.character(String(letter)), in: view) }
      await finishSuggestions(view)
      let offered = view.engine.suggestions.map(\.replacement)
      try press(.space, in: view)
      return (offered, target.text)
    }
    let half = try await type("qual", ownWords: ["Qualtroid"])
    XCTAssertTrue(half.offered.contains("Qualtroid"), "\(half.offered)")
    let corrected = try await type("teh", ownWords: [])
    XCTAssertEqual(corrected.text, "we use the ")
    let kept = try await type("teh", ownWords: ["teh"])
    XCTAssertEqual(kept.text, "we use teh ")
  }

  // MARK: Feedback

  func testKeysClickAlwaysAndTickOnlyWithFullAccess() throws {
    for hasFullAccess in [false, true] {
      let view = makeKeyboard(FixtureTextTarget(), hasFullAccess: hasFullAccess)
      view.options = TypingOptions(vibrates: true)
      var clicks = 0
      view.feedback.playClick = { clicks += 1 }
      try press(.character("a"), in: view)
      XCTAssertEqual(clicks, 1)
      XCTAssertEqual(view.feedback.ticks != nil, hasFullAccess)
      view.disappeared()
      XCTAssertNil(view.feedback.ticks)
    }
  }

  /// As on Apple's keyboard. Neither opening the keyboard nor a key starts the haptic engine.
  func testKeyVibrationStartsOff() throws {
    let view = makeKeyboard(FixtureTextTarget(), hasFullAccess: true)
    var clicks = 0
    view.feedback.playClick = { clicks += 1 }
    view.appeared()
    try press(.character("a"), in: view)
    XCTAssertEqual(clicks, 1)
    XCTAssertNil(view.feedback.ticks)
    view.disappeared()
  }

  func testKeyVibrationOffClicksAndDropsTheTapEngine() throws {
    let view = makeKeyboard(FixtureTextTarget(), hasFullAccess: true)
    view.options = TypingOptions(vibrates: true)
    var clicks = 0
    view.feedback.playClick = { clicks += 1 }
    try press(.character("a"), in: view)
    XCTAssertNotNil(view.feedback.ticks)
    view.options = TypingOptions(vibrates: false)
    XCTAssertNil(view.feedback.ticks)
    try press(.character("a"), in: view)
    view.feedback.prepare()
    view.feedback.selectionChanged()
    XCTAssertEqual(clicks, 2)
    XCTAssertNil(view.feedback.ticks)
  }

  // MARK: VoiceOver

  func testVoiceOverFindsEveryKeyWithAName() throws {
    let types: [UIKeyboardType] = [
      .default, .URL, .emailAddress, .webSearch, .numberPad, .decimalPad, .numbersAndPunctuation,
    ]
    for type in types {
      let target = FixtureTextTarget()
      target.keyboardType = type
      let view = makeKeyboard(target)
      let elements = try XCTUnwrap(view.plane.accessibilityElements as? [KeyAccessibilityElement])
      let drawn = view.engine.layout.keys.filter { $0.kind != .microphone && $0.kind != .globe }
      XCTAssertEqual(elements.map(\.kind), drawn.map(\.kind))
      for (element, key) in zip(elements, drawn) {
        XCTAssertFalse(element.accessibilityLabel?.isEmpty ?? true, "\(key.kind)")
        XCTAssertEqual(element.accessibilityFrameInContainerSpace, key.frame)
        XCTAssertTrue(element.accessibilityTraits.contains(.keyboardKey))
      }
    }
  }

  func testTwoVoiceOverPressesLockShift() throws {
    let target = FixtureTextTarget(text: "a ")
    let view = makeKeyboard(target)
    var now: TimeInterval = 100
    view.engine.clock = { now }
    try press(.shift, in: view)
    now += 1
    try press(.shift, in: view)
    XCTAssertEqual(element(.shift, in: view)?.accessibilityValue, "Caps lock")
    for letter in ["o", "k"] { try press(.character(letter), in: view) }
    XCTAssertEqual(target.text, "a OK")
    try press(.shift, in: view)
    now += 5
    try press(.shift, in: view)
    XCTAssertNil(element(.shift, in: view)?.accessibilityValue, "slower presses only turn it on")
  }

  func testAVoiceOverPressTypes() throws {
    let target = FixtureTextTarget()
    let view = makeKeyboard(target)
    func isSelected(_ kind: KeyKind) -> Bool? {
      element(kind, in: view)?.accessibilityTraits.contains(.selected)
    }
    XCTAssertEqual(element(.character("h"), in: view)?.accessibilityLabel, "H")
    XCTAssertEqual(isSelected(.shift), true)
    try press(.character("h"), in: view)
    XCTAssertEqual(element(.character("i"), in: view)?.accessibilityLabel, "i", "shift let go")
    XCTAssertEqual(isSelected(.shift), false)
    try press(.character("i"), in: view)
    XCTAssertEqual(target.text, "Hi")
    try press(.layerSwitch(.numbers), in: view)
    XCTAssertEqual(element(.character("?"), in: view)?.accessibilityLabel, "Question mark")
    try press(.character("?"), in: view)
    XCTAssertEqual(target.text, "Hi?")
    try press(.delete, in: view)
    XCTAssertEqual(target.text, "Hi")
    XCTAssertTrue(view.engine.touches.isEmpty)
  }

  func testTearDownReleasesViewAndClearsOwnedState() {
    weak var weakView: TypingKeyboardView?
    weak var weakPlane: KeyboardKeyPlaneView?
    weak var weakEngine: TypingEngine?
    weak var weakSwipe: SwipeTyping?
    autoreleasepool {
      let host = UIView(frame: CGRect(x: 0, y: 0, width: 402, height: 300))
      let view = makeKeyboard(FixtureTextTarget(text: "hello"))
      host.addSubview(view)
      host.layoutIfNeeded()
      view.plane.setNeedsDisplay()
      view.plane.layer.display()
      XCTAssertNotNil(view.plane.layer.contents)
      XCTAssertFalse((view.plane.accessibilityElements ?? []).isEmpty)
      weakView = view
      weakPlane = view.plane
      weakEngine = view.engine
      weakSwipe = view.plane.swipe
      XCTAssertNotNil(weakSwipe)
      view.disappeared()
      XCTAssertNil(view.plane.layer.contents)
      view.tearDown()
      view.removeFromSuperview()
    }
    XCTAssertNil(weakView)
    XCTAssertNil(weakPlane)
    XCTAssertNil(weakEngine)
    XCTAssertNil(weakSwipe)
  }
}
