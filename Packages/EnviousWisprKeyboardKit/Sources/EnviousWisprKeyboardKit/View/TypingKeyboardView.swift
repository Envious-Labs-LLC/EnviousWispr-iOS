import UIKit

/// A typing keyboard for an iPhone keyboard extension: a suggestion strip with the microphone key,
/// the letter, number and symbol keys, and the emoji panel. It types into the host's text field and
/// keeps nothing a person types: everything it knows of the text goes when the keyboard closes.
@MainActor
public final class TypingKeyboardView: UIView {
  /// The person's own words: never autocorrected away, and offered as suggestions.
  public var ownWords: [String] = [] {
    didSet {
      guard ownWords != oldValue else { return }
      engine.autocorrect.setVocabulary(ownWords)
      plane.swipe?.syncWords()
      engine.refreshSuggestions()
    }
  }

  /// What the person switched on for typing. Updates live when changed mid-session.
  public var options = TypingOptions() {
    didSet {
      guard options != oldValue else { return }
      engine.options = options
      feedback.vibrates = options.vibrates
      if options.vibrates { feedback.prepare() }
      guard !awaitsInitialState || documentTarget?.hasSnapshot == true,
        documentTarget?.isHostUpdating != true
      else { return }
      routedTarget.document.withCachedContext {
        engine.refreshAutoCapitalization()
        engine.refreshSuggestions()
        refreshStrip()
      }
    }
  }

  /// The microphone key was tapped, in any state but `working`, where it is off. In the `ready`
  /// state this comes as the finger goes down.
  public var onMicrophoneTap: (() -> Void)?

  /// The finger that started dictation was held down and is gone now.
  public var onMicrophoneHoldEnd: (() -> Void)?

  public var microphoneState: MicrophoneKeyState {
    get { microphone.dictation }
    set {
      microphone.dictation = newValue
      plane.emojiIsEnabled = !microphone.isRecording
    }
  }

  /// The keys changed the field's text. iOS does not reliably tell a keyboard about its own edits.
  public var onEdit: (() -> Void)?

  /// Asked before autocorrect changes a finished word. True keeps it as typed.
  public var keepsAsTyped: ((String) -> Bool)? {
    get { engine.keepsAsTyped }
    set { engine.keepsAsTyped = newValue }
  }

  /// A finger used a key, a suggestion, the globe or the emoji panel, whether or not the field's
  /// text changed.
  public var onTouch: (() -> Void)?

  /// Takes the suggestions' place in the strip while set; the microphone key stays. The strip sizes
  /// it.
  public var stripContent: UIView? {
    get { strip.hostContent }
    set { strip.hostContent = newValue }
  }

  /// Undo for the last dictation, in the strip's first slot.
  public var undoChip: UndoChip {
    get { strip.undoChip }
    set { strip.undoChip = newValue }
  }

  public var onUndo: (() -> Void)?

  /// Offers an idle pill to insert the most recent completed dictation when the strip is empty.
  public var offersLastDictation = false {
    didSet {
      guard offersLastDictation != oldValue else { return }
      refreshStrip()
    }
  }

  public var onInsertLastDictation: (() -> Void)?

  /// While set, no key, button or suggestion takes a touch. Touches made then are dropped, not
  /// typed afterwards.
  public var isHeld = false {
    didSet {
      guard isHeld != oldValue else { return }
      isUserInteractionEnabled = !isHeld
      if isHeld { plane.cancelAllTouches() }
    }
  }

  /// How tall the keyboard should be now. The host gives it this height.
  public var preferredHeight: CGFloat { keysHeight + emojiSearchLift }
  public var onPreferredHeightChange: (() -> Void)?

  let engine: TypingEngine
  /// The keys' target: the field, or the emoji search while you search.
  let routedTarget: EmojiRoutedTarget
  let plane: KeyboardKeyPlaneView
  let strip = SuggestionStripView()
  let microphone = MicrophoneKey()
  /// Clear to the eye. Without it a touch beside the drawn microphone, cross or suggested word,
  /// inside what should take it, never reached the keyboard. It ends above the strip's bottom rim,
  /// so that a touch meant for row 1 that lands a little high still starts no dictation.
  let stripTouchFill = UIView()
  /// Whether this appearance of the keyboard has had its name on the space bar.
  private var isSpaceBarNamed = false
  let globe = UIButton(type: .custom)
  let callout = KeyCalloutView()
  let accentCallout = AccentCalloutView()
  let feedback: KeyFeedback
  let style: KeyboardStyle
  private(set) var palette: KeyboardPalette

  var emojiLibrary: EmojiLibrary?
  let emojiUsage: EmojiUsage
  var emojiPanel: EmojiPanelView?
  var emojiSearchField: EmojiSearchField?
  var emojiResults: EmojiRowView?
  var emojiResultEntries: [Int] = []
  /// Room above the strip for the emoji search's results.
  var emojiSearchLift: CGFloat = 0
  /// The strip offers emoji in this field.
  var showsEmojiSuggestions = false

  private weak var host: UIInputViewController?
  let documentTarget: DocumentProxyTextTarget?
  private let awaitsInitialState: Bool
  private var cachedNeedsInputModeSwitchKey: Bool?
  private var initialStateFallback: DispatchWorkItem?
  var initialStateFallbackDelay: TimeInterval = 0.3
  private let inputModeList = InputModeListTouch()
  /// The key whose pop-up is up, or lingering after the finger lifted.
  private var previewedKind: KeyKind?
  private var calloutLinger: DispatchWorkItem?
  private var warmUp: DispatchWorkItem?
  private var isWarm = false
  private var traitChangeRegistration: (any UITraitChangeRegistration)?

  /// The current field's identifier from the synchronized UIKit snapshot, or `nil` while the
  /// host is mid-transition or before the first state packet arrives.
  public var currentDocumentIdentifier: UUID? {
    documentTarget?.documentIdentifier ?? routedTarget.document.documentIdentifier
  }

  /// After the keyboard appears, its first frame is on screen by then. Until it is, iOS shows an
  /// empty panel, and goes back to the previous keyboard when one is slow to draw. So the
  /// dictionary and the lexicon wait for that frame.
  private static let afterFirstFrame: TimeInterval = 0.3

  /// Key clicks sound only when the host's own root view adopts `UIInputViewAudioFeedback` and
  /// turns `enableInputClicksWhenVisible` on: UIKit asks the input view, never one inside it.
  public convenience init(host: UIInputViewController, style: KeyboardStyle) {
    let documentTarget = DocumentProxyTextTarget { [weak host] in host?.textDocumentProxy }
    self.init(
      target: documentTarget, documentTarget: documentTarget, awaitsInitialState: true,
      style: style, hasFullAccess: { [weak host] in host?.hasFullAccess ?? false },
      emojiUsage: EmojiUsage(storageURL: Self.defaultEmojiUsageURL()))
    self.host = host
    globe.addTarget(self, action: #selector(globeTouched), for: .allTouchEvents)
  }

  init(
    target: KeyboardTextTarget,
    documentTarget: DocumentProxyTextTarget? = nil,
    awaitsInitialState: Bool = false,
    style: KeyboardStyle,
    autocorrect: AutocorrectEngine? = nil,
    hasFullAccess: @escaping () -> Bool = { false },
    emojiUsage: EmojiUsage = EmojiUsage()
  ) {
    self.documentTarget = documentTarget ?? (target as? DocumentProxyTextTarget)
    self.awaitsInitialState = awaitsInitialState
    self.style = style
    self.emojiUsage = emojiUsage
    palette = KeyboardPalette(isDark: false, style: style)
    routedTarget = EmojiRoutedTarget(document: target)
    engine = TypingEngine(target: routedTarget, autocorrect: autocorrect)
    plane = KeyboardKeyPlaneView(engine: engine)
    feedback = KeyFeedback(isAllowed: hasFullAccess)
    super.init(frame: .zero)
    backgroundColor = .clear
    stripTouchFill.backgroundColor = .keyboardTouchFill
    stripTouchFill.isUserInteractionEnabled = false
    // The keys lie over the strip, so they get its bottom rim while you type.
    for view in [stripTouchFill, strip, plane, microphone, globe, callout, accentCallout] {
      addSubview(view)
    }
    accentCallout.isHidden = true
    globe.accessibilityLabel = String(localized: "Next keyboard", bundle: .module)
    connect()
    loadModels()
    applyAppearance()
    if awaitsInitialState {
      plane.isHidden = true
    } else {
      engine.configureForField()
      refreshEmojiKey()
      refreshReturnKey()
      refreshStrip()
    }
    traitChangeRegistration = registerForTraitChanges([
      UITraitUserInterfaceStyle.self, UITraitVerticalSizeClass.self,
    ]) {
      (view: TypingKeyboardView, _) in
      view.applyAppearance()
      view.setNeedsLayout()
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(voiceOverChanged),
      name: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  private func connect() {
    strip.onSelect = { [weak self] in self?.pick($0) }
    strip.onUndo = { [weak self] in
      self?.feedback.keyDown()
      self?.onUndo?()
    }
    strip.onInsertLastDictation = { [weak self] in
      self?.feedback.keyDown()
      self?.onTouch?()
      self?.onInsertLastDictation?()
    }
    microphone.onTap = { [weak self] in
      self?.plane.dropSpaceName()
      self?.feedback.keyDown()
      self?.onMicrophoneTap?()
    }
    microphone.onHoldEnd = { [weak self] in self?.onMicrophoneHoldEnd?() }
    microphone.yieldsTouch = { [weak self] point in
      guard let self else { return false }
      return engine.takesStripTouch(at: microphone.convert(point, to: plane))
    }
    plane.onKeyDown = { [weak self] _ in
      self?.feedback.keyDown()
      self?.onTouch?()
    }
    plane.onAccentMenuOpened = { [weak self] in self?.feedback.selectionChanged() }
    engine.onSelectionStep = { [weak self] in self?.feedback.selectionChanged() }
    engine.onTrackpadHaptic = { [weak self] in self?.feedback.trackpad.handle($0) }
    engine.onTrackpadMovement = { [weak self] in
      self?.feedback.trackpad.keepWarmDuringMovement(at: $0)
    }
    engine.onChange = { [weak self] in self?.engineChanged() }
    engine.onEdit = { [weak self] in self?.engineEdited() }
    engine.onEmojiKey = { [weak self] in self?.emojiKeyTapped() }
    routedTarget.onSearchReturn = { [weak self] in self?.endEmojiSearch() }
  }

  /// The word list is mapped from the bundle, not read into memory.
  private func loadModels() {
    guard let model = TypingDecoderModel.bundled else { return }
    engine.performBatchUpdates {
      engine.letterOdds = model
      engine.autocorrect.decoder = TypingDecoder(model: model)
    }
    syncSwipeTyping()
  }

  /// Swipe typing is off while VoiceOver runs, whose own gestures use the same slides.
  private func syncSwipeTyping() {
    guard let model = engine.letterOdds, !UIAccessibility.isVoiceOverRunning else {
      plane.swipe = nil
      return
    }
    if plane.swipe == nil { plane.swipe = SwipeTyping(engine: engine, model: model) }
  }

  @objc private func voiceOverChanged() { syncSwipeTyping() }

  @objc private func globeTouched(_ sender: UIButton, with event: UIEvent) {
    guard let host else { return }
    onTouch?()
    inputModeList.forward(sender, with: event, to: host)
  }

  private static func defaultEmojiUsageURL() -> URL? {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
      .appendingPathComponent("EnviousWispr", isDirectory: true)
      .appendingPathComponent("emoji-usage.json", isDirectory: false)
  }
}

// MARK: - What the host reports

extension TypingKeyboardView {
  private func withSnapshotContext(_ body: () -> Void) {
    if let documentTarget {
      documentTarget.withSnapshotContext(body)
    } else {
      body()
    }
  }

  /// The keyboard is coming on screen for a (possibly new) field.
  public func fieldChanged() {
    if awaitsInitialState, documentTarget?.hasSnapshot != true {
      return
    }
    withSnapshotContext {
      closeEmojiPanel()
      plane.cancelAllTouches()
      feedback.trackpad.tearDown()
      if emojiPanel == nil { plane.isHidden = false }
      engine.configureForField()
      refreshEmojiKey()
      applyAppearance()
      refreshReturnKey()
      refreshStrip()
    }
  }

  /// The host is about to replace its document state on an XPC queue.
  public func textWillChange() {
    documentTarget?.beginHostUpdate()
  }

  /// The field's text, selection or traits changed.
  public func textChanged() {
    initialStateFallback?.cancel()
    initialStateFallback = nil
    let hadSnapshot = documentTarget?.hasSnapshot ?? true
    documentTarget?.captureSnapshot()
    let previousNeedsGlobe = cachedNeedsInputModeSwitchKey
    cachedNeedsInputModeSwitchKey = host?.needsInputModeSwitchKey
    if cachedNeedsInputModeSwitchKey != previousNeedsGlobe {
      setNeedsLayout()
    }
    if !hadSnapshot {
      if emojiPanel == nil { plane.isHidden = false }
      setNeedsLayout()
    }
    applyAppearance()
    // While you search emoji the keys still type the query, whatever the field did.
    guard !routedTarget.isSearching else { return refreshReturnKey() }
    if !hadSnapshot || engine.didSwitchField {
      plane.cancelAllTouches()
      engine.configureForField()
      refreshEmojiKey()
      // The next field takes no emoji (an email address, a number): it gets its keys.
      if !engine.showsEmoji { closeEmojiPanel() }
    } else {
      engine.textDidChange()
    }
    refreshReturnKey()
    refreshStrip()
  }

  /// Types text that did not come from the keys, such as dictation, and never into the emoji
  /// search. `text` makes it from what is before the cursor, so the two can be joined with a space.
  /// `spacing` says whether a space goes before the next text typed after it. Returns what went in,
  /// or nil when it was typed past the emoji search, where it is not kept track of.
  @discardableResult
  public func insert(
    _ text: (_ before: String?) -> String,
    spacing: @escaping (_ next: String, _ before: String?) -> Bool
  ) -> HostInsertion? {
    routedTarget.document.withCachedContext {
      if routedTarget.isSearching {
        let document = routedTarget.document
        document.insertText(text(document.documentContextBeforeInput))
        return nil
      }
      return engine.insertFromHost(text, spacing: spacing)
    }
  }

  /// The keyboard is on screen.
  public func appeared() {
    // Where the view stayed in its window while the keyboard was away, it has no name yet.
    nameSpaceBar()
    plane.fadeSpaceName()
    feedback.prepare()
    if awaitsInitialState, documentTarget?.hasSnapshot != true, initialStateFallback == nil {
      let work = DispatchWorkItem { [weak self] in
        guard let self else { return }
        self.initialStateFallback = nil
        guard self.documentTarget?.hasSnapshot != true else { return }
        self.applyFallbackDefaults()
      }
      initialStateFallback = work
      DispatchQueue.main.asyncAfter(deadline: .now() + initialStateFallbackDelay, execute: work)
    }
    guard !isWarm, warmUp == nil else { return }
    let work = DispatchWorkItem { [weak self] in self?.loadDictionaries() }
    warmUp = work
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.afterFirstFrame, execute: work)
  }

  private func applyFallbackDefaults() {
    withSnapshotContext {
      engine.configureForField()
      refreshEmojiKey()
      applyAppearance()
      refreshReturnKey()
      refreshStrip()
      if emojiPanel == nil { plane.isHidden = false }
      setNeedsLayout()
    }
  }

  /// The keyboard left the screen. What it loaded stays for the next time.
  public func disappeared() {
    plane.dropSpaceName()
    isSpaceBarNamed = false
    initialStateFallback?.cancel()
    initialStateFallback = nil
    warmUp?.cancel()
    warmUp = nil
    closeEmojiPanel()
    plane.cancelAllTouches()
    plane.releaseBacking()
    endCalloutLinger()
    feedback.tearDown()
    emojiUsage.flush()
  }

  /// Lets go of everything that can be made again.
  public func handleMemoryWarning() {
    KeyboardKeyPlaneView.purgeCaches()
    if !engine.isTrackpadActive { feedback.tearDown() }
    if emojiPanel == nil {
      emojiLibrary = nil
      EmojiLibrary.evictCached()
    }
    emojiPanel?.glyphs.purge()
    emojiUsage.flush()
  }

  /// Releases subviews, observers, timers, and cached decoder/swipe state when the hosting
  /// keyboard controller is going away, so any shell UIKit keeps cannot pin the typing tree.
  public func tearDown() {
    disappeared()
    NotificationCenter.default.removeObserver(self)
    if let traitChangeRegistration {
      unregisterForTraitChanges(traitChangeRegistration)
      self.traitChangeRegistration = nil
    }
    onMicrophoneTap = nil
    onMicrophoneHoldEnd = nil
    onEdit = nil
    onTouch = nil
    onUndo = nil
    onInsertLastDictation = nil
    onPreferredHeightChange = nil
    strip.hostContent = nil
    strip.onSelect = nil
    strip.onUndo = nil
    strip.onInsertLastDictation = nil
    microphone.onTap = nil
    microphone.onHoldEnd = nil
    microphone.yieldsTouch = nil
    globe.removeTarget(self, action: nil, for: .allTouchEvents)
    plane.tearDown()
    engine.suggestionWorker.invalidate()
    engine.letterOdds = nil
    engine.autocorrect.decoder = nil
    engine.autocorrect.preparedSuggestions = nil
    engine.autocorrect.loadLexiconEntries([])
    engine.autocorrect.setVocabulary([])
    engine.autocorrect.forgetCorrection()
    engine.forgetWords()
    engine.forgetTypingContext()
    engine.onSelectionStep = nil
    engine.onTrackpadHaptic = nil
    engine.onTrackpadMovement = nil
    engine.onChange = nil
    engine.onEdit = nil
    engine.onEmojiKey = nil
    routedTarget.onSearchReturn = nil
    emojiLibrary = nil
    for subview in subviews { subview.removeFromSuperview() }
  }

  private func loadDictionaries() {
    warmUp = nil
    isWarm = true
    (engine.autocorrect.checker as? SystemTextChecker)?.warmUp()
    engine.refreshSuggestions()
    // UIKit answers on a queue of its own, so the closure is not the main actor's.
    host?.requestSupplementaryLexicon { @Sendable [weak self] lexicon in
      Task { @MainActor in self?.load(lexicon) }
    }
  }

  private func load(_ lexicon: UILexicon) {
    engine.autocorrect.loadLexicon(lexicon)
    engine.refreshSuggestions()
  }
}

// MARK: - Layout

extension TypingKeyboardView {
  private var orientation: KeyboardOrientation {
    traitCollection.verticalSizeClass == .compact ? .landscape : .portrait
  }

  private var keysHeight: CGFloat {
    KeyboardLayout.height(for: orientation, posture: engine.posture, phoneSize: engine.phoneSize)
  }

  /// How much of the emoji search's room the view has yet, so nothing jumps before the host grows
  /// it.
  private var appliedLift: CGFloat {
    max(0, min(emojiSearchLift, bounds.height - keysHeight))
  }

  /// Which device and posture the keyboard is on, and how far iOS set it in from the screen's
  /// sides. The Duo's unfolded screen has regular size classes either way up, so only the screen's
  /// size tells its postures apart. True when that changes the keyboard's height.
  private func syncPosture() -> Bool {
    guard let screen = window?.windowScene?.screen else { return false }
    let size = screen.bounds.size
    let posture = KeyboardPosture.current(screenSize: size, isFoldable: Self.isFoldable)
    let phoneSize = KeyboardPhoneSize.current(screenSize: size)
    let changes = posture != engine.posture || phoneSize != engine.phoneSize
    engine.posture = posture
    engine.phoneSize = phoneSize
    engine.windowInset = posture == .phone ? 0 : max(0, (size.width - bounds.width) / 2)
    return changes
  }

  /// The iPhone Duo (`KeyboardPosture.foldableModels`), read once.
  static let isFoldable: Bool = {
    if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
      return KeyboardPosture.foldableModels.contains(simulated)
    }
    var system = utsname()
    uname(&system)
    let model = withUnsafeBytes(of: &system.machine) { raw in
      String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
    }
    return KeyboardPosture.foldableModels.contains(model)
  }()

  public override func didMoveToWindow() {
    super.didMoveToWindow()
    // On the first picture of the keys, before the keyboard has finished coming up.
    if window != nil { nameSpaceBar() }
  }

  /// Once each time the keyboard comes up.
  private func nameSpaceBar() {
    guard !isSpaceBarNamed else { return }
    isSpaceBarNamed = true
    plane.showSpaceName()
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.width > 0 else { return }
    let lift = appliedLift
    var heightChanged = false
    engine.performBatchUpdates {
      heightChanged = syncPosture()
      engine.showsGlobe = cachedNeedsInputModeSwitchKey ?? (host != nil)
      engine.orientation = orientation
      engine.horizontalInset =
        orientation == .landscape ? max(safeAreaInsets.left, safeAreaInsets.right) : 0
      engine.width = bounds.width
      engine.availableHeight = bounds.height - lift
    }
    let layout = engine.layout
    let content = CGRect(x: 0, y: lift, width: bounds.width, height: bounds.height - lift)
    for view in [callout, accentCallout] { view.frame = content }
    // The keys' picture leaves out the bar above them, where it would be empty: 0.6 MB on most
    // iPhones. Their coordinates still start at the top of the bar.
    let bar = layout.stripBarFrame.height.rounded(.down)
    plane.frame = content.inset(by: UIEdgeInsets(top: bar, left: 0, bottom: 0, right: 0))
    plane.bounds.origin.y = bar
    var fill = layout.stripBarFrame.offsetBy(dx: 0, dy: lift)
    fill.size.height -= TypingEngine.stripRim
    stripTouchFill.frame = fill
    strip.frame = layout.stripFrame.offsetBy(dx: 0, dy: lift)
    strip.geometry = SuggestionStripView.Geometry(
      slots: layout.stripSlotFrames.map { $0.offsetBy(dx: -layout.stripFrame.minX, dy: 0) },
      textCenter: layout.metrics.stripTextCenter,
      pillHeight: layout.metrics.stripPillHeight,
      isAppleBar: layout.metrics.appleBar)
    if let key = layout.key(.microphone) {
      microphone.frame = key.hitFrame.offsetBy(dx: 0, dy: lift)
      microphone.keycapFrame = key.frame.offsetBy(dx: -key.hitFrame.minX, dy: -key.hitFrame.minY)
    }
    if let key = layout.key(.globe) { globe.frame = key.hitFrame.offsetBy(dx: 0, dy: lift) }
    globe.isHidden = !showsGlobe
    layoutEmoji(lift: lift)
    plane.invalidateChanges()
    updateCallout()
    if heightChanged { onPreferredHeightChange?() }
  }

  private var showsGlobe: Bool {
    engine.layout.key(.globe) != nil && (emojiPanel == nil || routedTarget.isSearching)
  }
}

// MARK: - State

extension TypingKeyboardView {
  private func applyAppearance() {
    palette = KeyboardPalette(
      isDark: KeyboardPalette.isDark(traits: traitCollection), style: style)
    strip.palette = palette
    microphone.palette = palette
    plane.palette = palette
    callout.palette = palette
    accentCallout.palette = palette
    emojiPanel?.palette = palette
    emojiSearchField?.palette = palette
    emojiResults?.palette = palette
  }

  func refreshReturnKey() {
    plane.returnStyle = ReturnKeyStyle(engine.target.returnKeyType)
    plane.returnIsEnabled = ReturnKeyStyle.isEnabled(
      automatically: engine.target.enablesReturnKeyAutomatically, hasText: engine.target.hasText)
  }

  func refreshStrip() {
    let offered = withStripEmoji(engine.suggestions)
    strip.offersLastDictation =
      offersLastDictation
      && !engine.target.hasText
      && !engine.hasSelection
      && (engine.typingContext ?? "").isEmpty
      && engine.field.takesWords
      && offered.allSatisfy({ $0.kind == .nextWord })
    if strip.offersLastDictation {
      strip.show([])
    } else {
      strip.show(offered)
    }
  }

  private func pick(_ suggestion: KeyboardSuggestion) {
    routedTarget.document.withCachedContext {
      feedback.keyDown()
      onTouch?()
      if suggestion.kind == .emoji { recordEmojiUse(suggestion.replacement) }
      engine.acceptSuggestion(suggestion)
    }
  }

  private func engineEdited() {
    guard !routedTarget.isSearching else { return refreshEmojiSearch() }
    refreshReturnKey()
    refreshStrip()
    onEdit?()
  }

  private func engineChanged() {
    if !engine.isTrackpadActive { feedback.trackpad.tearDown() }
    plane.invalidateChanges()
    updateCallout()
    refreshStrip()
    if globe.isHidden == showsGlobe { setNeedsLayout() }
  }

  private func updateCallout() {
    if let menu = engine.activeAccentMenu {
      endCalloutLinger()
      callout.show(nil, label: "")
      accentCallout.show(menu)
      return
    }
    accentCallout.show(nil)
    if let key = engine.previewKey, let balloon = engine.layout.balloon(for: key) {
      endCalloutLinger()
      let label = KeyboardKeyPlaneView.keycapLabel(engine.displayLabel(for: key))
      callout.show(balloon, label: label, style: KeyCalloutView.style(for: label))
      previewedKind = key.kind
    } else if let kind = previewedKind, calloutLinger == nil, engine.touches.isEmpty {
      // The finger lifted: Apple's pop-up and its grey key stay up 3 frames more (iOS 27.2 at
      // 60 fps), then go in one frame.
      plane.lingeringKind = kind
      let work = DispatchWorkItem { [weak self] in self?.endCalloutLinger() }
      calloutLinger = work
      DispatchQueue.main.asyncAfter(deadline: .now() + KeyCalloutView.linger, execute: work)
    } else if calloutLinger == nil {
      previewedKind = nil
      callout.show(nil, label: "")
    }
  }

  private func endCalloutLinger() {
    calloutLinger?.cancel()
    calloutLinger = nil
    guard plane.lingeringKind != nil || previewedKind != nil else { return }
    plane.lingeringKind = nil
    if engine.previewKey == nil {
      previewedKind = nil
      callout.show(nil, label: "")
    }
  }
}
