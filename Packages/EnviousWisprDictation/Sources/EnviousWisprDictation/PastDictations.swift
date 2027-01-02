import EnviousWisprCore
import Foundation
import Observation

/// A one-off polish choice for writing a past dictation again, without changing saved settings.
public enum PolishChoiceOverride: Equatable, Sendable {
  case current
  case off
  case onDevice
  case cloud(CloudPolishModel)
}

/// What was dictated before, for the app's history.
@MainActor @Observable public final class PastDictations {
  /// Why a dictation is still as it was.
  public enum Problem: Equatable, Sendable {
    case speech(DictationSession.Problem)
    case polish(PolishProblem)
    /// Short or snippet-only dictations are skipped by AI polish.
    case notEligibleForPolish
    /// The iPhone would not take it, most likely because it is full.
    case notSaved
    /// The words were changed elsewhere after the new version was made from them.
    case changed
  }

  /// A dictation written again, waiting for a yes. Nothing of it is saved.
  public struct NewVersion: Equatable, Sendable {
    public let id: UUID
    public let current: String
    public let new: String
    public let snippets: SnippetPresence

    public init(id: UUID, current: String, new: String, snippets: SnippetPresence = .none) {
      self.id = id
      self.current = current
      self.new = new
      self.snippets = snippets
    }
  }

  /// What came of writing a dictation again.
  public enum Rewrite: Equatable, Sendable {
    case newVersion(NewVersion)
    case same
    case problem(Problem)
  }

  /// Newest first. Nil until they have been read.
  public private(set) var all: [DictationHistoryItem]?
  /// Goes up each time they have been read, also when that found nothing new. A deleted one leaves
  /// `all` before its file is gone, so whoever looks at the files waits for this.
  public private(set) var timesRead = 0
  /// Those being written again.
  public private(set) var writing: Set<UUID> = []

  /// Nil when this app may not use the folder it shares with the keyboard.
  @ObservationIgnored private let history: DictationHistory?
  @ObservationIgnored private let speech: any SpeechTranscribing
  @ObservationIgnored private let cleanup: SpeechCleanup
  @ObservationIgnored private let polisher: any TextPolishing
  @ObservationIgnored private let onDevice: (any OnDevicePolishing)?
  @ObservationIgnored private let pause: DictationSession.Pause

  public init(
    history: DictationHistory?, speech: any SpeechTranscribing, cleanup: SpeechCleanup,
    polisher: any TextPolishing, onDevice: (any OnDevicePolishing)? = nil,
    pause: @escaping DictationSession.Pause = { try await Task.sleep(for: $0) }
  ) {
    self.history = history
    self.speech = speech
    self.cleanup = cleanup
    self.polisher = polisher
    self.onDevice = onDevice
    self.pause = pause
  }

  public func matching(_ search: String) -> [DictationHistoryItem] {
    let search = search.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let all, !search.isEmpty else { return all ?? [] }
    return all.filter { $0.displayText.localizedStandardContains(search) }
  }

  public func refresh() async {
    let found: [DictationHistoryItem]? =
      if let history { await Self.read(history) } else { nil }
    all = found ?? all ?? []
    timesRead += 1
  }

  /// Turns the recording of a dictation that failed into words. Returns what is still wrong.
  public func tryAgain(_ item: DictationHistoryItem) async -> Problem? {
    guard let history, writing.insert(item.id).inserted else { return nil }
    defer { writing.remove(item.id) }
    let problem = await Self.transcribe(item.id, in: history, with: speech, cleanup)
    await refresh()
    return problem
  }

  /// Whether writing a dictation again also polishes it.
  public var polishes: Bool {
    if case .off = PolishChoice(onDevice, polisher) { false } else { true }
  }

  /// Writes a dictation again from what was heard, with the dictionary and either the saved AI
  /// polish choice or a one-off override, and saves nothing: `keep` does that. Nil when it
  /// cannot be written again, or is being now.
  public func writeAgain(
    _ item: DictationHistoryItem, using override: PolishChoiceOverride = .current
  ) async -> Rewrite? {
    guard history != nil, item.canBeWrittenAgain, let heard = item.record.rawText,
      writing.insert(item.id).inserted
    else { return nil }
    defer { writing.remove(item.id) }
    let locale = Locale(identifier: item.record.language)
    let words = await cleanup.clean(heard, locale: locale, forceCleanup: override == .off)
    var text = words.text
    var snippets = words.snippets
    let limit = { @Sendable [pause] in try await pause(DictationSession.Limits().polish) }
    let choice: PolishChoice
    if !words.shouldPolish(locale: locale) {
      switch override {
      case .current, .off:
        choice = .off
      case .onDevice, .cloud:
        return .problem(.notEligibleForPolish)
      }
    } else {
      switch override {
      case .current:
        choice = PolishChoice(onDevice, polisher)
      case .off:
        choice = .off
      case .onDevice:
        guard let onDevice, onDevice.isReady else {
          return .problem(.polish(PolishProblem(source: .thisIPhone, reason: .modelUnavailable)))
        }
        choice = .onDevice(onDevice)
      case .cloud(let model):
        choice = .cloud(polisher, model)
      }
    }
    let englishVetoed = EmptyOutputFloor.isExplicitUnmappedLanguage(locale.identifier)
    switch choice {
    case .off: break
    case .onDevice(let onDevice):
      let resolved = words.resolvingPolish(
        await onDevice.polish(words.textForPolish, locale: locale, orGiveUpAfter: limit))
      // The words stay as they are.
      guard resolved.didPolish else {
        let result = CloudPolishResult(
          text: resolved.text, didPolish: false, fallbackReason: resolved.fallbackReason)
        return PolishProblem(source: .thisIPhone, result: result).map { .problem(.polish($0)) }
          ?? .same
      }
      let recovered = EmptyOutputFloor.recover(
        candidate: resolved.text,
        deterministicFallback: words.text,
        rawASR: words.heard,
        language: locale.identifier,
        englishVetoed: englishVetoed
      )
      text = recovered
      snippets = recovered != resolved.text ? words.snippets : resolved.snippets
    case .cloud(let polisher, let model):
      let resolved = words.resolvingPolish(
        await polisher.polish(
          words.textForPolish, with: model, locale: locale, orGiveUpAfter: limit))
      guard resolved.didPolish else {
        return resolved.fallbackReason.map {
          .problem(.polish(PolishProblem(provider: model.provider, reason: $0)))
        } ?? .same
      }
      let recovered = EmptyOutputFloor.recover(
        candidate: resolved.text,
        deterministicFallback: words.text,
        rawASR: words.heard,
        language: locale.identifier,
        englishVetoed: englishVetoed
      )
      text = recovered
      snippets = recovered != resolved.text ? words.snippets : resolved.snippets
    }
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      text != item.displayText
    else { return .same }
    return .newVersion(
      NewVersion(id: item.id, current: item.displayText, new: text, snippets: snippets))
  }

  /// Puts the new words in the place of the ones they were compared with.
  public func keep(_ version: NewVersion) async -> Problem? {
    guard let history, writing.insert(version.id).inserted else { return nil }
    defer { writing.remove(version.id) }
    let problem = await Self.replaceText(of: version, in: history)
    await refresh()
    return problem
  }

  /// False when some are still there.
  public func delete(_ ids: [UUID]) async -> Bool {
    guard let history else { return false }
    let gone = Set(ids)
    all?.removeAll { gone.contains($0.id) }
    await Self.delete(ids, from: history)
    await refresh()
    return all?.contains { gone.contains($0.id) } != true
  }

  // MARK: - Off the main thread

  @concurrent private static func read(
    _ history: DictationHistory
  ) async -> [DictationHistoryItem]? {
    _ = try? history.purgeExpired()
    return try? history.items()
  }

  /// Nobody knows what was chosen when it was recorded, so the words are not polished unasked.
  @concurrent private static func transcribe(
    _ id: UUID, in history: DictationHistory, with speech: any SpeechTranscribing,
    _ cleanup: SpeechCleanup
  ) async -> Problem? {
    var begun: (claim: DictationClaim, audio: Data, language: String)?
    if let problem = saving({ begun = try history.beginAudioRetry(id: id) }) { return problem }
    guard let (claim, audio, language) = begun else { return nil }
    let locale = Locale(identifier: language)
    var problem: Problem?
    do {
      let heard = try await speech.transcribe(audio, locale: locale)
      let words = await cleanup.clean(heard, locale: locale)
      problem =
        words.text.isEmpty
        ? .speech(.nothingHeard)
        : saving {
          try history.store.finishDelivery(
            claim: claim, raw: words.heard, final: words.text,
            snippets: words.snippets)
        }
    } catch {
      problem = .speech(DictationSession.Problem(error))
    }
    if problem != nil {
      try? history.store.fail(reason: DictationJournal.setAside, claim: claim)
    }
    return problem
  }

  @concurrent private static func replaceText(
    of version: NewVersion, in history: DictationHistory
  ) async -> Problem? {
    var hasChanged = false
    let problem = saving {
      // Claimed first: whoever held the words before can no longer write them.
      let claim = try history.store.claim(id: version.id, owner: history.owner)
      let record = try history.store.record(id: version.id)
      hasChanged = (record?.finalText ?? record?.rawText ?? "") != version.current
      if !hasChanged {
        try history.store.updateFinalText(version.new, snippets: version.snippets, claim: claim)
      }
    }
    return problem ?? (hasChanged ? .changed : nil)
  }

  @concurrent private static func delete(_ ids: [UUID], from history: DictationHistory) async {
    for id in ids { try? history.delete(id: id) }
  }

  /// Also nil when a keyboard or a deletion came first: the list then shows what became of it.
  nonisolated private static func saving(_ write: () throws -> Void) -> Problem? {
    do {
      try write()
      return nil
    } catch is DictationStoreError {
      return nil
    } catch is DictationHistoryError {
      return nil
    } catch {
      return .notSaved
    }
  }
}

extension DictationHistoryItem {
  /// Words that wait in the keyboard are its own until they are in a field.
  public var canBeWrittenAgain: Bool { status == .delivered && canReprocessText }
}
