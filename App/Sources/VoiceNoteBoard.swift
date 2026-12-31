import EnviousWisprCore
import EnviousWisprDictation
import Foundation
import Observation
import WidgetKit

/// Writes what the voice note widget shows, and asks iOS to draw it again. No dictation depends on
/// it: a widget that cannot be told keeps what it had.
@MainActor @Observable final class VoiceNoteBoard {
  private var shown = VoiceNote.read()
  /// Writes the live words while a recording goes on.
  @ObservationIgnored private var following: Task<Void, Never>?
  /// How loud the voice was a moment ago.
  @ObservationIgnored private var voice: [Float] = []
  @ObservationIgnored private let history = DictationHistory(appGroup: appGroup)
  @ObservationIgnored private let file = preparedFile()

  /// A note is in the making.
  var isBusy: Bool {
    switch shown.stage {
    case .starting, .listening, .writing: true
    case .ready, .saved, .failed, .unsaved: false
    }
  }

  /// Whether anybody would see the live words. True when iOS does not say.
  nonisolated static func isOnHomeScreen() async -> Bool {
    guard let widgets = try? await WidgetCenter.shared.currentConfigurations() else { return true }
    return widgets.contains { $0.kind == VoiceNote.kind }
  }

  func start(with past: PastDictations) {
    // Whatever an app that iOS closed left behind has ended.
    if case .saved = shown.stage {} else { show(.ready) }
    // A note that is deleted or written again in the app changes on the widget too.
    Task { [weak self] in
      for await _ in Observations({ past.all }) { await self?.compareWithHistory() }
    }
  }

  func show(_ stage: VoiceNote.Stage) {
    following?.cancel()
    following = nil
    write(VoiceNote(note: shown.note, stage: stage))
  }

  /// Shows the words and the voice as they come, once a second. iOS drops a tap on Stop when it
  /// draws the widget anew under the finger, so more often would cost taps.
  func follow(
    since: Date, isEnding: Bool, _ now: @escaping @MainActor () -> (words: String, level: Float)
  ) {
    if case .listening = shown.stage {} else { voice = [] }
    let words = VoiceNote.end(of: now().words)
    show(.listening(since: since, isEnding: isEnding, words: words, voice: voice))
    following = Task { [weak self] in
      guard await Self.isOnHomeScreen() else { return }
      var quietSeconds = 0
      while true {
        for _ in 0..<10 {
          do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
          self?.hear(now().level)
        }
        guard let self else { return }
        let words = VoiceNote.end(of: now().words)
        // People stop talking, and then reach for Stop. The widget holds still for that long, and
        // the bars lie down later.
        quietSeconds = voice.suffix(10).allSatisfy { $0 < 0.1 } ? quietSeconds + 1 : 0
        if quietSeconds > 3 {
          voice = []
        } else if quietSeconds > 0, case .listening(_, _, words, _) = shown.stage {
          continue
        }
        write(
          VoiceNote(
            note: shown.note,
            stage: .listening(since: since, isEnding: isEnding, words: words, voice: voice)))
      }
    }
  }

  /// In steps no widget can show the half of, so that silence looks the same each time.
  private func hear(_ level: Float) {
    voice = (voice + [(level * 20).rounded() / 20]).suffix(VoiceNote.bars)
  }

  /// Shows the finished note as the history has it. Says so when the history could not keep it.
  func save(_ id: UUID?) async {
    guard let id, case .words(let words) = await find(id) else {
      return show(.unsaved(.now))
    }
    let note = VoiceNote.Note(id: id, text: VoiceNote.beginning(of: words), madeAt: .now)
    write(VoiceNote(note: note, stage: .saved(.now)))
  }

  private func compareWithHistory() async {
    guard let note = shown.note else { return }
    let found = await find(note.id)
    guard shown.note == note else { return }
    var next = shown
    switch found {
    case .words(let words): next.note?.text = VoiceNote.beginning(of: words)
    case .gone:
      next.note = nil
      if case .saved = next.stage { next.stage = .ready }
    case .unknown: return
    }
    write(next)
  }

  private enum Finding {
    case words(String)
    case gone, unknown
  }

  private func find(_ id: UUID) async -> Finding {
    guard let history else { return .unknown }
    return await Self.look(for: id, in: history)
  }

  @concurrent private static func look(
    for id: UUID, in history: DictationHistory
  ) async -> Finding {
    do {
      guard let item = try history.item(id: id) else { return .gone }
      return switch item.status {
      case .readyToInsert, .deliveryUncertain, .delivered: .words(item.displayText)
      // Its last words may not have been saved.
      case .active, .interrupted, .failed: .unknown
      }
    } catch {
      return .unknown
    }
  }

  private func write(_ next: VoiceNote) {
    guard next != shown else { return }
    shown = next
    guard let file, let data = try? JSONEncoder().encode(next) else { return }
    do {
      try data.write(
        to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      WidgetCenter.shared.reloadTimelines(ofKind: VoiceNote.kind)
    } catch {
      // The iPhone may be full. The widget keeps what it had until the next change.
    }
  }

  /// In a folder that iOS is asked to leave out of backups. The history has the note as well.
  private static func preparedFile() -> URL? {
    guard let file = VoiceNote.file else { return nil }
    var folder = file.deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? folder.setResourceValues(values)
    return file
  }
}

/// Listens only while the widget is there to show the words.
struct WidgetSpeech: LiveTranscribing {
  let speech: any LiveTranscribing

  func listen(
    to audio: AsyncStream<Data>, locale: Locale, heard: @escaping @Sendable (String) async -> Void
  ) async {
    guard await VoiceNoteBoard.isOnHomeScreen() else { return }
    await speech.listen(to: audio, locale: locale, heard: heard)
  }
}
