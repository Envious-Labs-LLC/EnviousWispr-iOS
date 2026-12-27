import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

@MainActor
final class DocumentProxyTextTargetTests: XCTestCase {
  private var runningSystemMajorVersion = 0
  private var hosts: [UIInputViewController] = []

  override func setUp() async throws {
    runningSystemMajorVersion = SystemVersion.major
    SystemVersion.major = 27
  }

  override func tearDown() async throws {
    SystemVersion.major = runningSystemMajorVersion
  }

  // MARK: - Case 1: Zero unsafe live proxy reads

  func testZeroUnsafeLiveProxyReadsAcrossInitFieldChangedLayoutAndSwapWindow() async throws {
    let proxy = CountingTextDocumentProxy()
    proxy.text = "hel"
    proxy.cursorIndex = proxy.text.count
    proxy.autocapitalizationType = .sentences
    proxy.autocorrectionType = .default
    proxy.keyboardType = .default
    proxy.returnKeyType = .send
    proxy.enablesReturnKeyAutomatically = true
    proxy.storedDocumentIdentifier = UUID()

    let host = CountingInputViewController(proxy: proxy, needsInputModeSwitchKey: false)
    let view = TypingKeyboardView(host: host, style: KeyboardStyle())
    view.feedback.playClick = {}
    view.traitOverrides.verticalSizeClass = .regular
    view.frame = CGRect(x: 0, y: 0, width: 390, height: view.preferredHeight)

    // Init (`viewDidLoad`) must perform 0 live proxy or needsInputModeSwitchKey reads.
    XCTAssertEqual(proxy.totalGetterReads, 0)
    XCTAssertEqual(host.needsInputModeSwitchKeyReads, 0)
    XCTAssertTrue(view.plane.isHidden)

    // Before first `textChanged()`, `fieldChanged()` (`viewWillAppear`) and `layoutSubviews()`
    // must perform 0 live reads, and Globe defaults to `true` while unknown (`nil`).
    view.fieldChanged()
    view.layoutIfNeeded()
    XCTAssertEqual(proxy.totalGetterReads, 0)
    XCTAssertEqual(host.needsInputModeSwitchKeyReads, 0)
    XCTAssertTrue(view.engine.showsGlobe)
    XCTAssertTrue(view.plane.isHidden)

    // First synchronized `textChanged()` captures the snapshot once inside `_didResetDocumentState`.
    view.textChanged()
    view.layoutIfNeeded()
    XCTAssertFalse(view.plane.isHidden)
    XCTAssertFalse(view.engine.showsGlobe, "needsInputModeSwitchKey == false updates showsGlobe")
    XCTAssertTrue(view.globe.isHidden)
    XCTAssertEqual(host.needsInputModeSwitchKeyReads, 1)
    XCTAssertGreaterThan(proxy.totalGetterReads, 0)

    await finishSuggestions(view)
    proxy.resetCounts()
    host.needsInputModeSwitchKeyReads = 0

    // Subsequent `fieldChanged()` and `layoutSubviews()` use the snapshot only (0 live proxy reads).
    view.fieldChanged()
    view.layoutIfNeeded()
    XCTAssertEqual(proxy.totalGetterReads, 0)
    XCTAssertEqual(host.needsInputModeSwitchKeyReads, 0)

    // During UIKit's `[textWillChange, textDidChange]` swap window (`isHostUpdating == true`),
    // `fieldChanged()`, `layoutSubviews()`, and an async `suggestionWorker` completion firing while
    // `isHostUpdating == true` must perform 0 live proxy reads.
    view.engine.refreshSuggestions()
    proxy.resetCounts()
    host.needsInputModeSwitchKeyReads = 0
    view.textWillChange()
    view.fieldChanged()
    view.layoutIfNeeded()
    await finishSuggestions(view)
    XCTAssertEqual(proxy.totalGetterReads, 0)
    XCTAssertEqual(host.needsInputModeSwitchKeyReads, 0)

    // Completing `textChanged()` refreshes the snapshot once and closes the swap window.
    view.textChanged()
    XCTAssertEqual(host.needsInputModeSwitchKeyReads, 1)
    XCTAssertGreaterThan(proxy.totalGetterReads, 0)
  }

  // MARK: - What the keyboard knows of the box, for words dictated outside it

  func testClosingEmojiSearchReadsTheFieldAgain() {
    let proxy = CountingTextDocumentProxy()
    proxy.storedDocumentIdentifier = UUID()
    let host = CountingInputViewController(proxy: proxy, needsInputModeSwitchKey: false)
    hosts.append(host)
    let view = TypingKeyboardView(host: host, style: KeyboardStyle())
    view.feedback.playClick = {}
    view.textChanged()
    view.frame = CGRect(x: 0, y: 0, width: 390, height: view.preferredHeight)
    view.openEmojiPanel()
    view.beginEmojiSearch()
    XCTAssertTrue(view.reportedField.isPrivate)

    var privateAtTouch: [Bool] = []
    view.onTouch = { [weak view] in privateAtTouch.append(view?.reportedField.isPrivate ?? true) }
    view.endEmojiSearch()
    XCTAssertEqual(privateAtTouch, [false])
  }

  // MARK: - Case 2: ~0.3s plain-defaults fallback

  func testPlainDefaultsFallbackUnhidesWithLettersAndGlobeThenSwitchesToNumberPad() {
    let proxy = CountingTextDocumentProxy()
    proxy.keyboardType = .numberPad

    let host = CountingInputViewController(proxy: proxy, needsInputModeSwitchKey: true)
    let view = TypingKeyboardView(host: host, style: KeyboardStyle())
    view.feedback.playClick = {}
    view.traitOverrides.verticalSizeClass = .regular
    view.initialStateFallbackDelay = 0.02
    view.frame = CGRect(x: 0, y: 0, width: 390, height: view.preferredHeight)

    view.fieldChanged()
    view.layoutIfNeeded()

    let fallbackUnhid = expectation(description: "plain defaults fallback unhid plane")
    var didFulfill = false
    let originalOnChange = view.engine.onChange
    view.engine.onChange = { [weak view] in
      originalOnChange?()
      DispatchQueue.main.async {
        if !didFulfill, view?.plane.isHidden == false {
          didFulfill = true
          fallbackUnhid.fulfill()
        }
      }
    }

    view.appeared()

    XCTAssertTrue(view.plane.isHidden)
    XCTAssertEqual(proxy.totalGetterReads, 0)
    XCTAssertEqual(host.needsInputModeSwitchKeyReads, 0)

    // deadline-fallback: bound the signal wait for `applyFallbackDefaults()` unhiding `plane`.
    wait(for: [fallbackUnhid], timeout: 2.0)
    view.engine.onChange = originalOnChange
    view.layoutIfNeeded()

    XCTAssertFalse(view.plane.isHidden)
    XCTAssertEqual(view.engine.layout.layer, .letters)
    XCTAssertFalse(view.engine.layout.isNumberPad)
    XCTAssertTrue(view.engine.showsGlobe)
    XCTAssertFalse(view.globe.isHidden)
    XCTAssertEqual(proxy.totalGetterReads, 0)
    XCTAssertEqual(host.needsInputModeSwitchKeyReads, 0)

    // When UIKit finally delivers `textChanged()` with `.numberPad`, real traits replace defaults.
    view.textChanged()
    view.layoutIfNeeded()
    XCTAssertFalse(view.plane.isHidden)
    XCTAssertTrue(view.engine.layout.isNumberPad)
  }

  func testHeldDeleteRepeatStopsWhenFirstTextChangedArrivesAfterFallback() {
    let proxy = CountingTextDocumentProxy()
    proxy.text = "hello world"
    proxy.cursorIndex = proxy.text.count

    let host = CountingInputViewController(proxy: proxy, needsInputModeSwitchKey: true)
    let view = TypingKeyboardView(host: host, style: KeyboardStyle())
    view.feedback.playClick = {}
    view.traitOverrides.verticalSizeClass = .regular
    view.initialStateFallbackDelay = 0.02
    view.frame = CGRect(x: 0, y: 0, width: 390, height: view.preferredHeight)

    view.fieldChanged()
    view.layoutIfNeeded()

    let fallbackUnhid = expectation(description: "fallback unhid plane before delete hold")
    var didFulfillFallback = false
    let originalOnChange = view.engine.onChange
    view.engine.onChange = { [weak view] in
      originalOnChange?()
      DispatchQueue.main.async {
        if !didFulfillFallback, view?.plane.isHidden == false {
          didFulfillFallback = true
          fallbackUnhid.fulfill()
        }
      }
    }

    view.appeared()
    // deadline-fallback: bound the signal wait for `applyFallbackDefaults()` unhiding `plane`.
    wait(for: [fallbackUnhid], timeout: 2.0)
    view.engine.onChange = originalOnChange
    view.layoutIfNeeded()

    let deleteKey = view.engine.layout.key(.delete)!
    let deletePoint = CGPoint(x: deleteKey.frame.midX, y: deleteKey.frame.midY)
    view.plane.began(id: 1, sample: TouchSample(point: deletePoint, timestamp: 1.0))

    let repeatTicked = expectation(description: "delete repeat timer ticked")
    var repeatTicks = 0
    var didFulfillRepeat = false
    view.onEdit = {
      repeatTicks += 1
      if !didFulfillRepeat, repeatTicks >= 2 {
        didFulfillRepeat = true
        repeatTicked.fulfill()
      }
    }
    // deadline-fallback: wait for `deleteTimer` repeat ticks via `onEdit` signal.
    wait(for: [repeatTicked], timeout: 2.0)
    view.onEdit = nil
    XCTAssertLessThan(proxy.text.count, "hello world".count)

    // Deliver the first `textChanged()` while Delete is still held down.
    view.textChanged()
    let textAtTextChanged = proxy.text
    let writesAtTextChanged = proxy.deleteBackwardWrites
    XCTAssertTrue(view.engine.touches.isEmpty)
    XCTAssertNil(view.plane.deleteSwipe)

    view.plane.ended(id: 1, sample: TouchSample(point: deletePoint, timestamp: 2.0))
    // settle: confirm no orphaned `deleteTimer` ticks fire across 2x `repeatInterval` after cancel.
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))

    XCTAssertEqual(proxy.text, textAtTextChanged)
    XCTAssertEqual(proxy.deleteBackwardWrites, writesAtTextChanged)
  }

  // MARK: - Case 3: endEmojiSearch() field-switch fix

  func testEndEmojiSearchUpdatesEmojiKeyAndSuggestionsAfterSwitchingToEmailField() {
    let proxy = CountingTextDocumentProxy()
    proxy.keyboardType = .default

    let host = CountingInputViewController(proxy: proxy, needsInputModeSwitchKey: true)
    let view = TypingKeyboardView(host: host, style: KeyboardStyle())
    view.feedback.playClick = {}
    view.traitOverrides.verticalSizeClass = .regular
    view.frame = CGRect(x: 0, y: 0, width: 390, height: view.preferredHeight)

    view.textChanged()
    view.layoutIfNeeded()
    XCTAssertTrue(view.engine.showsEmoji)
    XCTAssertTrue(view.showsEmojiSuggestions)
    XCTAssertNotNil(view.engine.layout.key(.emoji))

    view.openEmojiPanel()
    view.beginEmojiSearch()
    XCTAssertNotNil(view.emojiPanel)

    // Switch field to `.emailAddress` while emoji search is open.
    proxy.keyboardType = .emailAddress
    view.textChanged()

    view.endEmojiSearch()
    view.closeEmojiPanel()
    view.layoutIfNeeded()

    XCTAssertFalse(view.engine.showsEmoji)
    XCTAssertFalse(view.showsEmojiSuggestions)
    XCTAssertNil(view.engine.layout.key(.emoji))
  }

  // MARK: - Case 4: Dictation currentDocumentIdentifier safety

  func testCurrentDocumentIdentifierIsNilBeforeSnapshotAndDuringHostUpdateWindow() {
    let proxy = CountingTextDocumentProxy()
    let fieldA = UUID()
    let fieldB = UUID()
    proxy.storedDocumentIdentifier = fieldA

    let host = CountingInputViewController(proxy: proxy, needsInputModeSwitchKey: true)
    let view = TypingKeyboardView(host: host, style: KeyboardStyle())
    view.feedback.playClick = {}

    // Before first snapshot: nil.
    XCTAssertNil(view.currentDocumentIdentifier)

    // After first synchronized snapshot: UUID A.
    view.textChanged()
    XCTAssertEqual(view.currentDocumentIdentifier, fieldA)

    // During `[textWillChange, textDidChange]` swap window: nil so `fieldA == current` is false.
    proxy.storedDocumentIdentifier = fieldB
    view.textWillChange()
    XCTAssertNil(view.currentDocumentIdentifier)
    XCTAssertFalse(fieldA == view.currentDocumentIdentifier)

    // After `textChanged()`: UUID B.
    view.textChanged()
    XCTAssertEqual(view.currentDocumentIdentifier, fieldB)
  }

  /// The learning dictionary watches the box. iOS does not report a keyboard's own typing, so
  /// what it last reported says nothing about what the person has typed since.
  func testTheWatchedBoxHoldsWhatTheKeysTypedBeforeIOSReportsIt() {
    let proxy = CountingTextDocumentProxy()
    proxy.storedDocumentIdentifier = UUID()
    let host = CountingInputViewController(proxy: proxy, needsInputModeSwitchKey: false)
    hosts.append(host)
    let view = TypingKeyboardView(host: host, style: KeyboardStyle())
    view.feedback.playClick = {}
    view.textChanged()

    view.insert({ _ in "ask Saurabh" }, spacing: { _, _ in false })

    var whole = ""
    view.withReportedField { whole = view.boxNow.whole }
    XCTAssertEqual(view.boxNow.whole, "ask Saurabh")
    print("BOX reported [\(view.reportedText.before)] within a report [\(whole)]")
    XCTAssertEqual(view.reportedText.before, "", "iOS has not reported the typing")
  }

  // MARK: - Case 5: Before vs After live proxy read counts (1 letter, 1 space, 1 swipe)

  func testBeforeVsAfterLiveProxyReadCountsForLetterSpaceAndSwipe() throws {
    let model = try XCTUnwrap(TypingDecoderModel.bundled)

    func makeSwipePoints(on view: TypingKeyboardView, word: String) -> [CGPoint] {
      SwipePath.through(word, keys: view.engine.swipeKeys)
    }

    func runGestureSequence(
      on view: TypingKeyboardView,
      proxy: CountingTextDocumentProxy,
      prepare: () -> Void
    ) -> (letter: ReadProbe, space: ReadProbe, swipe: ReadProbe) {
      prepare()

      proxy.resetCounts()
      let letterKey = view.engine.layout.key(.character("a"))!
      let letterPoint = CGPoint(x: letterKey.frame.midX, y: letterKey.frame.midY)
      view.plane.began(id: 1, sample: TouchSample(point: letterPoint, timestamp: 1.0))
      view.plane.ended(id: 1, sample: TouchSample(point: letterPoint, timestamp: 1.05))
      let letterProbe = proxy.snapshotReads()

      proxy.resetCounts()
      let spaceKey = view.engine.layout.key(.space)!
      let spacePoint = CGPoint(x: spaceKey.frame.midX, y: spaceKey.frame.midY)
      view.plane.began(id: 2, sample: TouchSample(point: spacePoint, timestamp: 1.2))
      view.plane.ended(id: 2, sample: TouchSample(point: spacePoint, timestamp: 1.25))
      let spaceProbe = proxy.snapshotReads()

      proxy.resetCounts()
      XCTAssertNotNil(view.plane.swipe)
      XCTAssertTrue(view.engine.letterOdds === model)
      let points = makeSwipePoints(on: view, word: "hello")
      view.plane.began(id: 3, sample: TouchSample(point: points[0], timestamp: 1.4))
      for (idx, pt) in points.dropFirst().enumerated() {
        view.plane.moved(
          id: 3, sample: TouchSample(point: pt, timestamp: 1.4 + Double(idx + 1) * 0.01))
      }
      view.plane.ended(
        id: 3,
        sample: TouchSample(point: points[points.count - 1], timestamp: 1.4 + 0.3))
      let swipeProbe = proxy.snapshotReads()

      return (letterProbe, spaceProbe, swipeProbe)
    }

    // BEFORE baseline: uncached direct `KeyboardTextTarget` forwarding every trait and context
    // getter directly to `UITextDocumentProxy` without Snapshot or `withLiveContextCache`.
    let beforeProxy = CountingTextDocumentProxy()
    beforeProxy.text = "th"
    beforeProxy.cursorIndex = beforeProxy.text.count
    beforeProxy.autocapitalizationType = .sentences
    beforeProxy.autocorrectionType = .default
    beforeProxy.keyboardType = .default
    beforeProxy.storedDocumentIdentifier = UUID()
    let beforeTarget = UncachedDirectProxyTextTarget(beforeProxy)
    let beforeView = TypingKeyboardView(target: beforeTarget, style: KeyboardStyle())
    beforeView.feedback.playClick = {}
    beforeView.traitOverrides.verticalSizeClass = .regular
    beforeView.frame = CGRect(x: 0, y: 0, width: 390, height: beforeView.preferredHeight)
    beforeView.layoutIfNeeded()
    let before = runGestureSequence(on: beforeView, proxy: beforeProxy) {}

    // AFTER: production `TypingKeyboardView(host:)` with synchronized `DocumentProxyTextTarget`
    // snapshot traits + per-phase `withLiveContextCache`.
    let afterProxy = CountingTextDocumentProxy()
    afterProxy.text = "th"
    afterProxy.cursorIndex = afterProxy.text.count
    afterProxy.autocapitalizationType = .sentences
    afterProxy.autocorrectionType = .default
    afterProxy.keyboardType = .default
    afterProxy.storedDocumentIdentifier = UUID()
    let afterHost = CountingInputViewController(proxy: afterProxy, needsInputModeSwitchKey: true)
    let afterView = TypingKeyboardView(host: afterHost, style: KeyboardStyle())
    afterView.feedback.playClick = {}
    afterView.traitOverrides.verticalSizeClass = .regular
    afterView.frame = CGRect(x: 0, y: 0, width: 390, height: afterView.preferredHeight)
    let after = runGestureSequence(on: afterView, proxy: afterProxy) {
      afterView.textChanged()
      afterView.layoutIfNeeded()
    }

    print(
      "PROBE_COUNTS: "
        + "letter: before=\(before.letter.total) after=\(after.letter.total) (\(after.letter.detail)) | "
        + "space: before=\(before.space.total) after=\(after.space.total) (\(after.space.detail)) | "
        + "swipe: before=\(before.swipe.total) after=\(after.swipe.total) (\(after.swipe.detail))"
    )

    XCTAssertEqual(beforeProxy.text, "that hello")
    XCTAssertEqual(afterProxy.text, "that hello")
    XCTAssertLessThan(after.letter.total, before.letter.total)
    XCTAssertLessThan(after.space.total, before.space.total)
    XCTAssertLessThan(after.swipe.total, before.swipe.total)
    XCTAssertEqual(after.letter.traitReads, 0)
    XCTAssertEqual(after.space.traitReads, 0)
    XCTAssertEqual(after.swipe.traitReads, 0)
  }

  private func finishSuggestions(_ view: TypingKeyboardView) async {
    view.engine.suggestionWorker.queue.sync {}
    await Task { @MainActor in }.value
  }
}

// MARK: - Test Doubles

private struct ReadProbe {
  let beforeReads: Int
  let afterReads: Int
  let hasTextReads: Int
  let selectedTextReads: Int
  let traitReads: Int
  let total: Int

  var detail: String {
    "before=\(beforeReads),after=\(afterReads),hasText=\(hasTextReads),selected=\(selectedTextReads),traits=\(traitReads)"
  }
}

private final class CountingInputViewController: UIInputViewController {
  private let mockProxy: CountingTextDocumentProxy
  private var mockNeedsInputModeSwitchKey: Bool
  var needsInputModeSwitchKeyReads = 0

  init(proxy: CountingTextDocumentProxy, needsInputModeSwitchKey: Bool) {
    self.mockProxy = proxy
    self.mockNeedsInputModeSwitchKey = needsInputModeSwitchKey
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override var textDocumentProxy: any UITextDocumentProxy { mockProxy }

  override var needsInputModeSwitchKey: Bool {
    needsInputModeSwitchKeyReads += 1
    return mockNeedsInputModeSwitchKey
  }
}

private final class CountingTextDocumentProxy: NSObject, UITextDocumentProxy {
  var text: String = "" {
    didSet {
      cursorIndex = min(cursorIndex, text.count)
    }
  }
  var cursorIndex: Int = 0
  var hidesAfterText = false
  var selectedTextValue: String?
  var storedDocumentIdentifier: UUID?

  private var storedAutocapitalizationType: UITextAutocapitalizationType = .sentences
  private var storedAutocorrectionType: UITextAutocorrectionType = .default
  private var storedKeyboardType: UIKeyboardType = .default
  private var storedReturnKeyType: UIReturnKeyType = .default
  private var storedEnablesReturnKeyAutomatically = false
  private var storedKeyboardAppearance: UIKeyboardAppearance = .default
  private var storedTextContentType: UITextContentType?
  private var storedIsSecureTextEntry = false
  private var storedSmartQuotesType: UITextSmartQuotesType = .default
  private var storedSmartDashesType: UITextSmartDashesType = .default

  // Read counters
  private(set) var documentContextBeforeInputReads = 0
  private(set) var documentContextAfterInputReads = 0
  private(set) var hasTextReads = 0
  private(set) var selectedTextReads = 0
  private(set) var documentIdentifierReads = 0
  private(set) var autocapitalizationTypeReads = 0
  private(set) var autocorrectionTypeReads = 0
  private(set) var keyboardTypeReads = 0
  private(set) var returnKeyTypeReads = 0
  private(set) var enablesReturnKeyAutomaticallyReads = 0
  private(set) var keyboardAppearanceReads = 0
  private(set) var textContentTypeReads = 0
  private(set) var isSecureTextEntryReads = 0
  private(set) var smartQuotesTypeReads = 0
  private(set) var smartDashesTypeReads = 0

  // Write counters
  private(set) var insertTextWrites = 0
  private(set) var deleteBackwardWrites = 0
  private(set) var adjustTextPositionWrites = 0

  var traitGetterReads: Int {
    documentIdentifierReads
      + autocapitalizationTypeReads
      + autocorrectionTypeReads
      + keyboardTypeReads
      + returnKeyTypeReads
      + enablesReturnKeyAutomaticallyReads
      + keyboardAppearanceReads
      + textContentTypeReads
      + isSecureTextEntryReads
      + smartQuotesTypeReads
      + smartDashesTypeReads
  }

  var totalGetterReads: Int {
    documentContextBeforeInputReads
      + documentContextAfterInputReads
      + hasTextReads
      + selectedTextReads
      + traitGetterReads
  }

  func resetCounts() {
    documentContextBeforeInputReads = 0
    documentContextAfterInputReads = 0
    hasTextReads = 0
    selectedTextReads = 0
    documentIdentifierReads = 0
    autocapitalizationTypeReads = 0
    autocorrectionTypeReads = 0
    keyboardTypeReads = 0
    returnKeyTypeReads = 0
    enablesReturnKeyAutomaticallyReads = 0
    keyboardAppearanceReads = 0
    textContentTypeReads = 0
    isSecureTextEntryReads = 0
    smartQuotesTypeReads = 0
    smartDashesTypeReads = 0
    insertTextWrites = 0
    deleteBackwardWrites = 0
    adjustTextPositionWrites = 0
  }

  func snapshotReads() -> ReadProbe {
    ReadProbe(
      beforeReads: documentContextBeforeInputReads,
      afterReads: documentContextAfterInputReads,
      hasTextReads: hasTextReads,
      selectedTextReads: selectedTextReads,
      traitReads: traitGetterReads,
      total: totalGetterReads
    )
  }

  // MARK: UITextDocumentProxy / UIKeyInput

  var documentContextBeforeInput: String? {
    documentContextBeforeInputReads += 1
    let clamped = max(0, min(text.count, cursorIndex))
    return String(text.prefix(clamped))
  }

  var documentContextAfterInput: String? {
    documentContextAfterInputReads += 1
    guard !hidesAfterText else { return nil }
    let clamped = max(0, min(text.count, cursorIndex))
    return String(text.dropFirst(clamped))
  }

  var selectedText: String? {
    selectedTextReads += 1
    return selectedTextValue
  }

  var documentInputMode: UITextInputMode? { nil }

  @objc var documentIdentifier: UUID {
    documentIdentifierReads += 1
    return storedDocumentIdentifier ?? UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
  }

  override func value(forKey key: String) -> Any? {
    if key == "documentIdentifier" {
      let id: UUID? = MainActor.assumeIsolated {
        documentIdentifierReads += 1
        return storedDocumentIdentifier
      }
      return id
    }
    return super.value(forKey: key)
  }

  var hasText: Bool {
    hasTextReads += 1
    return !text.isEmpty
  }

  func insertText(_ inserted: String) {
    insertTextWrites += 1
    let clamped = max(0, min(text.count, cursorIndex))
    let idx = text.index(text.startIndex, offsetBy: clamped)
    text.insert(contentsOf: inserted, at: idx)
    cursorIndex = clamped + inserted.count
  }

  func deleteBackward() {
    deleteBackwardWrites += 1
    let clamped = max(0, min(text.count, cursorIndex))
    guard clamped > 0 else { return }
    let removeIdx = text.index(text.startIndex, offsetBy: clamped - 1)
    text.remove(at: removeIdx)
    cursorIndex = clamped - 1
  }

  func adjustTextPosition(byCharacterOffset offset: Int) {
    adjustTextPositionWrites += 1
    cursorIndex = max(0, min(text.count, cursorIndex + offset))
  }

  func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
  func unmarkText() {}

  // MARK: UITextInputTraits

  var autocapitalizationType: UITextAutocapitalizationType {
    get {
      autocapitalizationTypeReads += 1
      return storedAutocapitalizationType
    }
    set { storedAutocapitalizationType = newValue }
  }

  var autocorrectionType: UITextAutocorrectionType {
    get {
      autocorrectionTypeReads += 1
      return storedAutocorrectionType
    }
    set { storedAutocorrectionType = newValue }
  }

  var keyboardType: UIKeyboardType {
    get {
      keyboardTypeReads += 1
      return storedKeyboardType
    }
    set { storedKeyboardType = newValue }
  }

  var returnKeyType: UIReturnKeyType {
    get {
      returnKeyTypeReads += 1
      return storedReturnKeyType
    }
    set { storedReturnKeyType = newValue }
  }

  var enablesReturnKeyAutomatically: Bool {
    get {
      enablesReturnKeyAutomaticallyReads += 1
      return storedEnablesReturnKeyAutomatically
    }
    set { storedEnablesReturnKeyAutomatically = newValue }
  }

  var keyboardAppearance: UIKeyboardAppearance {
    get {
      keyboardAppearanceReads += 1
      return storedKeyboardAppearance
    }
    set { storedKeyboardAppearance = newValue }
  }

  var textContentType: UITextContentType! {
    get {
      textContentTypeReads += 1
      return storedTextContentType
    }
    set { storedTextContentType = newValue }
  }

  var isSecureTextEntry: Bool {
    get {
      isSecureTextEntryReads += 1
      return storedIsSecureTextEntry
    }
    set { storedIsSecureTextEntry = newValue }
  }

  var smartQuotesType: UITextSmartQuotesType {
    get {
      smartQuotesTypeReads += 1
      return storedSmartQuotesType
    }
    set { storedSmartQuotesType = newValue }
  }

  var smartDashesType: UITextSmartDashesType {
    get {
      smartDashesTypeReads += 1
      return storedSmartDashesType
    }
    set { storedSmartDashesType = newValue }
  }
}

/// Pre-#66 baseline target: forwards every trait, identifier, and context getter directly to the
/// `UITextDocumentProxy` with no snapshot and no per-phase `withLiveContextCache`.
@MainActor
private final class UncachedDirectProxyTextTarget: KeyboardTextTarget {
  let proxy: CountingTextDocumentProxy

  init(_ proxy: CountingTextDocumentProxy) {
    self.proxy = proxy
  }

  var documentContextBeforeInput: String? { proxy.documentContextBeforeInput }
  var documentContextAfterInput: String? { proxy.documentContextAfterInput }
  var hasText: Bool { proxy.hasText }
  var autocapitalizationType: UITextAutocapitalizationType? { proxy.autocapitalizationType }
  var autocorrectionType: UITextAutocorrectionType? { proxy.autocorrectionType }
  var keyboardType: UIKeyboardType? { proxy.keyboardType }
  var returnKeyType: UIReturnKeyType? { proxy.returnKeyType }
  var enablesReturnKeyAutomatically: Bool? { proxy.enablesReturnKeyAutomatically }
  var keyboardAppearance: UIKeyboardAppearance? { proxy.keyboardAppearance }
  var textContentType: UITextContentType? { proxy.textContentType }
  var isSecureTextEntry: Bool? { proxy.isSecureTextEntry }
  var smartQuotesType: UITextSmartQuotesType? { proxy.smartQuotesType }
  var smartDashesType: UITextSmartDashesType? { proxy.smartDashesType }
  var selectedText: String? { proxy.selectedText }
  var documentIdentifier: UUID? { proxy.value(forKey: "documentIdentifier") as? UUID }

  func insertText(_ text: String) { proxy.insertText(text) }
  func deleteBackward() { proxy.deleteBackward() }
  func adjustTextPosition(byCharacterOffset offset: Int) {
    proxy.adjustTextPosition(byCharacterOffset: offset)
  }
}
