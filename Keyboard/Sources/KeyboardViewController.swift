import EnviousWisprCore
import EnviousWisprDictation
import EnviousWisprKeyboardKit
import UIKit

/// Joins the typing keys, the dictation this process runs, and the field they both write in.
final class KeyboardViewController: UIInputViewController {
  private lazy var keys = TypingKeyboardView(
    host: self, style: KeyboardStyle(accent: Palette.accent, onAccent: Palette.onAccent))
  private let strip = DictationStrip()
  private let dictation = KeyboardDictation.shared
  private let learning = KeyboardLearning()
  private let continuationChecker = KeyboardContinuationChecker()
  /// The strip shows the pill about a learned word, so its buttons are for that.
  private var showsPill = false
  var currentDocumentIdentifier: UUID? { keys.currentDocumentIdentifier }
  /// Someone without Full Access tapped the microphone.
  private var explainsFullAccess = false
  /// What follows the keyboard's preferred height, from `holdToBottom(of:)`.
  private var heights: [NSLayoutConstraint] = []
  private var appearanceTask: Task<Void, Never>?
  private var typingTask: Task<Void, Never>?
  private var historyTask: Task<Void, Never>?
  private var latestDelivered: DictationHistoryItem?
  private var latestDeliveredTask: Task<Void, Never>?

  /// When its app is closed for good, a keyboard is told nothing before it goes.
  isolated deinit {
    appearanceTask?.cancel()
    appearanceTask = nil
    typingTask?.cancel()
    typingTask = nil
    historyTask?.cancel()
    historyTask = nil
    latestDeliveredTask?.cancel()
    latestDeliveredTask = nil
    NotificationCenter.default.removeObserver(self)
    if let root = viewIfLoaded {
      NSLayoutConstraint.deactivate(root.constraints)
      for case let keyboard as TypingKeyboardView in root.subviews {
        keyboard.tearDown()
      }
      for subview in root.subviews {
        subview.removeFromSuperview()
      }
    }
    strip.onClose = nil
    strip.onInsert = nil
    strip.onLanguage = nil
    strip.onTogglePolish = nil
    strip.onUndo = nil
    dictation.left(self)
  }

  override func loadView() {
    super.loadView()
    let system = inputView
    let input = KeyboardInputView(
      frame: system?.frame ?? .zero, inputViewStyle: system?.inputViewStyle ?? .keyboard)
    input.allowsSelfSizing = system?.allowsSelfSizing ?? false
    input.autoresizingMask = system?.autoresizingMask ?? []
    input.translatesAutoresizingMaskIntoConstraints =
      system?.translatesAutoresizingMaskIntoConstraints ?? true
    inputView = input
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    heights = keys.holdToBottom(of: view)
    applyAppearance()
    appearanceTask = Task { [weak self] in
      for await _ in Announcement.appearanceChanged.posts {
        guard !Task.isCancelled else { break }
        self?.applyAppearance()
      }
    }
    typingTask = Task { [weak self] in
      for await _ in Announcement.typingChanged.posts {
        guard !Task.isCancelled else { break }
        guard let self else { break }
        self.keys.options = self.typingOptions()
      }
    }
    historyTask = Task { [weak self] in
      for await _ in Announcement.historyChanged.posts {
        guard !Task.isCancelled else { break }
        self?.refreshLatestDelivered()
      }
    }
    refreshLatestDelivered()
    keys.onMicrophoneTap = { [weak self] in self?.microphoneTapped() }
    keys.onMicrophoneHoldEnd = { [weak self] in self?.dictation.session?.finish() }
    keys.onEdit = { [weak self] in self?.typed() }
    keys.onTouch = { [weak self] in
      guard let self else { return }
      dictation.used(self)
      dictation.forgetOffer()
      dictation.touched(self)
    }
    keys.onUndo = { [weak self] in
      guard let self else { return }
      dictation.takeBack(in: self)
    }
    keys.onInsertLastDictation = { [weak self] in
      self?.insertLastDictation()
    }
    keys.onPreferredHeightChange = { [weak self] in self?.updateHeight() }
    strip.level = { [dictation] in dictation.session?.level ?? 0 }
    strip.onClose = { [weak self] in
      guard let self else { return }
      if showsPill { learning.dismiss() } else { closeStrip() }
    }
    strip.onUndo = { [weak self] in self?.learning.undo() }
    keys.keepsAsTyped = { [weak self] word in self?.learning.keeps(word) == true }
    strip.onLanguage = { [weak self] in
      guard let self else { return }
      dictation.touched(self)
      dictation.switchLanguage()
      setNeedsUpdateProperties()
    }
    strip.onTogglePolish = { [weak self] in
      guard let self else { return }
      dictation.touched(self)
      dictation.toggleSkipPolish()
      setNeedsUpdateProperties()
    }
    strip.onInsert = { [weak self] in
      guard let self else { return }
      dictation.touched(self)
      dictation.insertWaitingText(in: self)
    }
    for (name, action) in [
      (Notification.Name.NSExtensionHostWillResignActive, #selector(hostResigned)),
      (.NSExtensionHostDidBecomeActive, #selector(hostBecameActive)),
      (.NSExtensionHostDidEnterBackground, #selector(hostLeft)),
    ] {
      NotificationCenter.default.addObserver(self, selector: action, name: name, object: nil)
    }
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    applyAppearance()
    // Asks iOS to leave out its own microphone key. It ignores this when set earlier, and
    // sometimes here too.
    hasDictationKey = true
    keys.options = typingOptions()
    keys.fieldChanged()
    refreshLatestDelivered()
    setNeedsUpdateProperties()
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    // iOS holds back touches near the screen's sides in case they start a system gesture, which
    // makes the outer keys late.
    for gesture in view.window?.gestureRecognizers ?? [] { gesture.delaysTouchesBegan = false }
    keys.appeared()
    keys.ownWords = CustomDictionaryStore.words(in: appGroup).map(\.word)
    // After the keys are drawn: iOS goes back to the last keyboard when one is slow to show.
    dictation.appeared(in: self)
    setNeedsUpdateProperties()
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    keys.disappeared()
    learning.end()
    dictation.disappeared(self)
    dictation.left(self)
  }

  override func viewWillLayoutSubviews() {
    super.viewWillLayoutSubviews()
    updateHeight()
  }

  override func textWillChange(_ textInput: (any UITextInput)?) {
    super.textWillChange(textInput)
    keys.textWillChange()
  }

  override func textDidChange(_ textInput: (any UITextInput)?) {
    super.textDidChange(textInput)
    keys.textChanged()
    dictation.fieldReported(in: self)
    watchForFixes(byKey: isReportOfOwnTyping)
  }

  override func didReceiveMemoryWarning() {
    super.didReceiveMemoryWarning()
    KeyboardDictation.shared.memoryWarning()
    makeRoom()
  }

  func makeRoom() {
    keys.handleMemoryWarning()
    continuationChecker.clearCache()
    clearLatestDelivered()
  }

  /// The field as the keys read it, for watching it.
  var fieldReading: FieldReading {
    let field = keys.reportedField
    return FieldReading(
      field: field.document, keyboardType: field.keyboardType, returnKeyType: field.returnKeyType,
      before: field.before, after: field.after, hasSelection: field.hasSelection,
      isPrivate: field.isPrivate)
  }

  var isReportOfOwnTyping: Bool { keys.isReportOfOwnTyping }
  func moveCursor(by offset: Int) { keys.moveCursor(by: offset) }
  func withReportedField(_ body: () -> Void) { keys.withReportedField(body) }

  /// Around the cursor as iOS last reported it, for Undo.
  var reportedReading: TakeBack.Reading { reading(keys.reportedText) }
  /// Around the cursor as the keys read it, with our own typing in it.
  var typedReading: TakeBack.Reading { reading(keys.typedText) }
  func forgetOwnTyping() { keys.forgetOwnTyping() }
  func takeBack(_ count: Int) -> Bool { keys.takeBack(count) }
  func hold(_ isHeld: Bool) { keys.isHeld = isHeld }
  func holdSpaceAgain() { keys.holdSpaceAgain(spacing: Self.spacesNextWord) }

  private func reading(_ text: CursorText) -> TakeBack.Reading {
    TakeBack.Reading(
      field: keys.currentDocumentIdentifier, before: text.before, after: text.after,
      hasSelection: text.hasSelection)
  }

  private func watchForFixes(byKey: Bool) {
    learning.look(fieldReading, box: keys.boxNow, byKey: byKey)
  }

  override func updateProperties() {
    super.updateProperties()
    let phase = dictation.session?.phase ?? .idle
    if !hasFullAccess {
      clearLatestDelivered(notify: false)
    }
    keys.microphoneState = microphoneState(in: phase)
    say(keys.microphoneState)
    var state =
      explainsFullAccess && !hasFullAccess
      ? .needsFullAccess
      : DictationStrip.State(
        phase: phase, waitingText: dictation.waitingText,
        polishProblem: dictation.session?.polishProblem, timeLimit: dictation.session?.timeLimit,
        outside: dictation.note)
    state?.language = dictation.languageSwitch
    state?.polish = dictation.polishToggle
    // Dictation comes first. The pill about a learned word waits for it.
    showsPill = state == nil && learning.pill != nil
    if state == nil, let pill = learning.pill {
      state = DictationStrip.State(
        message: pill.message, offersUndo: pill.offersUndo, isSpoken: false)
    }
    // The last word is still being recorded for a moment after Finish, and the lips still hear it.
    if state?.lips == .writing, dictation.session?.isMicrophoneOn == true {
      state?.lips = .listening
    }
    strip.show(state)
    keys.stripContent = state == nil ? nil : strip
    keys.undoChip = dictation.undoChip
    keys.offersLastDictation = hasFullAccess && latestDelivered != nil
    learning.onScreen(showsPill)
  }

  private func refreshLatestDelivered() {
    guard hasFullAccess else {
      clearLatestDelivered()
      return
    }
    latestDeliveredTask?.cancel()
    latestDeliveredTask = Task { [weak self] in
      let item = await Self.loadLatestDelivered()
      guard let self, !Task.isCancelled else { return }
      guard self.hasFullAccess else {
        self.clearLatestDelivered()
        return
      }
      if self.latestDelivered != item {
        self.latestDelivered = item
        self.setNeedsUpdateProperties()
      }
    }
  }

  private func clearLatestDelivered(notify: Bool = true) {
    latestDeliveredTask?.cancel()
    latestDeliveredTask = nil
    if latestDelivered != nil {
      latestDelivered = nil
      if notify { setNeedsUpdateProperties() }
    }
  }

  private func insertLastDictation() {
    guard hasFullAccess else {
      clearLatestDelivered()
      return
    }
    guard let item = latestDelivered else { return }
    let locale = item.record.language.isEmpty ? nil : Locale(identifier: item.record.language)
    insert(item.displayText, dictatedIn: locale, snippets: item.record.snippets ?? .none)
  }

  @concurrent private static func loadLatestDelivered() async -> DictationHistoryItem? {
    guard !Task.isCancelled else { return nil }
    return try? DictationHistory(appGroup: appGroup)?.latestDelivered()
  }

  /// `locale` is the language the words were dictated in, nil where that is not known.
  func insert(_ text: String, dictatedIn locale: Locale?, snippets: SnippetPresence = .none) {
    KeyboardState.noteTypingDictation()
    let typed = keys.insert(
      {
        let (words, leadingDotIsPartOfWord) = written(
          text, after: $0, dictatedIn: locale, snippets: snippets)
        if snippets.any {
          learning.end()
        } else {
          learning.willType(
            words, before: $0 ?? "", after: keys.typedText.after, in: fieldReading,
            hasFullAccess: hasFullAccess)
        }
        return InsertionSpacing.text(
          words, after: $0, leadingDotIsPartOfWord: leadingDotIsPartOfWord)
      },
      spacing: Self.spacesNextWord)
    UIAccessibility.announce(text)
    Announcement.keyboardChanged.post()
    if let typed { dictation.offerUndo(of: typed, in: self) }
  }

  /// The words as the text around the cursor asks for them: a name already there, a letter's
  /// greeting and sign-off, a sentence already started. Done here, as they are typed, so that
  /// nothing read from the box is saved with the dictation or goes to a company that polishes.
  private func written(
    _ text: String, after before: String?, dictatedIn locale: Locale?, snippets: SnippetPresence
  ) -> (text: String, leadingDotIsPartOfWord: Bool) {
    var written = text
    var leadingDotIsPartOfWord = false
    // All of the field that is read here is what iOS last reported.
    keys.withReportedField {
      let field = keys.reportedField
      guard !field.isPrivate else { return }
      let spellings = CustomDictionaryStore.words(in: appGroup).map(\.word)
      if !snippets.any {
        written = NearbyWriting.text(
          text,
          in: NearbyWriting.Surroundings(
            before: before ?? "", selected: textDocumentProxy.selectedText ?? "",
            after: field.after, takesLetters: takesLetters),
          locale: locale ?? dictation.session?.locale ?? .current,
          savedWords: spellings)
      }
      let rawLanguage = locale?.language.languageCode?.identifier ?? locale?.identifier
      let oracle: ContinuationCasing.OrdinaryWordOracle?
      if !snippets.atStart,
        let baseCode = ContinuationCasing.normalizeLanguage(rawLanguage),
        baseCode != "en",
        let queryWord = ContinuationCasing.ordinaryWordQuery(for: written, language: baseCode)
      {
        let isOrdinary = continuationChecker.isOrdinaryLowercaseWord(queryWord, language: baseCode)
        oracle = { queriedWord, queriedLanguage in
          queriedWord == queryWord && queriedLanguage == baseCode && isOrdinary
        }
      } else {
        oracle = nil
      }
      written = CursorJoint.text(
        written, before: before, after: field.after,
        // The dictionary's words keep their capitals.
        spellings: spellings,
        language: rawLanguage,
        keepStart: snippets.atStart, keepEnd: snippets.atEnd,
        isOrdinaryLowercaseWord: oracle)
      if !snippets.any {
        leadingDotIsPartOfWord = NearbyWriting.startsWithDotfile(written)
      }
    }
    return (written, leadingDotIsPartOfWord)
  }

  /// A box for running text: not one for a search, an address, a number or a form.
  private var takesLetters: Bool {
    let proxy = textDocumentProxy
    return (proxy.keyboardType ?? .default) == .default
      && (proxy.returnKeyType ?? .default) == .default
      && (proxy.textContentType ?? nil) == nil
  }

  /// Whether a space goes before a next word typed after `before`.
  private static func spacesNextWord(_ next: String, after before: String?) -> Bool {
    InsertionSpacing.text(next, after: before) != next
  }

  /// The app's Typing page, read when the keyboard comes up or when a switch changes.
  private func typingOptions() -> TypingOptions {
    let settings = TypingSettingsStore(appGroup: appGroup)?.read() ?? TypingSettings()
    return TypingOptions(
      autocorrects: settings.autocorrect, capitalizes: settings.automaticCapitals,
      typesPeriodOnDoubleSpace: settings.doubleSpacePeriod, swipes: settings.swipeTyping,
      smartPunctuation: settings.smartPunctuation, vibrates: settings.keyVibration)
  }

  /// For a page of the app that points at our microphone: busy when the key shows it is, with our
  /// dictation or with one of the app's that it can end.
  private func say(_ key: MicrophoneKeyState) {
    let isBusy =
      switch key {
      case .starting, .listening, .working: true
      case .ready, .unavailable: false
      }
    dictation.microphoneShows(isBusy: isBusy, in: self)
  }

  private func microphoneState(in phase: DictationSession.Phase) -> MicrophoneKeyState {
    guard hasFullAccess else { return .unavailable }
    // The app's dictation can be ended from here even where this keyboard cannot record.
    if let outside = dictation.outside { return outside.isRecording ? .listening : .working }
    guard dictation.session?.canRecord != false else { return .unavailable }
    switch phase {
    case .idle, .failed: return .ready
    case .starting: return .starting
    case .listening: return .listening
    case .transcribing, .polishing: return .working
    }
  }

  private func microphoneTapped() {
    if hasFullAccess {
      dictation.microphoneTapped(in: self)
    } else {
      explainsFullAccess = true
      setNeedsUpdateProperties()
    }
  }

  /// Typing on puts a message away, so the suggestions come back.
  private func typed() {
    watchForFixes(byKey: true)
    dictation.forgetOffer()
    dictation.touched(self)
    dictation.messageSeen()
    guard explainsFullAccess else { return }
    explainsFullAccess = false
    setNeedsUpdateProperties()
  }

  private func closeStrip() {
    dictation.touched(self)
    explainsFullAccess = false
    dictation.dismiss()
    setNeedsUpdateProperties()
  }

  private func updateHeight() {
    let wanted = keys.preferredHeight
    for height in heights where height.constant != wanted {
      height.constant = wanted
    }
  }

  @objc private func hostResigned() { dictation.appResigned(self) }

  @objc private func hostBecameActive() {
    applyAppearance()
    refreshLatestDelivered()
    dictation.appBecameActive(self)
  }

  private func applyAppearance() {
    let preference = AppearanceSettingsStore(appGroup: appGroup)?.read().preference ?? .system
    let style = preference.userInterfaceStyle
    if overrideUserInterfaceStyle != style {
      overrideUserInterfaceStyle = style
    }
    (inputView as? KeyboardInputView)?.applyAppearanceBackdrop(preference)
  }

  @objc private func hostLeft() { dictation.appLeft(self) }
}
