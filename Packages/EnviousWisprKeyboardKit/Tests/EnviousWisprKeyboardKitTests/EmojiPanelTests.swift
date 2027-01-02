import UIKit
import XCTest

@testable import EnviousWisprKeyboardKit

@MainActor
final class EmojiPanelTests: XCTestCase {
  func testTheLettersKeySitsAtTheBarsLeadingEnd() throws {
    let library = try XCTUnwrap(EmojiLibrary.bundled())
    let panel = EmojiPanelView(library: library, usage: EmojiUsage())
    panel.frame = CGRect(x: 0, y: 0, width: 402, height: 306)
    panel.fill(before: "pizza ")
    panel.layoutIfNeeded()
    let letters = try XCTUnwrap(
      panel.subviews.first {
        $0.accessibilityLabel == String(localized: "Letters", bundle: .keyboardKit)
      })
    let keyWidth = min(
      44,
      KeyboardLayout.letterWidth(
        innerWidth: panel.bounds.width - 2 * panel.horizontalInset,
        metrics: panel.metrics
      ) * KeyboardLayout.bottomSwitchWidthRatio)
    XCTAssertEqual(letters.frame.minX, panel.horizontalInset + panel.metrics.side, accuracy: 0.5)
    XCTAssertEqual(letters.frame.width, keyWidth, accuracy: 0.5)
  }

  /// Moving on to a field that takes no emoji closes the panel and shows that field's keys, as iOS
  /// leaves its own emoji keyboard there. In another text field the panel stays.
  func testThePanelClosesWhenTheNextFieldTakesNoEmoji() {
    for (keyboard, stays) in [
      (UIKeyboardType.emailAddress, false), (.numberPad, false), (.default, true),
    ] {
      let target = FixtureTextTarget()
      target.documentIdentifier = UUID()
      let view = TypingKeyboardView.upright(target)
      view.frame = CGRect(x: 0, y: 0, width: 402, height: view.preferredHeight)
      view.fieldChanged()
      view.openEmoji()
      XCTAssertNotNil(view.emojiPanel)
      target.documentIdentifier = UUID()
      target.keyboardType = keyboard
      view.textChanged()
      XCTAssertEqual(view.emojiPanel != nil, stays, "\(keyboard.rawValue)")
      XCTAssertEqual(view.plane.isHidden, stays, "\(keyboard.rawValue)")
    }
  }

  /// iOS hands a keyboard extension only the touches that land on something its layers draw, so
  /// a touch between two emoji, between two rows or beside a category icon used to reach nothing:
  /// a swipe started there did nothing and a glide couldn't be caught.
  /// Every point of the open panel, and of the search's results row, is drawn on, if invisibly.
  func testEveryPointOfThePanelAndTheSearchResultsTakesTouches() throws {
    let view = TypingKeyboardView.upright(FixtureTextTarget())
    view.frame = CGRect(x: 0, y: 0, width: 402, height: view.preferredHeight)
    view.layoutIfNeeded()
    view.openEmoji()
    let panel = try XCTUnwrap(view.emojiPanel)
    panel.layoutIfNeeded()
    assertDrawnEverywhere(panel, "the panel")

    view.openEmoji(search: "cat")
    let results = try XCTUnwrap(view.emojiResults)
    results.layoutIfNeeded()
    assertDrawnEverywhere(results, "the search's results")
  }

  /// Every point 4 pt apart in `view` lies on a layer that draws (a fill or contents), as iOS
  /// needs before it routes a touch there to the keyboard.
  private func assertDrawnEverywhere(
    _ view: UIView, _ what: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    func draws(_ layer: CALayer, at point: CGPoint) -> Bool {
      guard !layer.isHidden, layer.opacity > 0, layer.bounds.contains(point) else { return false }
      if (layer.backgroundColor?.alpha ?? 0) > 0 || layer.contents != nil { return true }
      return (layer.sublayers ?? []).contains { draws($0, at: $0.convert(point, from: layer)) }
    }
    var missed: [CGPoint] = []
    for x in stride(from: CGFloat(1), to: view.bounds.width, by: 4) {
      for y in stride(from: CGFloat(1), to: view.bounds.height, by: 4)
      where !draws(view.layer, at: CGPoint(x: x, y: y)) {
        missed.append(CGPoint(x: x, y: y))
      }
    }
    XCTAssertTrue(
      missed.isEmpty, "\(what): \(missed.count) points draw nothing, as \(missed.prefix(3))",
      file: file, line: line)
  }

  /// The search leaves the grid where it was: its first column stood a few points past the edge.
  func testTheGridStandsWhereItWasAfterASearch() throws {
    let view = TypingKeyboardView.upright(FixtureTextTarget())
    view.frame = CGRect(x: 0, y: 0, width: 402, height: view.preferredHeight)
    view.openEmoji()
    let grid = try XCTUnwrap(
      view.emojiPanel?.subviews.compactMap { $0 as? UICollectionView }.first)
    let maxX = grid.contentSize.width - grid.bounds.width
    XCTAssertGreaterThan(maxX, 700)
    for x in [0, 700] as [CGFloat] {
      grid.contentOffset.x = x
      view.openEmoji(search: "dog")
      view.endEmojiSearch()
      // iOS takes the search's room away a moment later.
      view.layoutIfNeeded()
      grid.layoutIfNeeded()
      view.frame.size.height = view.preferredHeight
      view.layoutIfNeeded()
      grid.layoutIfNeeded()
      XCTAssertEqual(grid.contentOffset.x, x, accuracy: 0.5)
      let headers = grid.visibleSupplementaryViews(
        ofKind: UICollectionView.elementKindSectionHeader
      ).compactMap { $0 as? EmojiSectionHeader }
      let first = try XCTUnwrap(headers.min { $0.frame.minX < $1.frame.minX })
      XCTAssertGreaterThanOrEqual(first.frame.minX + first.shift, x, "its name is in view")
    }
  }

  /// Frequently used fills the landscape grid's three rows, the phone turned before the panel
  /// opens or during a search.
  func testFrequentlyUsedFillsTheRowsOfATurnedPhone() throws {
    for turnsInSearch in [false, true] {
      let view = TypingKeyboardView.upright(FixtureTextTarget())
      view.frame = CGRect(x: 0, y: 0, width: 402, height: view.preferredHeight)
      view.layoutIfNeeded()
      if turnsInSearch { view.openEmoji(search: "dog") }
      view.traitOverrides.verticalSizeClass = .compact
      view.updateTraitsIfNeeded()
      view.frame = CGRect(x: 0, y: 0, width: 874, height: view.preferredHeight)
      view.layoutIfNeeded()
      if turnsInSearch { view.endEmojiSearch() } else { view.openEmoji() }
      view.layoutIfNeeded()
      let panel = try XCTUnwrap(view.emojiPanel)
      XCTAssertEqual(panel.gridRows, 3)
      XCTAssertEqual(panel.sections[0].entries.count, 24, "in a search: \(turnsInSearch)")
    }
  }

  func testDefaultGlyphRendererBoundsAndPurge() throws {
    let library = try XCTUnwrap(EmojiLibrary.bundled())
    let renderer = EmojiGlyphRenderer()
    XCTAssertEqual(renderer.byteLimit, 1 << 20)
    XCTAssertEqual(renderer.rendersPerFont, 12)
    for entry in library.entries.prefix(25) {
      XCTAssertNotNil(renderer.glyph(for: entry.emoji, size: 29, scale: 3))
      XCTAssertLessThanOrEqual(renderer.cachedBytes, 1 << 20)
    }
    XCTAssertGreaterThanOrEqual(renderer.fontsMade, 2)
    renderer.purge()
    XCTAssertEqual(renderer.cachedBytes, 0)
    XCTAssertEqual(renderer.cachedCount, 0)
  }

  func testSearchReleasesPanelBitmapsAndRestoresOnEnd() throws {
    let view = TypingKeyboardView.upright(FixtureTextTarget())
    view.frame = CGRect(x: 0, y: 0, width: 402, height: view.preferredHeight)
    view.layoutIfNeeded()
    view.plane.setNeedsDisplay()
    view.plane.layer.display()
    XCTAssertNotNil(view.plane.layer.contents)
    view.openEmoji()
    let panel = try XCTUnwrap(view.emojiPanel)
    panel.layoutIfNeeded()
    XCTAssertGreaterThan(panel.glyphs.cachedCount, 0)
    XCTAssertTrue(view.plane.isHidden)
    XCTAssertNil(view.plane.layer.contents)

    let grid = try XCTUnwrap(
      panel.subviews.compactMap { $0 as? UICollectionView }.first {
        !($0.superview is EmojiRowView)
      })
    grid.layoutIfNeeded()
    XCTAssertTrue(grid.visibleCells.contains { ($0 as? EmojiCell)?.emoji != nil })

    view.openEmoji(search: "cat")
    XCTAssertTrue(panel.isHidden)
    XCTAssertFalse(view.plane.isHidden)
    XCTAssertTrue(grid.visibleCells.allSatisfy { ($0 as? EmojiCell)?.emoji == nil })

    view.endEmojiSearch()
    panel.layoutIfNeeded()
    grid.layoutIfNeeded()
    XCTAssertFalse(panel.isHidden)
    XCTAssertTrue(view.plane.isHidden)
    XCTAssertTrue(grid.visibleCells.contains { ($0 as? EmojiCell)?.emoji != nil })
  }

  /// The panel opened and closed after a dictation leaves the space before the next word.
  func testClosingThePanelKeepsTheSpaceHeldAfterADictation() {
    let target = FixtureTextTarget()
    let view = TypingKeyboardView.upright(target)
    view.frame = CGRect(x: 0, y: 0, width: 402, height: view.preferredHeight)
    view.fieldChanged()
    view.layoutIfNeeded()
    view.insert({ _ in "One." }, spacing: { _, _ in true })
    // As the keyboard does once iOS has said which field the words went into.
    view.forgetOwnTyping()
    view.holdSpaceAgain(spacing: { _, _ in true })
    XCTAssertTrue(view.engine.isUppercase)
    view.openEmoji()
    view.closeEmojiPanel()
    XCTAssertTrue(view.engine.isUppercase)
    let a = view.engine.layout.key(.character("a"))!.frame
    view.engine.touchBegan(id: 1, at: CGPoint(x: a.midX, y: a.midY))
    view.engine.touchEnded(id: 1, at: CGPoint(x: a.midX, y: a.midY))
    XCTAssertEqual(target.text, "One. A")
  }

  // MARK: - EmojiUsage Persistence

  func testEmojiUsagePersistsCountsAndTonesAndRestoresMonotonicPicks() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("emoji-usage-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("emoji-usage.json")

    let first = EmojiUsage(storageURL: url)
    XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    first.record("🍕")
    first.record("🔥")
    first.record("🔥")
    first.setTone(3, for: "👍")
    first.flush()
    XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

    let second = EmojiUsage(storageURL: url)
    XCTAssertEqual(second.ranked().map(\.emoji), ["🔥", "🍕"])
    XCTAssertEqual(second.tone(for: "👍"), 3)
    // `picks` restored monotonically so a new count-1 pick outranks earlier count-1 picks.
    second.record("☕")
    XCTAssertEqual(second.ranked().map(\.emoji), ["🔥", "☕", "🍕"])
    second.setTone(0, for: "👍")
    second.flush()

    let third = EmojiUsage(storageURL: url)
    XCTAssertEqual(third.ranked().map(\.emoji), ["🔥", "☕", "🍕"])
    XCTAssertEqual(third.tone(for: "👍"), 0)
  }

  func testEmojiUsageLazyLoadsOnlyOnFirstReadOrMutation() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("emoji-lazy-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("emoji-usage.json")

    let seed = EmojiUsage(storageURL: url)
    seed.record("🍕")
    seed.flush()

    let lazyUsage = EmojiUsage(storageURL: url)

    // Overwrite disk after `init`: if `init` had loaded eagerly, `ranked()` would show "🍕".
    let updated = EmojiUsage(storageURL: url)
    updated.record("🔥")
    updated.flush()

    XCTAssertEqual(lazyUsage.ranked().map(\.emoji), ["🔥", "🍕"])
  }

  func testEmojiUsageEnforcesUsesAndTonesCapsInMemoryAndOnDisk() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("emoji-caps-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("emoji-usage.json")

    let usage = EmojiUsage(storageURL: url)
    usage.record("🍕")
    usage.record("🍕")
    for index in 0..<70 {
      usage.record("u\(index)")
    }
    for index in 0..<140 {
      usage.setTone((index % 5) + 1, for: "t\(index)")
    }

    let inMemoryRanked = usage.ranked(limit: 100).map(\.emoji)
    XCTAssertEqual(inMemoryRanked.count, EmojiUsage.maxUses)
    XCTAssertTrue(inMemoryRanked.contains("🍕"))
    XCTAssertTrue(inMemoryRanked.contains("u69"))
    XCTAssertFalse(inMemoryRanked.contains("u0"))
    XCTAssertEqual(usage.tone(for: "t0"), 0)
    XCTAssertEqual(usage.tone(for: "t139"), (139 % 5) + 1)

    usage.flush()
    let data = try Data(contentsOf: url)
    XCTAssertLessThan(data.count, 6144)

    let reloaded = EmojiUsage(storageURL: url)
    let reloadedRanked = reloaded.ranked(limit: 100).map(\.emoji)
    XCTAssertEqual(reloadedRanked.count, EmojiUsage.maxUses)
    XCTAssertTrue(reloadedRanked.contains("🍕"))
    XCTAssertTrue(reloadedRanked.contains("u69"))
    XCTAssertFalse(reloadedRanked.contains("u0"))
    let survivingTones = (0..<140).filter { reloaded.tone(for: "t\($0)") > 0 }
    XCTAssertEqual(survivingTones.count, EmojiUsage.maxTones)
    XCTAssertEqual(reloaded.tone(for: "t0"), 0)
    XCTAssertEqual(reloaded.tone(for: "t139"), (139 % 5) + 1)
  }

  func testEmojiUsageRecoversFromCorruptJSONAndIgnoresInvalidEntries() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("emoji-corrupt-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("emoji-usage.json")

    try Data("corrupt{json".utf8).write(to: url, options: .atomic)
    let recovered = EmojiUsage(storageURL: url)
    XCTAssertTrue(recovered.ranked().isEmpty)
    XCTAssertEqual(recovered.tone(for: "👍"), 0)
    recovered.record("☕")
    recovered.setTone(5, for: "👍")
    recovered.setTone(9, for: "🤷")
    recovered.flush()

    let afterRecovery = EmojiUsage(storageURL: url)
    XCTAssertEqual(afterRecovery.ranked().map(\.emoji), ["☕"])
    XCTAssertEqual(afterRecovery.tone(for: "👍"), 5)
    XCTAssertEqual(afterRecovery.tone(for: "🤷"), 0)
  }

  func testEmojiUsageCoalescesWritesAndDefaultTestViewRemainsInMemoryOnly() async throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("emoji-coalesce-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("emoji-usage.json")

    let usage = EmojiUsage(storageURL: url)
    usage.writeDebounceInterval = 0.02
    usage.record("🍕")
    usage.record("🔥")
    usage.setTone(4, for: "👍")
    XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

    let wrote = expectation(description: "coalesced EmojiUsage write flushed")
    // test-fixture-timer: wait for `writeDebounceInterval` coalesced write to create file on disk
    let checkTimer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { timer in
      if FileManager.default.fileExists(atPath: url.path) {
        timer.invalidate()
        wrote.fulfill()
      }
    }
    defer { checkTimer.invalidate() }
    // deadline-fallback: bound wait for coalesced EmojiUsage write timer
    await fulfillment(of: [wrote], timeout: 2.0)

    let reloaded = EmojiUsage(storageURL: url)
    XCTAssertEqual(reloaded.ranked().map(\.emoji), ["🔥", "🍕"])
    XCTAssertEqual(reloaded.tone(for: "👍"), 4)

    let testView = TypingKeyboardView.upright(FixtureTextTarget())
    testView.emojiUsage.record("🍕")
    testView.emojiUsage.flush()
    XCTAssertEqual(testView.emojiUsage.ranked().map(\.emoji), ["🍕"])
  }

  // MARK: - Live Typing Options Reload

  func testTypingOptionsReloadMidSessionPreservesContextAndSkipsProxyBeforeSnapshot() async throws {
    let proxy = OptionsTestDocumentProxy()
    proxy.text = "hi. "
    proxy.autocapitalizationType = .sentences
    let host = OptionsTestHostController(proxy: proxy)
    let view = TypingKeyboardView(host: host, style: KeyboardStyle())
    view.feedback.playClick = {}
    view.frame = CGRect(x: 0, y: 0, width: 402, height: view.preferredHeight)
    view.layoutIfNeeded()

    // Before initial snapshot (`hasSnapshot == false`), changing `options` performs 0 proxy reads.
    view.options = TypingOptions(autocorrects: false, capitalizes: false, vibrates: true)
    XCTAssertEqual(proxy.getterReads, 0)
    XCTAssertFalse(view.engine.options.autocorrects)
    XCTAssertNotNil(view.feedback.ticks)

    // Snapshot arrives: `capitalizes: false` leaves shift off even at sentence boundary.
    view.textChanged()
    XCTAssertEqual(view.engine.shift.state, .off)

    // During UIKit's `[textWillChange, textDidChange]` swap window (`isHostUpdating == true`),
    // changing `options` must also perform 0 proxy reads.
    proxy.getterReads = 0
    view.textWillChange()
    view.options = TypingOptions(autocorrects: true, capitalizes: true, vibrates: false)
    XCTAssertEqual(proxy.getterReads, 0)
    XCTAssertNil(view.feedback.ticks)
    view.textChanged()

    // Production mid-word repro: snapshot stays at `"hello "` while key-typing `"teh"`, then
    // toggling options off and back on must preserve `"hello teh"` and `"the"` auto-replace.
    proxy.text = "hello "
    view.textChanged()
    view.layoutIfNeeded()
    for (idx, ch) in "teh".enumerated() {
      let key = try XCTUnwrap(view.engine.layout.key(.character(String(ch))))
      let pt = CGPoint(x: key.frame.midX, y: key.frame.midY)
      let t = Double(idx + 1)
      view.plane.began(id: 1, sample: TouchSample(point: pt, timestamp: t))
      view.plane.ended(id: 1, sample: TouchSample(point: pt, timestamp: t + 0.04))
    }
    view.engine.suggestionWorker.queue.sync {}
    await Task { @MainActor in }.value
    XCTAssertEqual(view.engine.typingContext, "hello teh")
    XCTAssertTrue(
      view.engine.suggestions.contains { $0.replacement == "the" && $0.willAutoReplace })

    view.options = TypingOptions(autocorrects: false, capitalizes: false, vibrates: true)
    view.engine.suggestionWorker.queue.sync {}
    await Task { @MainActor in }.value
    XCTAssertEqual(view.engine.typingContext, "hello teh")
    XCTAssertFalse(view.engine.suggestions.contains(where: \.willAutoReplace))
    XCTAssertNotNil(view.feedback.ticks)

    view.options = TypingOptions(autocorrects: true, capitalizes: true, vibrates: false)
    view.engine.suggestionWorker.queue.sync {}
    await Task { @MainActor in }.value
    XCTAssertEqual(view.engine.typingContext, "hello teh")
    XCTAssertTrue(
      view.engine.suggestions.contains { $0.replacement == "the" && $0.willAutoReplace })
    XCTAssertNil(view.feedback.ticks)
  }
}

private final class OptionsTestHostController: UIInputViewController {
  private let stubProxy: OptionsTestDocumentProxy
  init(proxy: OptionsTestDocumentProxy) {
    self.stubProxy = proxy
    super.init(nibName: nil, bundle: nil)
  }
  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }
  override var textDocumentProxy: any UITextDocumentProxy { stubProxy }
  override var hasFullAccess: Bool { true }
  override var needsInputModeSwitchKey: Bool { true }
}

private final class OptionsTestDocumentProxy: NSObject, UITextDocumentProxy {
  var text = ""
  var getterReads = 0
  var storedDocumentIdentifier = UUID()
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

  var autocapitalizationType: UITextAutocapitalizationType {
    get {
      getterReads += 1
      return storedAutocapitalizationType
    }
    set { storedAutocapitalizationType = newValue }
  }
  var autocorrectionType: UITextAutocorrectionType {
    get {
      getterReads += 1
      return storedAutocorrectionType
    }
    set { storedAutocorrectionType = newValue }
  }
  var keyboardType: UIKeyboardType {
    get {
      getterReads += 1
      return storedKeyboardType
    }
    set { storedKeyboardType = newValue }
  }
  var returnKeyType: UIReturnKeyType {
    get {
      getterReads += 1
      return storedReturnKeyType
    }
    set { storedReturnKeyType = newValue }
  }
  var enablesReturnKeyAutomatically: Bool {
    get {
      getterReads += 1
      return storedEnablesReturnKeyAutomatically
    }
    set { storedEnablesReturnKeyAutomatically = newValue }
  }
  var keyboardAppearance: UIKeyboardAppearance {
    get {
      getterReads += 1
      return storedKeyboardAppearance
    }
    set { storedKeyboardAppearance = newValue }
  }
  var textContentType: UITextContentType! {
    get {
      getterReads += 1
      return storedTextContentType
    }
    set { storedTextContentType = newValue }
  }
  var isSecureTextEntry: Bool {
    get {
      getterReads += 1
      return storedIsSecureTextEntry
    }
    set { storedIsSecureTextEntry = newValue }
  }
  var smartQuotesType: UITextSmartQuotesType {
    get {
      getterReads += 1
      return storedSmartQuotesType
    }
    set { storedSmartQuotesType = newValue }
  }
  var smartDashesType: UITextSmartDashesType {
    get {
      getterReads += 1
      return storedSmartDashesType
    }
    set { storedSmartDashesType = newValue }
  }

  var documentContextBeforeInput: String? {
    getterReads += 1
    return text
  }
  var documentContextAfterInput: String? {
    getterReads += 1
    return ""
  }
  var selectedText: String? {
    getterReads += 1
    return nil
  }
  var documentInputMode: UITextInputMode? { nil }
  @objc var documentIdentifier: UUID {
    getterReads += 1
    return storedDocumentIdentifier
  }
  override func value(forKey key: String) -> Any? {
    if key == "documentIdentifier" {
      let id: UUID = MainActor.assumeIsolated {
        getterReads += 1
        return storedDocumentIdentifier
      }
      return id
    }
    return super.value(forKey: key)
  }
  var hasText: Bool {
    getterReads += 1
    return !text.isEmpty
  }
  func insertText(_ inserted: String) { text += inserted }
  func deleteBackward() {
    if !text.isEmpty { text.removeLast() }
  }
  func adjustTextPosition(byCharacterOffset offset: Int) {}
  func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
  func unmarkText() {}
}
