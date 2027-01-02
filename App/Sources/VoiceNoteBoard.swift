import EnviousWisprCore
import EnviousWisprDictation
import Foundation
import Observation
import UIKit
import WidgetKit

/// Writes what the voice note widget shows, and asks iOS to draw it again. No dictation depends on
/// it: a widget that cannot be told keeps what it had.
@MainActor @Observable final class VoiceNoteBoard {
  private var shown: VoiceNote
  /// Writes the live words while a recording goes on.
  @ObservationIgnored private var following: Task<Void, Never>?
  /// How loud the voice was a moment ago.
  @ObservationIgnored private var voice: [Float] = []
  @ObservationIgnored private let history = DictationHistory(appGroup: appGroup)
  @ObservationIgnored private let file: URL?
  @ObservationIgnored private let isWidgetOnHomeScreen: @Sendable () async -> Bool
  @ObservationIgnored private let reloadTimelines: @MainActor () -> Void

  init(
    initialShown: VoiceNote = VoiceNote.read(),
    file: URL? = preparedFile(),
    isWidgetOnHomeScreen: @escaping @Sendable () async -> Bool = {
      await VoiceNoteBoard.isOnHomeScreen()
    },
    reloadTimelines: @escaping @MainActor () -> Void = {
      WidgetCenter.shared.reloadTimelines(ofKind: VoiceNote.kind)
    }
  ) {
    self.shown = initialShown
    self.file = file
    self.isWidgetOnHomeScreen = isWidgetOnHomeScreen
    self.reloadTimelines = reloadTimelines
  }

  /// A note is in the making.
  var isBusy: Bool { shown.stage.isBusy }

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
      for await _ in Observations({ past.timesRead }) { await self?.compareWithHistory() }
    }
  }

  func show(_ stage: VoiceNote.Stage) {
    following?.cancel()
    following = nil
    write(stage)
  }

  private func write(_ stage: VoiceNote.Stage) {
    var next = shown
    next.stage = stage
    write(next)
  }

  /// Shows the words and the voice as they come, once a second. iOS drops a tap on Stop when it
  /// draws the widget anew under the finger, so more often would cost taps.
  func follow(
    since: Date, isEnding: Bool, _ now: @escaping @MainActor () -> (words: String, level: Float)
  ) {
    following?.cancel()
    following = Task { [weak self, isWidgetOnHomeScreen] in
      guard await isWidgetOnHomeScreen(), !Task.isCancelled else { return }
      self?.beginListening(since: since, isEnding: isEnding, now: now)
      var quietSeconds = 0
      while !Task.isCancelled {
        for _ in 0..<10 {
          do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
          self?.hear(now().level)
        }
        guard !Task.isCancelled, let self else { return }
        let words = now().words
        // People stop talking, and then reach for Stop. The widget holds still for that long, and
        // the bars lie down later.
        quietSeconds = voice.suffix(10).allSatisfy { $0 < 0.1 } ? quietSeconds + 1 : 0
        if quietSeconds > 3 {
          voice = []
        } else if quietSeconds > 0, case .listening(_, _, words, _) = shown.stage {
          continue
        }
        write(.listening(since: since, isEnding: isEnding, words: words, voice: voice))
      }
    }
  }

  private func beginListening(
    since: Date, isEnding: Bool, now: @MainActor () -> (words: String, level: Float)
  ) {
    if case .listening = shown.stage {} else { voice = [] }
    write(.listening(since: since, isEnding: isEnding, words: now().words, voice: voice))
  }

  #if DEBUG
    func finishFollowingForTesting() async {
      await following?.value
    }

    static func verifyFollowSkipsWithoutWidget(in directory: URL) async -> Bool {
      @MainActor final class ReloadCounter { var count = 0 }
      let probeFile = directory.appendingPathComponent("voice-note-probe.json")
      let counter = ReloadCounter()
      let board = VoiceNoteBoard(
        initialShown: VoiceNote(),
        file: probeFile,
        isWidgetOnHomeScreen: { false },
        reloadTimelines: { counter.count += 1 }
      )
      board.follow(since: .now, isEnding: false) { ("hello", 0.5) }
      await board.finishFollowingForTesting()
      return !board.isBusy && counter.count == 0
        && !FileManager.default.fileExists(atPath: probeFile.path)
    }
  #endif

  /// In steps no widget can show the half of, so that silence looks the same each time.
  private func hear(_ level: Float) {
    voice = (voice + [(level * 20).rounded() / 20]).suffix(VoiceNote.bars)
  }

  /// Puts the finished note on top as the history has it. Says so when that could not keep it.
  func save(_ id: UUID?) async {
    guard let id, case .words(let words) = await find(id) else {
      return show(.unsaved(.now))
    }
    let now = Date.now
    let note = VoiceNote.Note(id: id, text: words, madeAt: now)
    let others = shown.notes.filter { $0.id != id }
    write(
      VoiceNote(
        notes: Array(([note] + others).prefix(VoiceNote.kept)), stage: .saved(now), savedAt: now))
  }

  private func compareWithHistory() async {
    var found: [UUID: Finding] = [:]
    for note in shown.notes { found[note.id] = await find(note.id) }
    // One that was saved meanwhile stays as it is.
    var next = shown
    next.notes = shown.notes.compactMap { note in
      switch found[note.id] {
      case .words(let words): VoiceNote.Note(id: note.id, text: words, madeAt: note.madeAt)
      case .gone: nil
      case .unknown, nil: note
      }
    }
    if case .saved = next.stage, next.notes.first?.id != shown.notes.first?.id {
      next.stage = .ready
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
      reloadTimelines()
    } catch {
      // The iPhone may be full. The widget keeps what it had until the next change.
    }
  }

  /// In a folder that iOS is asked to leave out of backups. The history has the note as well.
  private static func preparedFile() -> URL? {
    guard var folder = VoiceNote.folder else { return nil }
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? folder.setResourceValues(values)
    return VoiceNote.file
  }
}

/// Listens while the voice note widget is on the Home Screen, or while in-app live preview is
/// enabled and the app is active in the foreground.
struct WidgetSpeech: LiveTranscribing {
  let speech: any LiveTranscribing
  let isWidgetOnHomeScreen: @Sendable () async -> Bool
  let isLivePreviewEnabled: @Sendable () -> Bool
  let isAppForegroundActive: @Sendable () async -> Bool

  init(
    speech: any LiveTranscribing,
    isWidgetOnHomeScreen: @escaping @Sendable () async -> Bool = {
      await VoiceNoteBoard.isOnHomeScreen()
    },
    isLivePreviewEnabled: @escaping @Sendable () -> Bool = {
      LivePreviewSettingsStore.isEnabled(in: appGroup)
    },
    isAppForegroundActive: @escaping @Sendable () async -> Bool = {
      await MainActor.run { UIApplication.shared.applicationState == .active }
    }
  ) {
    self.speech = speech
    self.isWidgetOnHomeScreen = isWidgetOnHomeScreen
    self.isLivePreviewEnabled = isLivePreviewEnabled
    self.isAppForegroundActive = isAppForegroundActive
  }

  func listen(
    to audio: AsyncStream<Data>, locale: Locale, heard: @escaping @Sendable (String) async -> Void
  ) async {
    let hasWidget = await isWidgetOnHomeScreen()
    let shouldPreview = !hasWidget && isLivePreviewEnabled() ? await isAppForegroundActive() : false
    guard hasWidget || shouldPreview else { return }
    await speech.listen(to: audio, locale: locale, heard: heard)
  }
}
