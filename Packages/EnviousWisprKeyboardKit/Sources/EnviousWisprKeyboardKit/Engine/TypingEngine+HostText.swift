import Foundation
import UIKit

/// The text field the keys type into. `UITextDocumentProxy` in the keyboard; a fake in tests.
@MainActor
protocol KeyboardTextTarget: AnyObject {
  var documentContextBeforeInput: String? { get }
  var documentContextAfterInput: String? { get }
  var hasText: Bool { get }
  var autocapitalizationType: UITextAutocapitalizationType? { get }
  var autocorrectionType: UITextAutocorrectionType? { get }
  var keyboardType: UIKeyboardType? { get }
  var returnKeyType: UIReturnKeyType? { get }
  var enablesReturnKeyAutomatically: Bool? { get }
  var keyboardAppearance: UIKeyboardAppearance? { get }
  var textContentType: UITextContentType? { get }
  var isSecureTextEntry: Bool? { get }
  var smartQuotesType: UITextSmartQuotesType? { get }
  var smartDashesType: UITextSmartDashesType? { get }
  var selectedText: String? { get }
  /// `UITextDocumentProxy.documentIdentifier`: the field, where UIKit names it.
  var documentIdentifier: UUID? { get }
  func insertText(_ text: String)
  func deleteBackward()
  func adjustTextPosition(byCharacterOffset offset: Int)
  func withCachedContext<T>(_ body: () -> T) -> T
}

extension KeyboardTextTarget {
  var autocorrectionType: UITextAutocorrectionType? { .default }
  var enablesReturnKeyAutomatically: Bool? { false }
  var textContentType: UITextContentType? { nil }
  var isSecureTextEntry: Bool? { nil }
  var selectedText: String? { nil }
  var documentIdentifier: UUID? { nil }
  func adjustTextPosition(byCharacterOffset offset: Int) {}
  func withCachedContext<T>(_ body: () -> T) -> T { body() }
}

/// What was typed into the field for text that did not come from the keys, and what stood around
/// the cursor before it. It carries what the person said, so it is never written down.
public struct HostInsertion: Equatable, Sendable {
  /// As typed, with the space that came before them.
  public let words: String
  /// A space typed after the words, ahead of text that followed them.
  public let separator: Bool
  public let before: String
  public let after: String
}

@MainActor
final class DocumentProxyTextTarget: KeyboardTextTarget {
  /// Traits, identifier, and context captured inside `textDidChange(_:)` while UIKit's XPC thread
  /// is parked on `_didResetDocumentState`.
  struct Snapshot {
    let keyboardType: UIKeyboardType?
    let keyboardAppearance: UIKeyboardAppearance?
    let returnKeyType: UIReturnKeyType?
    let enablesReturnKeyAutomatically: Bool?
    let autocapitalizationType: UITextAutocapitalizationType?
    let autocorrectionType: UITextAutocorrectionType?
    let isSecureTextEntry: Bool?
    let textContentType: UITextContentType?
    let smartQuotesType: UITextSmartQuotesType?
    let smartDashesType: UITextSmartDashesType?
    let documentIdentifier: UUID?
    let documentContextBeforeInput: String?
    let documentContextAfterInput: String?
    let hasText: Bool
    let selectedText: String?
  }

  private struct LiveContextCache {
    var before: String??
    var after: String??
    var hasText: Bool?
    var selectedText: String??
  }

  let proxy: () -> UITextDocumentProxy?
  private(set) var isHostUpdating = false
  private(set) var snapshot: Snapshot?
  var hasSnapshot: Bool { snapshot != nil }
  private var snapshotContextDepth = 0
  private var liveCacheDepth = 0
  private var liveContextCache = LiveContextCache()

  init(_ proxy: @escaping () -> UITextDocumentProxy?) {
    self.proxy = proxy
  }

  /// Marks the start of UIKit's `[textWillChange, textDidChange]` state swap window.
  func beginHostUpdate() {
    isHostUpdating = true
    liveContextCache = LiveContextCache()
  }

  /// Captures a consistent snapshot from the proxy and closes any active host-update window.
  func captureSnapshot() {
    isHostUpdating = false
    liveContextCache = LiveContextCache()
    guard let p = proxy() else {
      snapshot = nil
      return
    }
    let contentType: UITextContentType? = p.textContentType
    snapshot = Snapshot(
      keyboardType: p.keyboardType,
      keyboardAppearance: p.keyboardAppearance,
      returnKeyType: p.returnKeyType,
      enablesReturnKeyAutomatically: p.enablesReturnKeyAutomatically,
      autocapitalizationType: p.autocapitalizationType,
      autocorrectionType: p.autocorrectionType,
      isSecureTextEntry: p.isSecureTextEntry,
      textContentType: contentType,
      smartQuotesType: p.smartQuotesType,
      smartDashesType: p.smartDashesType,
      documentIdentifier: Self.readDocumentIdentifier(from: p),
      documentContextBeforeInput: p.documentContextBeforeInput,
      documentContextAfterInput: p.documentContextAfterInput,
      hasText: p.hasText,
      selectedText: p.selectedText
    )
  }

  @discardableResult
  func withSnapshotContext<T>(_ body: () -> T) -> T {
    snapshotContextDepth += 1
    defer { snapshotContextDepth -= 1 }
    return body()
  }

  @discardableResult
  func withLiveContextCache<T>(_ body: () -> T) -> T {
    liveCacheDepth += 1
    defer {
      liveCacheDepth -= 1
      if liveCacheDepth == 0 { liveContextCache = LiveContextCache() }
    }
    return body()
  }

  func withCachedContext<T>(_ body: () -> T) -> T {
    withLiveContextCache(body)
  }

  private func contextValue<Value>(
    defaultValue: Value,
    snapshotValue: (Snapshot) -> Value,
    cacheKeyPath: WritableKeyPath<LiveContextCache, Value?>,
    liveRead: (UITextDocumentProxy) -> Value
  ) -> Value {
    if snapshot == nil || isHostUpdating || snapshotContextDepth > 0 {
      return snapshot.map(snapshotValue) ?? defaultValue
    }
    if liveCacheDepth > 0 {
      if let cached = liveContextCache[keyPath: cacheKeyPath] { return cached }
      let value = proxy().map(liveRead) ?? defaultValue
      liveContextCache[keyPath: cacheKeyPath] = .some(value)
      return value
    }
    return proxy().map(liveRead) ?? defaultValue
  }

  var documentContextBeforeInput: String? {
    contextValue(
      defaultValue: nil,
      snapshotValue: \.documentContextBeforeInput,
      cacheKeyPath: \.before,
      liveRead: \.documentContextBeforeInput
    )
  }

  func readDocumentContextAfterInput() -> String? {
    contextValue(
      defaultValue: nil,
      snapshotValue: \.documentContextAfterInput,
      cacheKeyPath: \.after,
      liveRead: \.documentContextAfterInput
    )
  }

  var hasText: Bool {
    contextValue(
      defaultValue: false,
      snapshotValue: \.hasText,
      cacheKeyPath: \.hasText,
      liveRead: \.hasText
    )
  }

  var autocapitalizationType: UITextAutocapitalizationType? { snapshot?.autocapitalizationType }
  var autocorrectionType: UITextAutocorrectionType? { snapshot?.autocorrectionType }
  var keyboardType: UIKeyboardType? { snapshot?.keyboardType }
  var returnKeyType: UIReturnKeyType? { snapshot?.returnKeyType }
  var enablesReturnKeyAutomatically: Bool? { snapshot?.enablesReturnKeyAutomatically }
  var keyboardAppearance: UIKeyboardAppearance? { snapshot?.keyboardAppearance }
  var textContentType: UITextContentType? { snapshot?.textContentType }
  var isSecureTextEntry: Bool? { snapshot?.isSecureTextEntry }

  var selectedText: String? {
    contextValue(
      defaultValue: nil,
      snapshotValue: \.selectedText,
      cacheKeyPath: \.selectedText,
      liveRead: \.selectedText
    )
  }

  var documentIdentifier: UUID? {
    guard !isHostUpdating else { return nil }
    return snapshot?.documentIdentifier
  }

  private static func readDocumentIdentifier(from proxy: UITextDocumentProxy) -> UUID? {
    // UIKit declares it non-optional, but the keyboard's proxy returns nil early on (in
    // `viewDidLoad`, and at times later), and reading that nil as Swift's `UUID` traps. Read
    // through key-value coding instead.
    guard let object = proxy as? NSObject,
      object.responds(to: NSSelectorFromString("documentIdentifier"))
    else { return nil }
    return object.value(forKey: "documentIdentifier") as? UUID
  }

  private func performWrite(_ body: (UITextDocumentProxy) -> Void) {
    liveContextCache = LiveContextCache()
    if let proxy = proxy() {
      body(proxy)
    }
    liveContextCache = LiveContextCache()
  }

  func insertText(_ text: String) {
    performWrite { $0.insertText(text) }
  }

  func deleteBackward() {
    performWrite { $0.deleteBackward() }
  }

  func adjustTextPosition(byCharacterOffset offset: Int) {
    performWrite { $0.adjustTextPosition(byCharacterOffset: offset) }
  }
}

/// What our own latest `insertText` or `deleteBackward` should have left before the cursor.
/// UIKit reports our edits back asynchronously, and web views and Spotlight can lag behind by one
/// or more (even reporting no text right after the first character). This tells our own edits'
/// echoes (`isOwnEditEcho`) and late reports (`hostIsBehind`, `typingContext`) from edits, cleared
/// fields and cursor moves made elsewhere.
@MainActor
extension TypingEngine {
  /// How long `hostShadow` is trusted while a lagging host has not yet caught up to `expected`.
  static let typingContextLifetime: TimeInterval = 0.5

  /// Our most recent edit.
  struct HostShadowText {
    /// What the host reported before our edit went in.
    var reported: String?
    /// What was left before the cursor once our edit had taken text back, before it typed.
    var kept: String
    /// What `textBefore` should be once the host has caught up.
    var expected: String
    /// `expected` as the field holds it, its curly quotes kept.
    var raw: String
    /// The text after the cursor when our edit went in.
    var after: String?
    /// The host document identifier when our edit went in.
    var document: UUID?
    /// Deadline past which a lagging host is no longer assumed to be catching up.
    var until: TimeInterval
    /// Whether `target.hasText` has been observed as `true` after this edit (distinguishes a
    /// lagging empty-field proxy whose `hasText` stays `false` from a field cleared on Send).
    var sawHasText: Bool
    /// Whether `textDidChange` already observed the caught-up `expected` text.
    var sawExpected = false
    /// Whether `didEdit()` has already refreshed auto-capitalization and suggestions for
    /// `expected`.
    var refreshedSuggestions = false
  }

  /// Whether text is selected. The next insert or delete takes the selection, not the text before
  /// the cursor.
  var hasSelection: Bool { !(target.selectedText ?? "").isEmpty }

  /// The text before the cursor that an edit may take back or put other text in place of:
  /// `typingContext`, but nil while text is selected.
  var editableContext: String? { hasSelection ? nil : typingContext }

  /// Takes `old` (as `SmartPunctuation.plain` reads it) back from before the cursor and types
  /// `new` there. Every change the keys make to the field goes through here, apart from deleting a
  /// selection and `RetroactiveWordRepair`, which checks more. False, changing nothing, when the
  /// text before the cursor doesn't end in `old` or a selection would be deleted instead.
  @discardableResult
  func edit(taking old: String = "", typing new: String = "") -> Bool {
    let before = typingContext
    if !old.isEmpty {
      guard !hasSelection, let before, before.hasSuffix(old) else { return false }
    }
    rememberTypingContext(before: before.map { String($0.dropLast(old.count)) }, inserted: new)
    withOwnEdit {
      for _ in old { target.deleteBackward() }
      if !new.isEmpty { target.insertText(new) }
    }
    return true
  }

  /// Runs a single- or multi-step `target` mutation while fencing synchronous re-entrant
  /// `textDidChange` callbacks so intermediate `deleteBackward` steps never look external.
  @discardableResult
  func withOwnEdit<T>(_ body: () -> T) -> T {
    ownEditDepth += 1
    defer { ownEditDepth -= 1 }
    return body()
  }

  /// Whether the host proxy is still behind our most recent edit.
  var hostIsBehind: Bool {
    guard let shadow = hostShadow, !shadow.sawExpected, clock() <= shadow.until,
      !hasSelection,
      target.documentContextAfterInput == shadow.after,
      shadow.document == nil || target.documentIdentifier == nil
        || target.documentIdentifier == shadow.document
    else { return false }
    if !target.hasText, !shadow.expected.isEmpty {
      // Honor `hostShadow` even if `hasText == false` when the field was empty before our edit
      // typed (lagging WKWebView / Spotlight empty-field proxies), or our edit emptied it first,
      // while treating a field that already had text and dropped back to `!hasText` (Send) as
      // cleared.
      guard !shadow.sawHasText, (shadow.reported ?? "").isEmpty || shadow.kept.isEmpty else {
        return false
      }
    }
    guard let reported = textBefore else { return !shadow.expected.isEmpty }
    if reported == shadow.expected { return false }
    // Anywhere on the way there: the old text going, then the new text coming in.
    let old = shadow.reported ?? ""
    if reported.count >= min(old.count, shadow.kept.count)
      && (old.hasPrefix(reported) || shadow.expected.hasPrefix(reported))
    {
      return true
    }
    if isTrimmedCatchUp(reported: reported, shadow: shadow) {
      return false
    }
    return isTrimmedLag(reported: reported, shadow: shadow)
  }

  private func isTrimmedCatchUp(reported: String, shadow: HostShadowText) -> Bool {
    guard let old = shadow.reported, old.count >= 180, reported.count >= old.count - 2,
      shadow.expected.count > reported.count
    else { return false }
    return shadow.expected.hasSuffix(reported)
      && shadow.expected.count - reported.count <= max(64, old.count / 2)
  }

  private func isTrimmedLag(reported: String, shadow: HostShadowText) -> Bool {
    guard let old = shadow.reported, old.count >= 180, reported.count >= old.count - 2,
      shadow.expected.count > reported.count
    else { return false }
    let maxLag = min(32, shadow.expected.count - min(old.count, shadow.kept.count))
    guard maxLag >= 1 else { return false }
    let trimLimit = max(64, old.count / 2)
    for k in 1...maxLag {
      let prefix = shadow.expected.dropLast(k)
      if prefix.count > reported.count, prefix.hasSuffix(reported),
        prefix.count - reported.count <= trimLimit
      {
        return true
      }
    }
    return false
  }

  /// Whether `target.documentContextBeforeInput` has not yet caught up to our own recent edit.
  var isHostLagging: Bool {
    guard let shadow = hostShadow, clock() <= shadow.until else { return false }
    return textBefore != shadow.expected
  }

  /// Whether a `textDidChange()` notification is the host echoing (or still catching up to)
  /// our own `insertText` / `deleteBackward`, rather than an external edit, selection, clear,
  /// or cursor movement.
  var isOwnEditEcho: Bool {
    if ownEditDepth > 0 { return true }
    guard let shadow = hostShadow,
      !hasSelection,
      target.documentContextAfterInput == shadow.after,
      shadow.document == nil || target.documentIdentifier == nil
        || target.documentIdentifier == shadow.document
    else { return false }
    if hostIsBehind { return true }
    guard clock() <= shadow.until || shadow.sawExpected else { return false }
    if shadow.expected.isEmpty {
      return !target.hasText || (textBefore ?? "").isEmpty
    }
    guard target.hasText else { return false }
    let reported = textBefore ?? ""
    if reported == shadow.expected { return true }
    return !shadow.sawExpected && clock() <= shadow.until
      && isTrimmedCatchUp(reported: reported, shadow: shadow)
  }

  /// The text before the cursor as word boundaries, suggestions, and casing read it: the host's,
  /// unless the proxy still lags our recent edit, then what we wrote.
  var typingContext: String? {
    guard hostIsBehind, let shadow = hostShadow else { return textBefore }
    return shadow.expected
  }

  /// `typingContext` as the field holds it, its curly quotes kept.
  var rawTypingContext: String? {
    guard hostIsBehind, let shadow = hostShadow else { return target.documentContextBeforeInput }
    return shadow.raw
  }

  /// Records what our own edit leaves before the cursor: `before`, then `inserted`.
  func rememberTypingContext(before: String?, inserted: String) {
    letterTypedAt = nil
    // Only letters typed on after the period can be the rest of a word that began on the space bar.
    if hasSelection || before != typingContext || inserted.count != 1
      || inserted.first?.isLetter != true
    {
      periodSpace = nil
    }
    let kept = before ?? ""
    let rawKept = String((rawTypingContext ?? "").prefix(kept.count))
    hostShadow = HostShadowText(
      reported: textBefore,
      kept: kept,
      expected: kept + SmartPunctuation.plain(inserted),
      raw: (SmartPunctuation.plain(rawKept) == kept ? rawKept : kept) + inserted,
      after: target.documentContextAfterInput,
      document: target.documentIdentifier,
      until: clock() + Self.typingContextLifetime,
      sawHasText: false
    )
  }

  /// Marks that our own edit and its synchronous `didEdit()` pass have completed.
  func noteOwnEditCompleted() {
    if target.hasText {
      hostShadow?.sawHasText = true
      fieldHadText = true
    }
    hostShadow?.after = target.documentContextAfterInput
    if let current = target.documentIdentifier {
      hostShadow?.document = current
    }
    hostShadow?.refreshedSuggestions = true
  }

  /// Clears shadow state when moving the cursor or handing control to an external path.
  func forgetTypingContext() {
    hostShadow = nil
    periodSpace = nil
    letterTypedAt = nil
  }

  /// Marks `hostShadow` settled once the host catches up, keeping it so duplicate UIKit
  /// `textDidChange()` notifications for the same edit remain recognized as echoes.
  func settleTypingContext() {
    guard hostShadow != nil, !hostIsBehind else { return }
    if let shadow = hostShadow, !shadow.sawExpected, let reported = textBefore,
      isTrimmedCatchUp(reported: reported, shadow: shadow)
    {
      hostShadow?.expected = reported
      hostShadow?.raw = target.documentContextBeforeInput ?? reported
    }
    if target.hasText { hostShadow?.sawHasText = true }
    hostShadow?.sawExpected = true
  }
}
