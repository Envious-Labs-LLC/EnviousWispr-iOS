import EnviousWisprCore
import Foundation

/// Words no field has taken, with the saved copy that goes when they are.
struct WaitingText: Sendable, Equatable {
  let words: Transcript
  var claim: DictationClaim?
  /// False when only this process has the words. The claim is then their recording.
  var isSaved = false
  /// Why they were not polished, to say once they are typed.
  var polishProblem: PolishProblem?
  /// When their dictation began.
  var startedAt: Date?
  /// The app put them on the clipboard, so they are not only here.
  var isOnClipboard = false
}

/// A dictation the app or a keyboard is working on now.
public struct LiveDictation: Equatable, Sendable {
  public let id: UUID
  public let startedAt: Date
  /// Still listening. Once false, its words are being written.
  public let isRecording: Bool
}

/// Saves a dictation while it happens, in the folder the app and the keyboard share, because iOS
/// can close either at any moment. The work is done in order and off the main thread, and a
/// dictation goes on when it cannot be saved. Once its words are in a field, they stay for the
/// app's history, and their audio goes.
public actor DictationJournal {
  /// What earlier keyboards and apps were closed on.
  struct Leftovers: Sendable {
    /// Oldest first.
    var texts: [WaitingText] = []
    /// A recording that never became text.
    var recording: UUID?
    /// Whoever made a recording may still be working on it.
    var mayFindMoreLater = false
  }

  struct Recording: Sendable {
    let audio: Data
    let language: String
    /// Why it did not become text. The person decides whether to try again.
    let failure: String?
  }

  /// The reason saved with a failed recording that only the history offers now.
  static let setAside = "setAside"

  /// When a full iPhone takes no more audio, the saved recording ends there.
  private static let mostUnsavedAudio = 30 * SpeechAudio.bytesPerSecond

  let staleAfter: TimeInterval

  private let queue = DispatchSerialQueue(label: "com.enviouswispr.journal")
  public nonisolated var unownedExecutor: UnownedSerialExecutor {
    queue.asUnownedSerialExecutor()
  }

  private let store: DictationStore
  private let owner: DictationOwner
  /// Tells whoever watches the folder that a dictation in it has changed.
  private let onChange: (@Sendable () -> Void)?
  /// The dictation going on, or the one that failed and can be tried again.
  private var current: DictationClaim?
  private var unsavedAudio = Data()
  private var hasPurged = false
  /// Whether the last draft is where a later process would find the words.
  private var isDraftKept = false

  public init(
    store: DictationStore, owner: DictationActorKind, onChange: (@Sendable () -> Void)? = nil
  ) {
    self.store = store
    self.owner = DictationOwner(kind: owner)
    self.onChange = onChange
    staleAfter = store.staleAfter
  }

  /// Nil when this process may not use the folder the app and the keyboard share.
  public init?(
    appGroup: String, owner: DictationActorKind, onChange: (@Sendable () -> Void)? = nil
  ) {
    guard
      let folder = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup)
    else { return nil }
    let retentionStore = AudioRetentionSettingsStore(rootURL: folder)
    let store = DictationStore(
      rootURL: folder.appending(path: "Dictations"),
      retentionIntervalProvider: { retentionStore.retentionInterval })
    self.init(store: store, owner: owner, onChange: onChange)
  }

  // MARK: - The dictation going on

  nonisolated func begin(language: String, startedAt: Date) {
    inOrder { journal in
      journal.current = try? journal.store.begin(
        owner: journal.owner, language: language, startedAt: startedAt)
      journal.unsavedAudio = Data()
      journal.onChange?()
    }
  }

  /// The person switched while speaking. A later process must hear it the same way.
  nonisolated func changeLanguage(_ language: String) {
    inOrder { journal in
      if let current = journal.current {
        try? journal.store.setLanguage(language, claim: current)
      }
    }
  }

  nonisolated func add(_ piece: Data) {
    inOrder { journal in
      guard journal.current != nil, journal.unsavedAudio.count < Self.mostUnsavedAudio else {
        return
      }
      journal.unsavedAudio.append(piece)
      if journal.unsavedAudio.count >= SpeechAudio.bytesPerSecond { journal.saveAudio() }
    }
  }

  nonisolated func finishAudio() {
    inOrder { journal in
      journal.saveAudio()
      journal.unsavedAudio = Data()
      if let current = journal.current {
        try? journal.store.finishCapture(claim: current)
        journal.onChange?()
        journal.keepAlive(current)
      }
    }
  }

  /// Writing and polishing can outlast `staleAfter`, after which a keyboard would take the app's
  /// recording for one that was left.
  private func keepAlive(_ claim: DictationClaim) {
    guard owner.kind == .app else { return }
    let wait = max(staleAfter / 3, 1)
    Task { [weak self] in
      repeat {
        do { try await Task.sleep(for: .seconds(wait)) } catch { return }
      } while await self?.beat(claim) == true
    }
  }

  /// False once the dictation is no longer being written.
  private func beat(_ claim: DictationClaim) -> Bool {
    guard current == claim else { return false }
    return (try? store.heartbeat(claim: claim)) != nil
  }

  /// The words as they are before AI polish, which can take seconds. The app keeps its recording
  /// instead: a keyboard may be on screen, and would offer the draft next to the words before it.
  nonisolated func saveDraft(_ draft: Transcript) {
    inOrder { journal in
      journal.isDraftKept = false
      guard let current = journal.current else {
        // The app's recording is all it keeps here, so a draft has nothing to add.
        journal.isDraftKept = journal.owner.kind == .app
        return
      }
      if journal.owner.kind == .app {
        try? journal.store.heartbeat(claim: current)
        journal.isDraftKept = true
      } else {
        journal.isDraftKept =
          (try? journal.store.saveText(
            raw: draft.heard, final: draft.text, claim: current,
            snippets: draft.snippets)) != nil
      }
    }
  }

  /// Returns once the last draft has been written. False when it could not be.
  nonisolated func flushedDraft() async -> Bool {
    await withCheckedContinuation { continuation in
      inOrder { journal in continuation.resume(returning: journal.isDraftKept) }
    }
  }

  /// Nil when another keyboard took the recording over, and offers its words.
  func keep(_ words: Transcript, onClipboard: Bool) -> WaitingText? {
    defer {
      current = nil
      onChange?()
    }
    var kept = WaitingText(words: words, isOnClipboard: onClipboard)
    guard var current else { return kept }
    if let taken = takeBack(current) { current = taken }
    kept.claim = current
    do {
      try store.saveText(
        raw: words.heard, final: words.text, claim: current, isOnClipboard: onClipboard,
        snippets: words.snippets)
      makeWay(for: current.recordID, nowhereElseToo: !onClipboard)
      kept.isSaved = true
      kept.startedAt = (try? store.record(id: current.recordID))?.createdAt
      return kept
    } catch DictationStoreError.staleClaim, DictationStoreError.recordNotFound {
      return nil
    } catch {
      return kept
    }
  }

  /// A recording that failed here and that a keyboard, by coming up, only offers to try again.
  /// This process has its words now, so it is its own once more.
  private func takeBack(_ lost: DictationClaim) -> DictationClaim? {
    guard let record = try? store.record(id: lost.recordID), record.state == .failed,
      DictationClaim(record) != lost
    else { return nil }
    return try? store.claim(id: lost.recordID, owner: owner, onlyWithoutWords: true)
  }

  /// Newer words were typed, or now wait: older waiting words stop being offered. Words that are
  /// nowhere else go only for newer ones that are nowhere else either.
  private func makeWay(for newest: UUID, nowhereElseToo: Bool) {
    guard let newer = (try? store.record(id: newest))?.createdAt else { return }
    for record in (try? store.records()) ?? []
    where record.state == .ready && record.createdAt < newer
      && (nowhereElseToo || record.isOnClipboard == true)
    {
      putAway(record)
    }
  }

  /// Into the history, without the recording. One the history refuses stays as it is: nobody has
  /// typed these words, so they are never deleted.
  @discardableResult
  private func putAway(_ record: DictationRecord) -> Bool {
    let words = Transcript(record)
    return
      (try? store.finishDelivery(
        claim: DictationClaim(record), raw: words.heard, final: words.text,
        snippets: words.snippets)) != nil
  }

  nonisolated func fail(_ reason: String) {
    inOrder { journal in
      if let current = journal.current { try? journal.store.fail(reason: reason, claim: current) }
      journal.onChange?()
    }
  }

  nonisolated func delivered(_ words: Transcript) {
    inOrder { journal in
      if let current = journal.current {
        journal.makeWay(for: current.recordID, nowhereElseToo: false)
        journal.file(words, claim: current)
      }
      journal.current = nil
    }
  }

  /// The person closed a failed recording. The history still offers it, and keyboards do not.
  nonisolated func setAside() {
    inOrder { journal in
      if let current = journal.current {
        try? journal.store.fail(reason: Self.setAside, claim: current)
      }
      journal.current = nil
      journal.onChange?()
    }
  }

  /// Nothing worth keeping, or the person threw it away.
  nonisolated func discard() {
    inOrder { journal in
      let had = journal.current
      if let had { try? journal.store.cancel(claim: had) }
      journal.current = nil
      journal.unsavedAudio = Data()
      if had != nil { journal.onChange?() }
    }
  }

  /// Lets go of a failed recording that another process has the words of by now. True when it did.
  func letGoOfWrittenRecording() -> Bool {
    guard let mine = current, let record = try? store.record(id: mine.recordID),
      record.state == .ready || record.state == .delivered, DictationClaim(record) != mine
    else { return false }
    current = nil
    return true
  }

  /// The dictation this process is making now.
  func currentID() -> UUID? { current?.recordID }

  /// Still `recording` on disk, whether or not anyone is alive to end it.
  func isStillRecording(_ id: UUID) -> Bool {
    (try? store.record(id: id))?.state == .recording
  }

  /// The newest dictation of the app, or of a keyboard, that is still being made. One that has
  /// stopped giving signs of life is left behind, not being made.
  func liveDictation(of kind: DictationActorKind) -> LiveDictation? {
    let records = (try? store.records()) ?? []
    let live = records.first {
      $0.owner.kind == kind && ($0.state == .recording || $0.state == .captured)
        && !store.isAbandoned($0)
    }
    return live.map {
      LiveDictation(id: $0.id, startedAt: $0.createdAt, isRecording: $0.state == .recording)
    }
  }

  // MARK: - What others left

  /// `mine`: recordings whose words this process still has. Words on the clipboard wait
  /// `clipboardWordsWait` seconds, and then only the history has them.
  func leftovers(
    besides mine: Set<UUID>, clipboardWordsWait: TimeInterval = .infinity
  ) -> Leftovers {
    if !hasPurged {
      hasPurged = true
      _ = try? store.purgeExpired()
    }
    // The store lists the newest first; words belong in the order they were said.
    let records = ((try? store.records()) ?? []).reversed().filter {
      $0.id != current?.recordID && !mine.contains($0.id)
    }
    // Also for words that no process said were waiting, as a keyboard closed during polish
    // leaves them.
    let ready = records.filter { $0.state == .ready }
    let newestCopied = ready.last { $0.isOnClipboard == true }?.createdAt
    let newestNowhereElse = ready.last { $0.isOnClipboard != true }?.createdAt
    func hasWaitedEnough(_ record: DictationRecord) -> Bool {
      if let newer = newestNowhereElse, record.createdAt < newer { return true }
      guard record.isOnClipboard == true else { return false }
      if let newer = newestCopied, record.createdAt < newer { return true }
      return store.currentDate.timeIntervalSince(record.updatedAt) >= clipboardWordsWait
    }
    let texts = ready.compactMap { record -> WaitingText? in
      if hasWaitedEnough(record), putAway(record) { return nil }
      return WaitingText(
        words: Transcript(record), claim: DictationClaim(record), isSaved: true,
        startedAt: record.createdAt, isOnClipboard: record.isOnClipboard == true)
    }

    let unfinished = records.filter { $0.state == .recording || $0.state == .captured }
    let failed = records.last { $0.state == .failed && $0.failureReason != Self.setAside }
    let recording = unfinished.first { store.isAbandoned($0) } ?? failed
    return Leftovers(
      texts: texts, recording: recording?.id,
      mayFindMoreLater: !unfinished.allSatisfy { store.isAbandoned($0) })
  }

  /// Makes a recording someone left this process's own. Nil when it is gone, empty, still
  /// somebody else's, or has its words by now.
  func takeUp(_ id: UUID) -> Recording? {
    guard let found = try? store.record(id: id),
      let claim = try? store.claim(id: id, owner: owner, onlyWithoutWords: true),
      let audio = try? store.audio(id: id)
    else { return nil }
    current = claim
    guard !audio.isEmpty else {
      discard()
      return nil
    }
    // Someone took it up before and was closed too, so never again without being asked.
    let wasTried = found.claimNumber > 1
    return Recording(
      audio: audio, language: found.language,
      failure: found.state == .failed || wasTried ? found.failureReason ?? "" : nil)
  }

  /// The person threw them away while they were being saved.
  nonisolated func discard(_ kept: WaitingText) {
    inOrder { journal in
      if let claim = kept.claim { try? journal.store.cancel(claim: claim) }
    }
  }

  /// These words are in a field now. Nobody offers them again.
  nonisolated func settle(_ text: WaitingText) {
    inOrder { journal in
      if let claim = text.claim { journal.file(text.words, claim: claim) }
    }
  }

  /// The person turned these words down: into the history. Nobody typed them, so ones the history
  /// refuses stay saved.
  nonisolated func turnDown(_ text: WaitingText) {
    inOrder { journal in
      guard let claim = text.claim else { return }
      _ = try? journal.store.finishDelivery(
        claim: claim, raw: text.words.heard, final: text.words.text,
        snippets: text.words.snippets)
    }
  }

  /// The app's words typed themselves. Like any dictation just typed, they take older words on the
  /// clipboard off the strip.
  nonisolated func typedByThemselves(_ text: WaitingText) {
    inOrder { journal in
      guard let claim = text.claim else { return }
      journal.makeWay(for: claim.recordID, nowhereElseToo: false)
      journal.file(text.words, claim: claim)
    }
  }

  // MARK: -

  /// Into the history. A full iPhone may refuse, and words must never be offered twice, so then
  /// they go.
  private func file(_ words: Transcript, claim: DictationClaim) {
    do {
      try store.finishDelivery(
        claim: claim, raw: words.heard, final: words.text,
        snippets: words.snippets)
    } catch DictationStoreError.invalidStateTransition(_, .delivered, _) {
      // Another process has put them away meanwhile: the history has them.
    } catch {
      try? store.cancel(claim: claim)
    }
  }

  private func saveAudio() {
    guard let current, !unsavedAudio.isEmpty,
      (try? store.appendAudio(unsavedAudio, claim: current)) != nil
    else { return }
    unsavedAudio = Data()
  }

  private nonisolated func inOrder(
    _ work: @escaping @Sendable (isolated DictationJournal) -> Void
  ) {
    queue.async { self.assumeIsolated(work) }
  }
}

extension DictationClaim {
  /// The claim a record has now, which saves writing a new one.
  fileprivate init(_ record: DictationRecord) {
    self.init(recordID: record.id, owner: record.owner, claimNumber: record.claimNumber)
  }
}

extension Transcript {
  fileprivate init(_ record: DictationRecord) {
    let text = record.finalText ?? ""
    self.init(heard: record.rawText ?? text, text: text, snippets: record.snippets ?? .none)
  }
}
