import EnviousWisprCore
import Foundation
import Observation

/// What was dictated before, for the app's history.
@MainActor @Observable public final class PastDictations {
  /// Why a dictation is still as it was.
  public enum Problem: Equatable, Sendable {
    case speech(DictationSession.Problem)
    case polish(PolishProblem)
    /// The iPhone would not take it, most likely because it is full.
    case notSaved
  }

  /// Newest first. Nil until they have been read.
  public private(set) var all: [DictationHistoryItem]?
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
      if let history { await Self.read(history, purging: all == nil) } else { nil }
    all = found ?? all ?? []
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

  /// Writes a dictation again from what was heard, with the dictionary and the AI polish of today.
  /// When polish was asked for and fails, the words stay as they are, and this says why.
  public func writeAgain(_ item: DictationHistoryItem) async -> Problem? {
    guard let history, item.canBeWrittenAgain, let heard = item.record.rawText,
      writing.insert(item.id).inserted
    else { return nil }
    defer { writing.remove(item.id) }
    let locale = Locale(identifier: item.record.language)
    let words = await cleanup.clean(heard, locale: locale)
    var text = words.text
    let limit = { @Sendable [pause] in try await pause(DictationSession.Limits().polish) }
    let choice: PolishChoice =
      words.shouldPolish(locale: locale)
      ? PolishChoice(onDevice, polisher) : .off
    switch choice {
    case .off: break
    case .onDevice(let onDevice):
      let resolved = words.resolvingPolish(
        await onDevice.polish(words.textForPolish, locale: locale, orGiveUpAfter: limit))
      // The words stay as they are.
      guard resolved.didPolish else {
        let result = CloudPolishResult(
          text: resolved.text, didPolish: false, fallbackReason: resolved.fallbackReason)
        return PolishProblem(source: .thisIPhone, result: result).map { .polish($0) }
      }
      text = resolved.text
    case .cloud(let polisher, let model):
      let resolved = words.resolvingPolish(
        await polisher.polish(
          words.textForPolish, with: model, locale: locale, orGiveUpAfter: limit))
      guard resolved.didPolish else {
        return resolved.fallbackReason.map {
          .polish(PolishProblem(provider: model.provider, reason: $0))
        }
      }
      text = resolved.text
    }
    let problem = await Self.replaceText(of: item.id, with: text, in: history)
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
    _ history: DictationHistory, purging: Bool
  ) async -> [DictationHistoryItem]? {
    if purging { _ = try? history.purgeExpired() }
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
            usedSnippets: words.usedSnippets)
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
    of id: UUID, with text: String, in history: DictationHistory
  ) async -> Problem? {
    guard !text.isEmpty else { return nil }
    return saving {
      let claim = try history.store.claim(id: id, owner: history.owner)
      try history.store.updateFinalText(text, claim: claim)
    }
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
