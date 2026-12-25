import EnviousWisprCore
import Foundation

/// Saves a dictation while it happens, in the folder the app and the keyboard share, because iOS
/// can close either at any moment. The work is done in order and off the main thread, and a
/// dictation goes on when it cannot be saved. Nothing stays once its words are in a field.
public actor DictationJournal {
  /// What earlier keyboards and apps were closed on.
  struct Leftovers: Sendable {
    /// Words nobody took, oldest first.
    var texts: [String] = []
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
  /// Words that could not be saved. They wait as long as this process runs.
  private var unsavedTexts: [(text: String, claim: DictationClaim?)] = []
  /// The saved words the person has been offered.
  private var offered: Set<UUID> = []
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

  /// The words wait until someone takes them.
  nonisolated func keep(_ text: String) {
    inOrder { journal in
      let claim = journal.current
      journal.current = nil
      guard let claim else { return journal.unsavedTexts.append((text, nil)) }
      do {
        try journal.store.saveText(raw: text, final: text, claim: claim)
        journal.offered.insert(claim.recordID)
      } catch DictationStoreError.staleClaim, DictationStoreError.recordNotFound {
        // Another keyboard took the recording over, and offers its words.
      } catch {
        journal.unsavedTexts.append((text, claim))
      }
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

  func leftovers() -> Leftovers {
    if !hasPurged {
      hasPurged = true
      _ = try? store.purgeExpired()
    }
    let mine = Set(([current] + unsavedTexts.map(\.claim)).compactMap { $0?.recordID })
    let records = ((try? store.records()) ?? []).filter { !mine.contains($0.id) }
    let ready = records.filter { $0.state == .ready }
    offered = Set(ready.map(\.id))

    let unfinished = records.filter { $0.state == .recording || $0.state == .captured }
    let isAbandoned = { [staleAfter] (record: DictationRecord) in
      Date().timeIntervalSince(record.heartbeatAt) >= staleAfter
    }
    let recording = unfinished.first(where: isAbandoned) ?? records.first { $0.state == .failed }
    return Leftovers(
      texts: ready.reversed().compactMap(\.finalText) + unsavedTexts.map(\.text),
      recording: recording?.id,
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

  nonisolated func removeWaitingTexts() {
    inOrder { journal in
      for id in journal.offered {
        guard let claim = try? journal.store.claim(id: id, owner: journal.owner) else { continue }
        try? journal.store.cancel(claim: claim)
      }
      for case let claim? in journal.unsavedTexts.map(\.claim) {
        try? journal.store.cancel(claim: claim)
      }
      journal.offered = []
      journal.unsavedTexts = []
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
