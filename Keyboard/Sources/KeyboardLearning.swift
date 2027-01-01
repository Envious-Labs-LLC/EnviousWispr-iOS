import EnviousWisprCore
import EnviousWisprDictation
import EnviousWisprKeyboardKit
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
  @ObservationIgnored private var learned: [DictionaryLearning.Learned] = []
  /// What is still to be said about the pill, and for how long it stays once it is on screen.
  @ObservationIgnored private var unsaid: (spoken: String, seconds: Double)?
  @ObservationIgnored private var showingFor: Double = 0
  @ObservationIgnored private let settingsStore: LearningSettingsStore?
  @ObservationIgnored private let learning: DictionaryLearning?

  init(
    learning: DictionaryLearning? = CustomDictionaryStore(appGroup: appGroup).map {
      DictionaryLearning(store: $0)
    },
    settingsStore: LearningSettingsStore? = LearningSettingsStore(appGroup: appGroup)
  ) {
    self.learning = learning
    self.settingsStore = settingsStore
  }

  /// Words of a dictation are about to be typed into this field, between `before` and `after`.
  func willType(
    _ words: String, before: String, after: String, in field: FieldReading, hasFullAccess: Bool
  ) {
    finish()
    watch = nil
    guard settingsStore?.read().isOn ?? true, hasFullAccess, !field.isPrivate,
      let document = field.field
    else { return }
    watch = Watch(
      finder: CorrectionFinder(dictated: words, before: before, after: after),
      document: document, reading: before + words + after)
  }

  /// A key was used or iOS reported the field. `box` is its text now, and `byKey` says that our
  /// keys made the change.
  func look(_ field: FieldReading, box: BoxText, byKey: Bool) {
    guard var watch else { return }
    let reading = box.whole
    // Deleted on the keys, to be typed again.
    if reading.isEmpty, byKey, field.field == watch.document {
      waiting?.cancel()
      self.watch?.reading = ""
      self.watch?.found = []
      return
    }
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
        watch.found.contains { box.before.hasSuffix($0.right) && box.after.isEmpty }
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
    guard settingsStore?.read().isOn ?? true else {
      watch = nil
      return
    }
    guard let learning, let watch else { return }
    var saved: [DictionaryLearning.Learned] = []
    for correction in watch.found where !watch.tried.contains(correction) {
      self.watch?.tried.insert(correction)
      if let one = learning.learn(correction) { saved.append(one) }
    }
    guard let first = saved.first else { return }
    learned = saved
    let message =
      if saved.count > 1 {
        String(localized: "\(saved.count) words added to dictionary")
      } else if first.wasThere {
        String(localized: "\u{201C}\(first.word)\u{201D} updated in dictionary")
      } else {
        String(localized: "\u{201C}\(first.word)\u{201D} added to dictionary")
      }
    let words = saved.map(\.word).formatted(.list(type: .and))
    show(
      Pill(message: message, offersUndo: true),
      spoken: String(localized: "\(words), added to dictionary. Undo available."),
      for: UIAccessibility.isVoiceOverRunning ? 10 : 4)
  }

  func undo() {
    guard !learned.isEmpty, let learning else { return }
    let saved = learned
    learned = []
    // The last saved first, as two of them can be the same word.
    let undone = saved.reversed().map { learning.undo($0) }
    let message =
      if undone.contains(false) {
        String(localized: "Couldn\u{2019}t undo")
      } else if saved.count > 1 || saved[0].wasThere {
        String(localized: "Undone")
      } else {
        String(localized: "\u{201C}\(saved[0].word)\u{201D} removed")
      }
    show(Pill(message: message), spoken: message, for: 1.5)
    onScreen(true)
  }

  /// Puts the pill away. The word stays.
  func dismiss() {
    leaving?.cancel()
    leaving = nil
    unsaid = nil
    learned = []
    pill = nil
  }

  /// The strip shows the pill, or dictation has the strip. The pill's time runs only while it
  /// can be seen.
  func onScreen(_ isShown: Bool) {
    guard pill != nil else { return }
    guard isShown else {
      leaving?.cancel()
      leaving = nil
      return
    }
    if let unsaid {
      self.unsaid = nil
      showingFor = unsaid.seconds
      UIAccessibility.announce(unsaid.spoken)
    }
    guard leaving == nil else { return }
    let seconds = showingFor
    leaving = Task { [weak self] in
      try? await Task.sleep(for: .seconds(seconds))
      if !Task.isCancelled { self?.dismiss() }
    }
  }

  /// Whether autocorrect has to leave this word as typed.
  func keeps(_ word: String) -> Bool { watch?.finder.isRetype(word) == true }

  private func show(_ pill: Pill, spoken: String, for seconds: Double) {
    leaving?.cancel()
    leaving = nil
    unsaid = (spoken, seconds)
    self.pill = pill
  }
}
