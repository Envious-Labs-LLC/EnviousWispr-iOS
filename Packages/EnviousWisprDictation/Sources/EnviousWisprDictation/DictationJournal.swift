import EnviousWisprCore
import Foundation

/// Words no field has taken, with the saved copy that goes when they are.
struct WaitingText: Sendable, Equatable {
  let text: String
  var claim: DictationClaim?
  /// False when only this process has the words. The claim is then their recording.
  var isSaved = false
  /// Why they were not polished, to say once they are typed.
  var polishProblem: PolishProblem?
}

/// Saves a dictation while it happens, in the folder the app and the keyboard share, because iOS
/// can close either at any moment. The work is done in order and off the main thread, and a
/// dictation goes on when it cannot be saved. Nothing stays once its words are in a field.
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

  /// When a full iPhone takes no more audio, the saved recording ends there.
  private static let mostUnsavedAudio = 30 * SpeechAudio.bytesPerSecond

  let staleAfter: TimeInterval

  private let queue = DispatchSerialQueue(label: "com.enviouswispr.journal")
  public nonisolated var unownedExecutor: UnownedSerialExecutor {
    queue.asUnownedSerialExecutor()
  }

  private let store: DictationStore
  private let owner: DictationOwner
  /// The dictation going on, or the one that failed and can be tried again.
  private var current: DictationClaim?
  private var unsavedAudio = Data()
  private var hasPurged = false

  public init(store: DictationStore, owner: DictationActorKind) {
    self.store = store
    self.owner = DictationOwner(kind: owner)
    staleAfter = store.staleAfter
  }

  /// Nil when this process may not use the folder the app and the keyboard share.
  public init?(appGroup: String, owner: DictationActorKind) {
    guard
      let folder = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup)
    else { return nil }
    self.init(store: DictationStore(rootURL: folder.appending(path: "Dictations")), owner: owner)
  }

  // MARK: - The dictation going on

  nonisolated func begin(language: String) {
    inOrder { journal in
      journal.current = try? journal.store.begin(owner: journal.owner, language: language)
      journal.unsavedAudio = Data()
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
      if let current = journal.current { try? journal.store.finishCapture(claim: current) }
    }
  }

  /// The words as they are before AI polish, which can take seconds. The app keeps its recording
  /// instead: a keyboard may be on screen, and would offer the draft next to the words before it.
  nonisolated func saveDraft(_ text: String) {
    inOrder { journal in
      guard let current = journal.current else { return }
      if journal.owner.kind == .app {
        try? journal.store.heartbeat(claim: current)
      } else {
        try? journal.store.saveText(raw: text, final: text, claim: current)
      }
    }
  }

  /// Nil when another keyboard took the recording over, and offers its words.
  func keep(_ text: String) -> WaitingText? {
    defer { current = nil }
    guard let current else { return WaitingText(text: text) }
    do {
      try store.saveText(raw: text, final: text, claim: current)
      if owner.kind == .app { forgetWordsOfTheApp(before: current.recordID) }
      return WaitingText(text: text, claim: current, isSaved: true)
    } catch DictationStoreError.staleClaim, DictationStoreError.recordNotFound {
      return nil
    } catch {
      return WaitingText(text: text, claim: current)
    }
  }

  /// The app puts what was said on the clipboard, and that holds only the last thing. The keyboard
  /// must not offer more, or it would type again what the person has pasted.
  private func forgetWordsOfTheApp(before newest: UUID) {
    for record in (try? store.records()) ?? []
    where record.id != newest && record.state == .ready && record.owner.kind == .app {
      try? store.cancel(claim: DictationClaim(record))
    }
  }

  nonisolated func fail(_ reason: String) {
    inOrder { journal in
      if let current = journal.current { try? journal.store.fail(reason: reason, claim: current) }
    }
  }

  /// The words arrived, or nobody wants them.
  nonisolated func discard() {
    inOrder { journal in
      if let current = journal.current { try? journal.store.cancel(claim: current) }
      journal.current = nil
      journal.unsavedAudio = Data()
    }
  }

  // MARK: - What others left

  /// `mine`: recordings whose words this process still has.
  func leftovers(besides mine: Set<UUID>) -> Leftovers {
    if !hasPurged {
      hasPurged = true
      _ = try? store.purgeExpired()
    }
    // The store lists the newest first; words belong in the order they were said.
    let records = ((try? store.records()) ?? []).reversed().filter {
      $0.id != current?.recordID && !mine.contains($0.id)
    }
    let texts = records.compactMap { record -> WaitingText? in
      guard record.state == .ready, let text = record.finalText else { return nil }
      return WaitingText(
        text: text,
        claim: DictationClaim(record), isSaved: true)
    }

    let unfinished = records.filter { $0.state == .recording || $0.state == .captured }
    let isAbandoned = { [staleAfter] (record: DictationRecord) in
      Date().timeIntervalSince(record.heartbeatAt) >= staleAfter
    }
    let recording = unfinished.first(where: isAbandoned) ?? records.last { $0.state == .failed }
    return Leftovers(
      texts: texts, recording: recording?.id,
      mayFindMoreLater: !unfinished.allSatisfy(isAbandoned))
  }

  /// Makes a recording someone left this process's own. Nil when it is gone, empty, or still
  /// somebody else's.
  func takeUp(_ id: UUID) -> Recording? {
    guard let found = try? store.record(id: id), let claim = try? store.claim(id: id, owner: owner),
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

  nonisolated func remove(_ claims: [DictationClaim]) {
    inOrder { journal in
      for claim in claims { try? journal.store.cancel(claim: claim) }
    }
  }

  // MARK: -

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
  /// The claim a record has now: removing it must not need room for a new one.
  fileprivate init(_ record: DictationRecord) {
    self.init(recordID: record.id, owner: record.owner, claimNumber: record.claimNumber)
  }
}
