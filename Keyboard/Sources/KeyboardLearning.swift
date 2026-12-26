import EnviousWisprCore
import Observation
import UIKit

/// Watches the field after words were dictated into it, and learns the names the person puts
/// right. What it reads is kept in memory only, and only until the next dictation, another field
/// or this keyboard leaving. Without Full Access nothing is watched, as nothing could be saved.
@MainActor @Observable
final class KeyboardLearning {
  /// What the pill above the keys says.
  struct Pill: Equatable {
    var message: String
    var offersUndo = false
  }

  private(set) var pill: Pill?

  private struct Watch {
    let finder: CorrectionFinder
    let document: UUID
    let startedAt = Date()
    var reading: String
    /// From the last reading that still had the dictation in it.
    var found: [Correction] = []
    var tried: Set<Correction> = []
  }

  private static let longest: TimeInterval = 600
  /// A word that something follows is finished; one at the end of the text may still be growing.
  private static let pause = 2.0
  private static let longPause = 5.0

  @ObservationIgnored private var watch: Watch?
  @ObservationIgnored private var waiting: Task<Void, Never>?
  @ObservationIgnored private var leaving: Task<Void, Never>?
  @ObservationIgnored private var learned: DictionaryLearning.Learned?
  @ObservationIgnored private let learning = CustomDictionaryStore(appGroup: appGroup).map {
    DictionaryLearning(store: $0)
  }

  /// Words of a dictation are about to be typed into this field.
  func willType(_ words: String, around field: FieldReading, hasFullAccess: Bool) {
    finish()
    watch = nil
    guard hasFullAccess, !field.isPrivate, let document = field.field else { return }
    watch = Watch(
      finder: CorrectionFinder(dictated: words, before: field.before, after: field.after),
      document: document, reading: field.before + words + field.after)
  }

  /// A key was used or iOS reported the field. `selected` is what is selected in it.
  func look(_ field: FieldReading, selected: String) {
    guard var watch else { return }
    let reading = field.before + selected + field.after
    // Another field, or the message was sent: what was read last is all there will be.
    guard !field.isPrivate, field.field == watch.document, !reading.isEmpty,
      Date().timeIntervalSince(watch.startedAt) < Self.longest
    else {
      // iOS gives no field for a moment now and then, which says nothing.
      if field.field != nil { end() }
      return
    }
    guard reading != watch.reading else { return }
    watch.reading = reading
    self.watch = watch
    waiting?.cancel()
    waiting = Task { [weak self] in
      // Not while a key is going down.
      try? await Task.sleep(for: .seconds(0.3))
      guard !Task.isCancelled, let self else { return }
      read()
      let unfinished = self.watch.map { watch in
        watch.found.contains { field.before.hasSuffix($0.right) && field.after.isEmpty }
      }
      try? await Task.sleep(for: .seconds(unfinished == true ? Self.longPause : Self.pause))
      guard !Task.isCancelled else { return }
      save()
    }
  }

  /// Learns what is already known and stops watching: the keyboard is leaving, or the field.
  func end() {
    finish()
    watch = nil
  }

  private func finish() {
    waiting?.cancel()
    read()
    save()
  }

  private func read() {
    guard let watch else { return }
    let finding = watch.finder.find(in: watch.reading)
    if finding.seesDictation { self.watch?.found = finding.corrections }
  }

  private func save() {
    guard let learning, let watch else { return }
    for correction in watch.found where !watch.tried.contains(correction) {
      self.watch?.tried.insert(correction)
      guard let saved = learning.learn(correction) else { continue }
      learned = saved
      show(
        Pill(
          message: saved.wasThere
            ? String(localized: "\u{201C}\(saved.word)\u{201D} updated in dictionary")
            : String(localized: "\u{201C}\(saved.word)\u{201D} added to dictionary"),
          offersUndo: true),
        spoken: String(localized: "\(saved.word), added to dictionary. Undo available."),
        for: UIAccessibility.isVoiceOverRunning ? 10 : 4)
      // One pill at a time: the next fix is learned after the next change.
      return
    }
  }

  func undo() {
    guard let saved = learned, let learning else { return }
    learned = nil
    let message =
      if !learning.undo(saved) {
        String(localized: "Couldn\u{2019}t undo")
      } else if saved.wasThere {
        String(localized: "Undone")
      } else {
        String(localized: "\u{201C}\(saved.word)\u{201D} removed")
      }
    show(Pill(message: message), spoken: message, for: 1.5)
  }

  /// Puts the pill away. The word stays.
  func dismiss() {
    leaving?.cancel()
    learned = nil
    pill = nil
  }

  /// Whether autocorrect has to leave this word as typed.
  func keeps(_ word: String) -> Bool { watch?.finder.isRetype(word) == true }

  private func show(_ pill: Pill, spoken: String, for seconds: Double) {
    self.pill = pill
    UIAccessibility.announce(spoken)
    leaving?.cancel()
    leaving = Task { [weak self] in
      try? await Task.sleep(for: .seconds(seconds))
      if !Task.isCancelled { self?.dismiss() }
    }
  }
}
