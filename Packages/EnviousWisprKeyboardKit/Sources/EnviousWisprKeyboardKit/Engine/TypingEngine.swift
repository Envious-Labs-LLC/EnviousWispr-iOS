import QuartzCore
import UIKit

/// Everything the keys do, apart from drawing: multitouch with rollover, shift, pages, long-press
/// accents, the space bar's cursor trackpad, cautious autocorrect, the double-space period,
/// automatic capitals and accelerating delete. Touches are identified by any stable integer so
/// tests can drive it without `UITouch`.
@MainActor
final class TypingEngine {
  /// Apple's accent callout replaces the key's pop-up about 382 ms after it appeared (iOS 27.2,
  /// 60 fps recordings); ours shows a frame after this.
  static let accentHoldDelay: TimeInterval = 0.36
  /// How far below the held key's middle a finger lets go to close the callout untyped.
  static let accentCancelDrop: CGFloat = 57.5
  static let accentSlop: CGFloat = 10
  static let trackpadActivationDistance: CGFloat = 10
  /// Holding the space bar this long without sliding starts the trackpad; letting go then types
  /// no space. A slide moves the cursor only after it; before it, a slide is still a tap.
  /// Apple's space bar turns into the trackpad 330 to 365 ms after touch-down (iOS 27.2).
  static let trackpadHoldDelay: TimeInterval = 0.35
  /// A finger on the strip's bottom rim this soon after a key went down or came up (or while one
  /// is down) types the row-1 key below it (`takesStripTouch(at:)`).
  static let stripTouchGuard: TimeInterval = 0.12
  /// How far past its `hitFrame` a character touch must slide before it moves onto a
  /// neighbouring character key.
  static let characterBorderCushion: CGFloat = 12.5

  let target: KeyboardTextTarget
  let autocorrect: AutocorrectEngine
  /// What the person switched on for typing, on the app's Typing page.
  var options = TypingOptions()
  /// Asked before autocorrect changes a finished word.
  var keepsAsTyped: ((String) -> Bool)?

  // MARK: - Keys

  var shift = ShiftStateMachine()
  var layerState = KeyboardLayerState()
  private(set) var field: KeyboardFieldKind = .text
  private(set) var layout = KeyboardLayout(width: 375)
  private(set) var layoutRevision = 0

  var width: CGFloat = 375 { didSet { if width != oldValue { rebuildLayout() } } }
  var orientation: KeyboardOrientation = .portrait {
    didSet { if orientation != oldValue { rebuildLayout() } }
  }
  var showsGlobe = false { didSet { if showsGlobe != oldValue { rebuildLayout() } } }
  /// On in fields that take emoji.
  var showsEmoji = false { didSet { if showsEmoji != oldValue { rebuildLayout() } } }
  var horizontalInset: CGFloat = 0 {
    didSet { if horizontalInset != oldValue { rebuildLayout() } }
  }
  /// An iPhone, or the iPhone Duo folded or unfolded.
  var posture: KeyboardPosture = .phone { didSet { if posture != oldValue { rebuildLayout() } } }
  /// Which iPhone key plane to draw, from the screen's size.
  var phoneSize: KeyboardPhoneSize = .regular {
    didSet { if phoneSize != oldValue { rebuildLayout() } }
  }
  /// How far iOS set the keyboard in from each side of the screen (the Duo).
  var windowInset: CGFloat = 0 { didSet { if windowInset != oldValue { rebuildLayout() } } }
  /// The height the keys really have; the rows fit it where iOS gives less than asked for.
  var availableHeight: CGFloat? {
    didSet { if availableHeight != oldValue { rebuildLayout() } }
  }

  // MARK: - Touches

  var touches: [Int: ActiveTouch] = [:]
  /// Touch ids in the order they went down.
  var touchOrder: [Int] = []
  /// When a key last went down or came up, for `takesStripTouch(at:)`.
  var lastKeyTouchAt: TimeInterval?
  var activeAccentMenu: AccentMenu?
  var activeAccentTouchID: Int?
  /// The callout cell under the finger when it opened. Apple's callout keeps the key's own
  /// character selected until the finger moves into another cell (iOS 27.2: held and let go at
  /// the screen's edge, where the callout shifts so another cell is under the finger, it types
  /// the key's own); then the cell under the finger is the one.
  var accentOpenCell: Int?

  // MARK: - Text

  var lastSpaceAt: TimeInterval?
  /// The text before the cursor just after a suggestion typed its word and a space (or held it,
  /// `spacePending`). A space typed next, while the text is still that, is swallowed, unless the
  /// held one is the space bar's own (`spaceBarHeld`).
  var suggestionSpaceBefore: String? {
    didSet {
      hostTextSpacing = nil
      separatorSent = nil
      spaceBarHeld = false
    }
  }
  /// Set while the held space was asked for with the space bar: its next press types one.
  var spaceBarHeld = false
  /// Set while the held space follows dictated or inserted text (`holdSpaceAfterHostText`):
  /// whether a space goes before the next text typed there.
  var hostTextSpacing: HostTextSpacing?
  /// Set while the held space follows a dictation that also typed the space to the word after the
  /// cursor (`typeBeforeSeparator`): the text after the cursor as it left it.
  var separatorSent: String?
  /// What our own latest edit should have left before the cursor (`TypingEngine+HostText`).
  var hostShadow: HostShadowText?
  /// How deep we are in our own edits, which the host may report while they run.
  var ownEditDepth = 0
  /// The field `configureForField()` last saw, so a change of field is noticed.
  var activeRoute: KeyboardFieldRoute?
  var activeTakesEmoji = true
  var activeDocumentIdentifier: UUID?
  /// Whether the field held text when last looked at, so the app emptying it (Send) is noticed.
  var fieldHadText = false
  /// Where each letter of the word being typed was tapped (nil for one that came another way,
  /// such as an accent), for spatial autocorrect.
  var tokenTaps: [CGPoint?] = []
  /// The word before the one being typed, while it may still be revised.
  var finishedWord: FinishedWord?
  /// The second of two quick spaces, until the next word is finished.
  var periodSpace: PeriodSpace?
  var retroactiveRepair = RetroactiveWordRepair.State()

  // MARK: - Next-letter odds

  /// The word list that lets the likelier of two neighbouring letters claim a few points of the
  /// other's touch target, as Apple's keyboard does ("th" then a tap on the e/d border types e).
  /// Used only in a text field that allows autocorrect; nil keeps every target fixed.
  var letterOdds: TypingDecoderModel? {
    didSet {
      guard letterOdds !== oldValue else { return }
      suggestionWorker.invalidate()
      continuationCache = nil
      wordStartMass = nil
      stripState = SuggestionStripState()
      autocorrect.contextModel = letterOdds
      primeWordStarts()
    }
  }
  /// How far past its own target a likelier letter may reach, in points.
  var letterReach: CGFloat = 5
  /// Nats of odds (ln of how many times likelier) a letter needs for each point it claims.
  var letterOddsPerPoint = 0.8
  /// How often delete or shift is meant rather than a letter in the middle of a word typed fast.
  static let deleteOrShiftShare = 0.05
  static let fastTypingPause: TimeInterval = 0.4
  /// When the last letter was typed, if nothing else was pressed, typed or moved since. Only
  /// `commitCharacter` sets it.
  var letterTypedAt: TimeInterval?
  var continuationCache: (prefix: [UInt8], mass: [Double]?)?
  /// The first letters' frequencies, the costliest to add up (every word), kept apart.
  var wordStartMass: [Double]??

  // MARK: - Swipe typing

  var swipedWord: SwipedWord?
  /// Words just taken back after swipes typed them, which the next swipe there skips.
  let swipeRetries = SwipeRetries()
  /// From a touch becoming a swipe until it ends.
  var isSwiping = false
  /// What the swipe under way reads as so far, for the strip.
  var swipePreview: String?

  // MARK: - Suggestions

  private(set) var suggestions: [KeyboardSuggestion] = []
  private(set) var stripState = SuggestionStripState()
  let suggestionWorker: SuggestionWorker
  private let continuationWorker: SuggestionWorker

  // MARK: - Callbacks

  var clock: () -> TimeInterval = { CACurrentMediaTime() }
  /// Something visible changed (page, shift, pressed keys, suggestions, accents).
  var onChange: (() -> Void)?
  /// The keys typed or deleted something.
  var onEdit: (() -> Void)?
  /// Another accent cell was selected, or a slide on delete deleted or restored a word, for
  /// selection haptics.
  var onSelectionStep: (() -> Void)?
  /// The emoji key was let go.
  var onEmojiKey: (() -> Void)?
  /// The space bar's trackpad started, moved a line or met the text's end.
  var onTrackpadHaptic: ((TrackpadHapticEvent) -> Void)?
  /// The trackpad is moving, so its haptics should stay warm.
  var onTrackpadMovement: ((TimeInterval) -> Void)?

  private var batchDepth = 0
  private var needsLayoutRebuild = false
  private var needsSuggestionRefresh = false

  init(
    suggestionExecution: SuggestionWorker.Execution = .background,
    target: KeyboardTextTarget,
    autocorrect: AutocorrectEngine? = nil
  ) {
    suggestionWorker = SuggestionWorker(execution: suggestionExecution)
    continuationWorker = SuggestionWorker(execution: suggestionExecution)
    self.target = target
    self.autocorrect = autocorrect ?? AutocorrectEngine()
    rebuildLayout()
  }

  /// Whether the letter keys read as capitals.
  var isUppercase: Bool { layerState.layer == .letters && shift.isUppercase }

  /// The key whose pop-up shows: the newest character still held, or the one a 123, #+= or shift
  /// press slid onto (hidden while an accent menu is up).
  var previewKey: KeyboardKey? {
    guard activeAccentMenu == nil, !layout.isNumberPad else { return nil }
    for id in touchOrder.reversed() {
      guard let touch = touches[id] else { continue }
      if let slid = touch.slideKey { return slid }
      if touch.key.character != nil, !touch.committed { return touch.key }
    }
    return nil
  }
}

// MARK: - Field

extension TypingEngine {
  /// Call when the keyboard appears or the field changes.
  func configureForField() {
    let route = KeyboardFieldRouting.route(for: target)
    if case .keys(let kind, let initialLayer) = route {
      field = kind
      layerState.reset(to: initialLayer)
    }
    activeRoute = route
    activeTakesEmoji = takesEmoji(route)
    activeDocumentIdentifier = target.documentIdentifier
    fieldHadText = target.hasText
    shift.reset()
    lastSpaceAt = nil
    suggestionSpaceBefore = nil
    forgetTypingContext()
    tokenTaps.removeAll()
    swipedWord = nil
    swipeRetries.forget()
    finishedWord = nil
    retroactiveRepair.resetForField()
    autocorrect.forgetCorrection()
    cancelAllTouches()
    rebuildLayout()
    refreshAutoCapitalization()
    refreshSuggestions()
  }

  /// Whether the target moved to a different field, or changed its first page or emoji since
  /// `configureForField()` last ran.
  var didSwitchField: Bool {
    let route = KeyboardFieldRouting.route(for: target)
    if route != activeRoute || takesEmoji(route) != activeTakesEmoji { return true }
    guard let previous = activeDocumentIdentifier, let current = target.documentIdentifier else {
      return false
    }
    return previous != current
  }

  /// Text fields that take words, unless the field allows only ASCII.
  private func takesEmoji(_ route: KeyboardFieldRoute) -> Bool {
    route.field.takesWords && target.keyboardType != .asciiCapable
  }

  /// Call after the text or the cursor changed (including UIKit's echo of each keystroke).
  func textDidChange() {
    if activeDocumentIdentifier == nil { activeDocumentIdentifier = target.documentIdentifier }
    let hadText = fieldHadText
    fieldHadText = target.hasText
    if isOwnEditEcho || isSeparatorEcho {
      let alreadyRefreshed = hostShadow?.refreshedSuggestions == true
      settleTypingContext()
      autocorrect.hostDidChange(beforeInput: typingContext)
      if !alreadyRefreshed {
        refreshAutoCapitalization()
        refreshSuggestions()
      }
      trackpadFieldChanged()
      return
    }
    forgetTypingContext()
    forgetWords()
    autocorrect.hostDidChange(beforeInput: typingContext)
    // The app emptied the field, as Send does: the next text starts on the field's first page, as
    // on Apple's keyboard.
    if hadText, !fieldHadText, case .keys(_, let initialLayer)? = activeRoute,
      layerState.layer != initialLayer
    {
      layerState.reset(to: initialLayer)
      rebuildLayoutIfNeeded()
      onChange?()
    }
    refreshAutoCapitalization()
    refreshSuggestions()
    trackpadFieldChanged()
  }

  /// Forgets the words typed so far, which the text before the cursor no longer continues.
  func forgetWords() {
    lastSpaceAt = nil
    suggestionSpaceBefore = nil
    tokenTaps.removeAll()
    swipedWord = nil
    finishedWord = nil
    periodSpace = nil
    retroactiveRepair.cursorMoved()
  }

  /// Whether a space goes before `next`, typed after the text `before`.
  typealias HostTextSpacing = (_ next: String, _ before: String?) -> Bool

  /// Types text that did not come from the keys, such as dictation. `text` makes it from the text
  /// before the cursor, so the two can be joined with a space. With `spacing`, a word or number
  /// right after the cursor gets its space at once, and the next word typed gets its own, held
  /// until it starts. Returns what went in, for taking it back.
  @discardableResult
  func insertFromHost(
    _ text: (_ before: String?) -> String, spacing: HostTextSpacing? = nil
  ) -> HostInsertion {
    forgetWords()
    swipeRetries.forget()
    autocorrect.forgetCorrection()
    // Read once, before anything is typed: a read at another moment can end the keyboard (#66).
    let after = target.documentContextAfterInput
    let before = rawTypingContext
    let words = text(before)
    let separates = needsSeparator(between: words, and: after, by: spacing)
    if separates {
      typeBeforeSeparator(words)
    } else {
      edit(typing: words)
    }
    didEdit(holdingSpaceBy: spacing)
    // Set after `didEdit`, which holds the space afresh.
    if separates, let after { separatorSent = " " + after }
    return HostInsertion(
      words: words, separator: separates, before: before ?? "", after: after ?? "")
  }

  /// Takes `count` characters back from before the cursor. The caller has just read them there in
  /// what iOS reported.
  func takeBack(_ count: Int) {
    forgetWords()
    swipeRetries.forget()
    autocorrect.forgetCorrection()
    rememberTypingContext(before: typingContext.map { String($0.dropLast(count)) }, inserted: "")
    withOwnEdit {
      for _ in 0..<count { target.deleteBackward() }
    }
    didEdit()
  }

  /// Holds the space after text that did not come from the keys again, once a reading of the field
  /// has let it go.
  func holdSpaceAgain(by spacing: @escaping HostTextSpacing) {
    holdSpaceAfterHostText(spacing)
    refreshAutoCapitalization()
    refreshSuggestions()
  }

  /// Call after the keys edited the text.
  func didEdit(holdingSpaceBy spacing: HostTextSpacing? = nil) {
    suggestionSpaceBefore = nil
    // Before the shift and the strip are read, so both show the held space as typed.
    if let spacing { holdSpaceAfterHostText(spacing) }
    swipeRetries.edited()
    refreshAutoCapitalization()
    refreshSuggestions()
    noteOwnEditCompleted()
    onEdit?()
  }

  func refreshAutoCapitalization() {
    let before = shift
    // With a space held, as after a typed one.
    shift.refreshAutoCapitalization(capitalizesNext(after: stripBefore))
    if shift != before { onChange?() }
  }

  /// What the field asks for. With automatic capitals off, only a field that asks for all capitals
  /// still gets them.
  var autoCapitalizationMode: AutoCapitalization.Mode {
    let mode = AutoCapitalization.Mode(target.autocapitalizationType)
    return options.capitalizes || mode == .allCharacters ? mode : .none
  }

  private func capitalizesNext(after before: String?) -> Bool {
    AutoCapitalization.shouldCapitalize(
      mode: autoCapitalizationMode, before: before, hasText: target.hasText)
  }
}

// MARK: - Suggestions

extension KeyboardSuggestion {
  /// The same suggestion, no longer marked as what Space puts in.
  fileprivate var offeredOnly: KeyboardSuggestion {
    guard willAutoReplace else { return self }
    return KeyboardSuggestion(
      displayText: displayText, replacement: replacement, kind: .primary(autoReplace: false))
  }
}

extension TypingEngine {
  /// Reads the text before the cursor again and publishes what the strip offers for it.
  func refreshSuggestions() {
    if batchDepth > 0 {
      needsSuggestionRefresh = true
      return
    }
    suggestionWorker.invalidate()
    // Nothing the strip offers may take a selection's place.
    if hasSelection {
      stripState.clear(contextPrefix: nil, layoutRevision: layoutRevision)
      return publishSuggestions([])
    }
    if let swipeSuggestions {
      stripState.clear(contextPrefix: nil, layoutRevision: layoutRevision)
      publishSuggestions(displayed(swipeSuggestions))
      return
    }
    autocorrect.decoderTaps = currentTokenTaps
    let before = stripBefore
    let field = field
    let type = target.autocorrectionType
    let capitalizes = capitalizesNext(after: before)
    let token = AutocorrectEngine.wordAtCursor(in: before)
    // No search between words or in fields without words. Finishing a word always reads its own
    // text again, whatever this queued work found.
    guard field.takesWords, type != .no, let token,
      autocorrect.decoder != nil || letterOdds != nil
    else {
      finishSuggestions(before: before, field: field, type: type, capitalizes: capitalizes)
      return
    }
    let search = autocorrect.suggestionSearch(
      token: token, before: before, predictionModel: letterOdds)
    let model = letterOdds
    let prefix = model?.encode(token.lowercased())
    let layoutRevision = layoutRevision
    // The middle and right slots keep what they show while the search runs; a tap on what is out
    // of date is refused (`SuggestionStripState.rejects`) until the new results are up.
    if suggestionWorker.execution != .immediate {
      let tail = stripState.carriedTail(
        before: before, token: token, current: suggestions, layoutRevision: layoutRevision,
        display: displayed)
      let literal = KeyboardSuggestion(
        displayText: "\u{201C}\(token)\u{201D}", replacement: token, kind: .keepLiteral)
      publishSuggestions(displayed(offeringRevert([literal] + tail)))
    }
    let needsMass = prefix != nil && continuationCache?.prefix != prefix
    suggestionWorker.submit {
      let result = search.run()
      let mass: [Double]?? =
        needsMass ? .some(prefix.flatMap { model?.continuations(after: $0) }) : nil
      return (result, mass)
    } completion: { [weak self] (result: SuggestionSearch.Result, mass: [Double]??) in
      guard let self, stripBefore == before, self.layoutRevision == layoutRevision,
        letterOdds === model
      else { return }
      if let prefix, let mass { continuationCache = (prefix, mass) }
      autocorrect.preparedSuggestions = result
      defer { autocorrect.preparedSuggestions = nil }
      finishSuggestions(before: before, field: field, type: type, capitalizes: capitalizes)
    }
  }

  private func finishSuggestions(
    before: String?, field: KeyboardFieldKind, type: UITextAutocorrectionType?, capitalizes: Bool
  ) {
    stripState.recordFresh(before: before, layoutRevision: layoutRevision)
    var offered = autocorrect.suggestions(
      beforeInput: before, field: field, autocorrectionType: type,
      predictionModel: letterOdds, capitalizesNext: capitalizes)
    // With Autocorrect off nothing is about to go in by itself, except your own text replacement.
    if !options.autocorrects, autocorrect.textReplacement(before: before) == nil {
      offered = offered.map { $0.offeredOnly }
    }
    publishSuggestions(displayed(offeringRevert(offered)))
  }

  private func publishSuggestions(_ next: [KeyboardSuggestion]) {
    guard next != suggestions else { return }
    suggestions = next
    onChange?()
  }

  private func primeWordStarts() {
    continuationWorker.invalidate()
    guard let model = letterOdds else { return }
    continuationWorker.submit {
      model.continuations(after: [])
    } completion: { [weak self] (mass: [Double]?) in
      guard let self, letterOdds === model else { return }
      wordStartMass = .some(mass)
    }
  }

  func acceptSuggestion(_ suggestion: KeyboardSuggestion) {
    // Text was selected since the strip was drawn.
    if hasSelection { return refreshSuggestions() }
    typeHeldSpace(before: suggestion)
    // A late tap on a prediction must not replace a word started in the meantime.
    if suggestion.kind == .nextWord {
      let isBetweenWords = typingContext?.last.map { $0 == " " || $0.isNewline } ?? true
      guard isBetweenWords, suggestions.contains(suggestion) else { return }
    }
    if stripState.rejects(suggestion) { return }
    // During a swipe the readings are only shown; after it one takes the swiped word's place.
    if isSwiping { return }
    if suggestion.kind == .swiped { return replaceSwipedWord(with: suggestion.replacement) }
    if reapplyRetroactiveRepairIfNeeded(suggestion) { return }
    if suggestion.kind == .revert { return revertCorrection() }
    if suggestion.kind == .emoji { return acceptEmoji(suggestion) }
    // What the suggestion takes the place of: the word being typed, or a text replacement's
    // shortcut, which may hold digits or punctuation ("ad2").
    let before = editableContext
    let replaced =
      autocorrect.textReplacement(before: before)?.typed
      ?? AutocorrectEngine.wordAtCursor(in: before)
    if let replaced {
      guard edit(taking: replaced) else { return refreshSuggestions() }
      if suggestion.kind == .keepLiteral { autocorrect.suppressAndKeep(replaced) }
    }
    insertPicked(suggestion.replacement)
  }
}

// MARK: - Layout

extension TypingEngine {
  func rebuildLayoutIfNeeded() {
    if layout.layer != layerState.layer { rebuildLayout() }
  }

  /// Several changes at once, with one new layout and one search for suggestions after them.
  func performBatchUpdates(_ updates: () -> Void) {
    batchDepth += 1
    updates()
    batchDepth -= 1
    guard batchDepth == 0 else { return }
    if needsLayoutRebuild {
      needsLayoutRebuild = false
      rebuildLayout()
    }
    if needsSuggestionRefresh {
      needsSuggestionRefresh = false
      refreshSuggestions()
    }
  }

  func rebuildLayout() {
    if batchDepth > 0 {
      needsLayoutRebuild = true
      return
    }
    layoutRevision &+= 1
    layout = KeyboardLayout(
      width: width, orientation: orientation, layer: layerState.layer, field: field,
      showsGlobe: showsGlobe, showsEmoji: showsEmoji, horizontalInset: horizontalInset,
      posture: posture, windowInset: windowInset, phoneSize: phoneSize,
      availableHeight: availableHeight)
    // Off the letters page the last letters page's keys stay: a closing mark from the 123 page
    // still reads the word's taps ("ofthe." -> "of the.").
    if let keys = TypingDecoder.Keys(layout: layout) { autocorrect.decoderKeys = keys }
  }
}
