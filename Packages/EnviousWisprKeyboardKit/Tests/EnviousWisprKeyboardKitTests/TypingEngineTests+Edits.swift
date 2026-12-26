import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

/// What the keys may change in the field: over a selection, after a closing quote, with a host
/// that reports late, and where text must stay as typed.
extension TypingEngineTests {
  /// `text` with the part in brackets selected. The keys are not told, as some hosts don't.
  private func select(in text: String) {
    let before = text.prefix { $0 != "[" }
    let selected = text.dropFirst(before.count + 1).prefix { $0 != "]" }
    target.adjustTextPosition(byCharacterOffset: before.count - target.cursorIndex)
    target.selectedText = String(selected)
  }

  /// A new field holding `text`, brackets around its selection.
  private func open(_ text: String, configure: (FixtureTextTarget) -> Void = { _ in }) {
    target = FixtureTextTarget(text: text.filter { !"[]".contains($0) })
    target.autocapitalizationType = UITextAutocapitalizationType.none
    configure(target)
    engine = TypingEngine(
      suggestionExecution: .immediate, target: target, autocorrect: AutocorrectEngine())
    engine.width = 393
    engine.clock = { [unowned self] in self.now }
    engine.autocorrect.loadLexiconEntries([("omw", "On my way!")])
    if text.contains("[") { select(in: text) }
    engine.configureForField()
  }

  // MARK: - Words kept as typed

  func testAWordTheCallerKeepsIsNotCorrected() {
    open("teh")
    keys(" ")
    XCTAssertEqual(target.text, "the ")
    open("teh")
    engine.keepsAsTyped = { $0 == "teh" }
    keys(" ")
    XCTAssertEqual(target.text, "teh ")
  }

  // MARK: - Selections

  func testAKeyOverASelectionTakesOnlyTheSelection() {
    for (text, key, expected) in [
      ("teh[ draft]", ",", "teh,"), ("teh[ draft]", " ", "teh "), ("omw[ now]", " ", "omw "),
      ("omw[ now]", ",", "omw,"), ("teh[ draft] one", " ", "teh  one"), ("a-[b]", "-", "a--"),
      ("[teh]", "x", "x"),
    ] {
      open(text) { $0.smartDashesType = .default }
      keys(key)
      XCTAssertEqual(target.text, expected, "\(key) over \(text)")
    }
    open("teh[ draft]")
    tap(.returnKey)
    XCTAssertEqual(target.text, "teh\n")
  }

  func testDeleteOverASelectionTakesOnlyTheSelection() {
    for held in [0, TypingEngine.fastRepeatAfter, TypingEngine.wordDeleteAfter] {
      open("Hello there[ world]")
      if held == 0 {
        engine.deleteBackward()
        XCTAssertEqual(target.text, "Hello there")
      } else if held >= TypingEngine.wordDeleteAfter {
        engine.repeatDelete(heldFor: held)
        XCTAssertEqual(target.text, "Hello there")
      } else {
        engine.repeatDelete(heldFor: held)
        XCTAssertEqual(target.text, "Hello ther", "the second of the two deletes")
      }
    }
    open("Hello there[ world]")
    let slide = DeleteWordSwipe(engine: engine, touchID: 1, startX: 0)
    slide.move(to: -400)
    XCTAssertEqual(target.text, "Hello there world", "a slide is for words before the cursor")
  }

  func testTheStripOffersNothingForASelection() {
    open("hel[lo]")
    XCTAssertEqual(engine.suggestions, [])
    open("")
    type("hel")
    let offered = engine.suggestions
    XCTAssertFalse(offered.isEmpty)
    target.insertText("p me")
    target.adjustTextPosition(byCharacterOffset: -4)
    target.selectedText = "p me"
    for suggestion in offered + [suggestion("😀", .emoji)] {
      engine.acceptSuggestion(suggestion)
      XCTAssertEqual(target.text, "help me", suggestion.displayText)
    }
  }

  func testASelectionEndsWhatCouldBeTakenBack() throws {
    type("teh ")
    XCTAssertEqual(target.text, "the ")
    target.insertText("end")
    target.adjustTextPosition(byCharacterOffset: -4)
    target.selectedText = " end"
    engine.revertCorrection()
    XCTAssertEqual(target.text, "the end", "undoing a correction")

    let (field, plane) = try swipeKeyboard()
    swipe("hello", on: plane)
    XCTAssertEqual(field.text, "hello")
    field.insertText(" you")
    field.adjustTextPosition(byCharacterOffset: -4)
    field.selectedText = " you"
    plane.engine.replaceSwipedWord(with: "help")
    XCTAssertEqual(field.text, "hello you", "another reading of a swipe")
    plane.engine.deleteBackward()
    XCTAssertEqual(field.text, "hello", "the swiped word stays")
  }

  // MARK: - A closed quote

  func testAQuotedWordIsFinishedByItsClosingQuote() {
    for text in ["'hello'", "say 'teh'"] {
      open(text)
      XCTAssertEqual(engine.suggestions, [], text)
      engine.acceptSuggestion(suggestion("help", .keepLiteral))
      XCTAssertEqual(target.text, text + "help ", "it takes nothing back")
      open(text)
      type(" ")
      XCTAssertEqual(target.text, text + " ")
      engine.acceptEmoji(suggestion("😀", .emoji))
      XCTAssertEqual(target.text, text + " 😀 ")
    }
    open("'teh")
    type(" ")
    XCTAssertEqual(target.text, "'the ", "an open one is still corrected")
  }

  // MARK: - A host that reports late

  func testEditsFollowTheTypedTextWhenTheHostIsBehind() {
    for (lag, hasTextLags) in LaggingField.Lag.allCases.flatMap({ [($0, false), ($0, true)] }) {
      let label = "\(lag), hasText \(hasTextLags ? "late" : "right")"
      let field = LaggingField()
      field.autocapitalizationType = UITextAutocapitalizationType.none
      field.lag = lag
      field.hasTextLags = hasTextLags
      target = field
      engine = TypingEngine(
        suggestionExecution: .immediate, target: field, autocorrect: AutocorrectEngine())
      engine.width = 393
      engine.clock = { [unowned self] in self.now }
      engine.configureForField()
      for letter in ["h", "e", "l"] { tap(.character(letter)) }
      engine.acceptSuggestion(suggestion("hel", .keepLiteral))
      XCTAssertEqual(field.text, "hel ", label)

      for letter in ["i", "t"] { tap(.character(letter)) }
      let slide = DeleteWordSwipe(engine: engine, touchID: 1, startX: 0)
      let word = engine.layout.letterWidth
      slide.move(to: -word * 1.5)
      XCTAssertEqual(field.text, "hel ", label)
      slide.move(to: -word * 2.5)
      XCTAssertEqual(field.text, "", label)
      slide.move(to: 0)
      XCTAssertEqual(field.text, "hel it", label)
    }
  }

  func testASlideTypesCurlyQuotesBack() {
    open("it\u{2019}s \u{201C}ok\u{201D}")
    let slide = DeleteWordSwipe(engine: engine, touchID: 1, startX: 0)
    slide.move(to: -engine.layout.letterWidth * 2.5)
    XCTAssertEqual(target.text, "")
    slide.move(to: 0)
    XCTAssertEqual(target.text, "it\u{2019}s \u{201C}ok\u{201D}")
  }

  // MARK: - Text from the host app

  func testInsertedTextFollowsTheTypedText() {
    var before: [String?] = []
    func insert(_ text: String) {
      engine.insertFromHost {
        before.append($0)
        return text
      }
    }
    let field = LaggingField()
    field.autocapitalizationType = UITextAutocapitalizationType.none
    target = field
    engine = TypingEngine(
      suggestionExecution: .immediate, target: field, autocorrect: AutocorrectEngine())
    engine.width = 393
    engine.clock = { [unowned self] in self.now }
    engine.configureForField()
    for letter in ["h", "i"] { tap(.character(letter)) }
    insert(" there")
    XCTAssertEqual(field.text, "hi there")
    XCTAssertEqual(before, ["hi"], "with the letters the host has yet to report")

    open("“Hi” teh[ draft]")
    insert(" one")
    XCTAssertEqual(target.text, "“Hi” teh one")
    XCTAssertEqual(before.last, "“Hi” teh", "as the field holds it")
  }

  func testInsertedTextEndsWhatDeleteWouldUndo() {
    type("teh ")
    XCTAssertEqual(target.text, "the ")
    engine.insertFromHost { _ in "one" }
    XCTAssertFalse(engine.suggestions.contains { $0.kind == .revert })
    engine.deleteBackward()
    XCTAssertEqual(target.text, "the on")
    type(" ")
    now -= 0.4
    engine.insertFromHost { _ in "two " }
    tap(.space)
    XCTAssertEqual(target.text, "the on two  ", "no full stop from a space nobody typed")
  }

  // MARK: - Text that stays as typed

  func testPasswordsAndCodesStayAsTyped() {
    let literal: [(FixtureTextTarget) -> Void] = [
      { $0.textContentType = .password }, { $0.textContentType = .newPassword },
      { $0.textContentType = .oneTimeCode }, { $0.textContentType = .username },
      { $0.textContentType = .creditCardNumber }, { $0.isSecureTextEntry = true },
    ]
    for (index, configure) in literal.enumerated() {
      open("") {
        $0.smartDashesType = .default
        $0.smartQuotesType = .default
        configure($0)
      }
      let label = "field \(index)"
      XCTAssertEqual(engine.field, .literal, label)
      keys("a--b'c\"")
      XCTAssertEqual(target.text, "a--b'c\"", label)
      keys(" teh omw ")
      now -= 0.5
      tap(.space)
      XCTAssertEqual(target.text, "a--b'c\" teh omw  ", label)
      XCTAssertEqual(engine.suggestions, [], label)
      XCTAssertFalse(engine.allowsSwipes, label)
      target.adjustTextPosition(byCharacterOffset: -2)
      tap(.space)
      XCTAssertEqual(target.text, "a--b'c\" teh omw   ", "\(label): no space is held back")
    }
    let text = KeyboardLayout(width: 393)
    XCTAssertEqual(KeyboardLayout(width: 393, field: .literal).keys, text.keys)
  }

  func testAFieldThatBecomesAPasswordIsNoticed() {
    XCTAssertFalse(engine.didSwitchField)
    target.textContentType = .password
    XCTAssertTrue(engine.didSwitchField)
  }
}
