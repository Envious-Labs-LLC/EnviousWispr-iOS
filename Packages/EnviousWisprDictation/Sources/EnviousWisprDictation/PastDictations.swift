import EnviousWisprCore
import Foundation
import Observation

/// What was dictated before, for the app's history.
@MainActor @Observable public final class PastDictations {
  /// Newest first. Nil until they have been read.
  public private(set) var all: [DictationHistoryItem]?
  /// Those being written again.
  public private(set) var writing: Set<UUID> = []

  /// Nil when this app may not use the folder it shares with the keyboard.
  @ObservationIgnored private let history: DictationHistory?
  @ObservationIgnored private let speech: any SpeechTranscribing
  @ObservationIgnored private let cleanup: SpeechCleanup
  @ObservationIgnored private let polisher: any TextPolishing

  public init(
    history: DictationHistory?, speech: any SpeechTranscribing, cleanup: SpeechCleanup,
    polisher: any TextPolishing
  ) {
    self.history = history
    self.speech = speech
    self.cleanup = cleanup
    self.polisher = polisher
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
  public func tryAgain(_ item: DictationHistoryItem) async -> DictationSession.Problem? {
    guard let history, writing.insert(item.id).inserted else { return nil }
    defer { writing.remove(item.id) }
    let problem = await Self.transcribe(item.id, in: history, with: speech, cleanup)
    await refresh()
    return problem
  }

  /// Writes a dictation again from what was heard, with the dictionary and the AI polish of today.
  /// When polish was asked for and fails, the words stay as they are, and this says why.
  public func writeAgain(_ item: DictationHistoryItem) async -> PolishProblem? {
    guard let history, let heard = item.record.rawText, writing.insert(item.id).inserted
    else { return nil }
    defer { writing.remove(item.id) }
    let locale = Locale(identifier: item.record.language)
    var text = await cleanup.clean(heard, locale: locale).text
    if let model = polisher.chosenModel, AIPolish.isLongEnough(text, locale: locale) {
      let result = await polisher.polish(text, with: model, locale: locale)
      guard result.didPolish else {
        return PolishProblem(provider: model.provider, result: result)
      }
      text = result.text
    }
    await Self.replaceText(of: item.id, with: text, in: history)
    await refresh()
    return nil
  }

  public func delete(_ ids: [UUID]) async {
    guard let history else { return }
    let gone = Set(ids)
    all?.removeAll { gone.contains($0.id) }
    await Self.delete(ids, from: history)
    await refresh()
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
  ) async -> DictationSession.Problem? {
    // A keyboard may have taken it up since the list was read.
    guard let (claim, audio, language) = try? history.beginAudioRetry(id: id) else { return nil }
    let locale = Locale(identifier: language)
    do {
      let heard = try await speech.transcribe(audio, locale: locale)
      let words = await cleanup.clean(heard, locale: locale)
      guard !words.text.isEmpty else {
        try history.store.fail(reason: DictationJournal.setAside, claim: claim)
        return .nothingHeard
      }
      try history.store.finishDelivery(claim: claim, raw: words.heard, final: words.text)
      return nil
    } catch {
      try? history.store.fail(reason: DictationJournal.setAside, claim: claim)
      return DictationSession.Problem(error)
    }
  }

  @concurrent private static func replaceText(
    of id: UUID, with text: String, in history: DictationHistory
  ) async {
    guard !text.isEmpty, let claim = try? history.store.claim(id: id, owner: history.owner)
    else { return }
    try? history.store.updateFinalText(text, claim: claim)
  }

  @concurrent private static func delete(_ ids: [UUID], from history: DictationHistory) async {
    for id in ids { try? history.delete(id: id) }
  }
}
